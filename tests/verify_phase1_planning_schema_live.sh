#!/usr/bin/env bash
set -euo pipefail

if ! command -v docker >/dev/null 2>&1; then
  echo "Docker is required for live Phase 1 planning schema verification" >&2
  exit 1
fi

container="cepcp-phase1-planning-schema-$$"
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
  docker ps -a --filter "name=$container" >&2 || true
  docker logs --tail 80 "$container" >&2 || true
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
  user_a uuid;
  tenant_a_site uuid;
  tenant_b_site uuid;
  tariff_a uuid;
  forecast_a uuid;
  plan_a uuid;
  invalid_count integer := 0;
BEGIN
  INSERT INTO tenants (name, api_key_hash, legal_name, full_legal_name, display_name)
  VALUES ('tenant-a', 'hash-planning-a', 'Tenant A Ltd', 'Tenant A Limited', 'Tenant A')
  RETURNING id INTO tenant_a;

  INSERT INTO tenants (name, api_key_hash, legal_name, full_legal_name, display_name)
  VALUES ('tenant-b', 'hash-planning-b', 'Tenant B Ltd', 'Tenant B Limited', 'Tenant B')
  RETURNING id INTO tenant_b;

  INSERT INTO users (tenant_id, email, name, role)
  VALUES (tenant_a, 'operator-a@example.test', 'Operator A', 'operator')
  RETURNING id INTO user_a;

  INSERT INTO sites (tenant_id, name, timezone, status)
  VALUES (tenant_a, 'Tenant A Site', 'UTC', 'active')
  RETURNING id INTO tenant_a_site;

  INSERT INTO sites (tenant_id, name, timezone, status)
  VALUES (tenant_b, 'Tenant B Site', 'UTC', 'active')
  RETURNING id INTO tenant_b_site;

  INSERT INTO tariffs (tenant_id, site_id, name, tariff_type, currency, rules, status)
  VALUES (tenant_a, tenant_a_site, 'TOU A', 'time_of_use', 'GBP', '{"periods":[]}', 'active')
  RETURNING id INTO tariff_a;

  INSERT INTO forecasts (tenant_id, site_id, forecast_at, window_start, window_end, p10, p50, p90, input_snapshot, status)
  VALUES (tenant_a, tenant_a_site, now(), now(), now() + interval '24 hours', '[1]', '[2]', '[3]', '{"source":"fixture"}', 'ready')
  RETURNING id INTO forecast_a;

  INSERT INTO curtailment_plans (tenant_id, site_id, tariff_id, forecast_id, status, confidence_band, input_snapshot)
  VALUES (tenant_a, tenant_a_site, tariff_a, forecast_a, 'ready', 'p90', '{"tenant":{"display_name":"Tenant A"}}')
  RETURNING id INTO plan_a;

  INSERT INTO operator_feedback (tenant_id, plan_id, user_id, decision, reason_code, original_snapshot)
  VALUES (tenant_a, plan_a, user_a, 'accepted', 'manual_override', '{"plan_actions":[]}');

  BEGIN
    INSERT INTO tariffs (tenant_id, site_id, name, tariff_type, currency, rules, status)
    VALUES (tenant_a, tenant_b_site, 'Cross tenant tariff', 'time_of_use', 'GBP', '{}', 'draft');
    invalid_count := invalid_count + 1;
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;

  BEGIN
    INSERT INTO curtailment_plans (tenant_id, site_id, tariff_id, status, confidence_band, input_snapshot)
    VALUES (tenant_b, tenant_b_site, tariff_a, 'ready', 'p50', '{}');
    invalid_count := invalid_count + 1;
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;

  BEGIN
    INSERT INTO operator_feedback (tenant_id, plan_id, user_id, decision, reason_code, original_snapshot)
    VALUES (tenant_b, plan_a, user_a, 'rejected', 'other', '{}');
    invalid_count := invalid_count + 1;
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;

  BEGIN
    INSERT INTO tariffs (tenant_id, site_id, name, tariff_type, currency, rules, status)
    VALUES (tenant_a, tenant_a_site, 'Bad tariff', 'invalid_type', 'GBP', '{}', 'active');
    invalid_count := invalid_count + 1;
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  BEGIN
    INSERT INTO curtailment_plans (tenant_id, site_id, tariff_id, status, confidence_band, input_snapshot)
    VALUES (tenant_a, tenant_a_site, tariff_a, 'ready', 'p95', '{}');
    invalid_count := invalid_count + 1;
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  IF invalid_count <> 0 THEN
    RAISE EXCEPTION 'planning_schema_invalid_rows_allowed=%', invalid_count;
  END IF;
END $$;
SQL

echo "Phase 1 live planning schema verification passed"
