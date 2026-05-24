#!/usr/bin/env bash
set -euo pipefail

if ! command -v docker >/dev/null 2>&1; then
  echo "Docker is required for live Phase 1 tenant integrity verification" >&2
  exit 1
fi

container="cepcp-phase1-tenant-integrity-$$"
cleanup() {
  docker rm -f "$container" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker run --rm -d \
  --name "$container" \
  -e POSTGRES_USER=postgres \
  -e POSTGRES_PASSWORD=postgres \
  -e POSTGRES_DB=cepcp_test \
  timescale/timescaledb:latest-pg16 >/dev/null

show_container_diagnostics() {
  echo "TimescaleDB container diagnostics:" >&2
  docker ps -a --filter "name=$container" >&2 || true
  docker logs --tail 80 "$container" >&2 || true
}

wait_for_timescaledb() {
  local attempts="${PHASE1_LIVE_DB_READY_ATTEMPTS:-180}"
  for _ in $(seq 1 "$attempts"); do
    if docker exec "$container" psql -v ON_ERROR_STOP=1 -U postgres -d cepcp_test -c 'SELECT 1' >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  return 1
}

if ! wait_for_timescaledb; then
  echo "TimescaleDB container did not become ready after ${PHASE1_LIVE_DB_READY_ATTEMPTS:-180} attempts" >&2
  show_container_diagnostics
  exit 1
fi

apply_migration() {
  local file="$1"
  for _ in $(seq 1 30); do
    if docker exec -i "$container" psql -v ON_ERROR_STOP=1 -U postgres -d cepcp_test < "$file" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "Failed to apply $file" >&2
  docker exec -i "$container" psql -v ON_ERROR_STOP=1 -U postgres -d cepcp_test < "$file"
}

apply_migration migrations/001_foundation.sql
apply_migration migrations/002_phase1_core_schema.sql

docker exec -i "$container" psql -v ON_ERROR_STOP=1 -U postgres -d cepcp_test <<'SQL'
DO $$
DECLARE
  tenant_a uuid;
  tenant_b uuid;
  tenant_b_site uuid;
  asset_allowed boolean := false;
  reading_allowed boolean := false;
BEGIN
  INSERT INTO tenants (name, api_key_hash, legal_name, full_legal_name, display_name)
  VALUES ('tenant-a', 'hash-a', 'Tenant A Ltd', 'Tenant A Limited', 'Tenant A')
  RETURNING id INTO tenant_a;

  INSERT INTO tenants (name, api_key_hash, legal_name, full_legal_name, display_name)
  VALUES ('tenant-b', 'hash-b', 'Tenant B Ltd', 'Tenant B Limited', 'Tenant B')
  RETURNING id INTO tenant_b;

  INSERT INTO sites (tenant_id, name, timezone, status)
  VALUES (tenant_b, 'Tenant B Site', 'UTC', 'active')
  RETURNING id INTO tenant_b_site;

  BEGIN
    INSERT INTO assets (tenant_id, site_id, asset_type, name, status)
    VALUES (tenant_a, tenant_b_site, 'battery', 'Cross-tenant battery', 'active');
    asset_allowed := true;
  EXCEPTION WHEN foreign_key_violation THEN
    asset_allowed := false;
  END;

  BEGIN
    INSERT INTO interval_readings (tenant_id, site_id, source, observed_at, interval_mins, kw, kwh, quality)
    VALUES (tenant_a, tenant_b_site, 'csv', '2026-01-01T00:00:00Z', 15, 10, 2.5, 'actual');
    reading_allowed := true;
  EXCEPTION WHEN foreign_key_violation THEN
    reading_allowed := false;
  END;

  IF asset_allowed OR reading_allowed THEN
    RAISE EXCEPTION 'cross_tenant_rows_allowed=%',
      (CASE WHEN asset_allowed THEN 1 ELSE 0 END) + (CASE WHEN reading_allowed THEN 1 ELSE 0 END);
  END IF;
END $$;
SQL

echo "Phase 1 live tenant integrity verification passed"
