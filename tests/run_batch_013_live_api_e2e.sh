#!/usr/bin/env bash
set -euo pipefail

image="${BATCH013_E2E_IMAGE:-energy-planner-batch013-test}"
port="${BATCH013_E2E_PORT:-18080}"
network="cepcp-batch013-e2e-$$"
db_container="cepcp-batch013-db-$$"
app_container="cepcp-batch013-app-$$"

cleanup() {
  docker rm -f "$app_container" "$db_container" >/dev/null 2>&1 || true
  docker network rm "$network" >/dev/null 2>&1 || true
}
trap cleanup EXIT

if ! docker image inspect "$image:latest" >/dev/null 2>&1 && ! docker image inspect "$image" >/dev/null 2>&1; then
  docker build -t "$image" .
fi

docker network create "$network" >/dev/null

docker run --rm -d \
  --name "$db_container" \
  --network "$network" \
  --network-alias postgres \
  -e POSTGRES_USER=energy \
  -e POSTGRES_PASSWORD=placeholder \
  -e POSTGRES_DB=energy_planner \
  timescale/timescaledb:latest-pg16 >/dev/null

wait_for_db() {
  for _ in $(seq 1 180); do
    if docker exec "$db_container" psql -v ON_ERROR_STOP=1 -U energy -d energy_planner -c 'SELECT 1' >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  return 1
}

if ! wait_for_db; then
  docker logs --tail 120 "$db_container" >&2 || true
  exit 1
fi

apply_migration() {
  local migration="$1"
  for _ in $(seq 1 60); do
    if docker exec -i "$db_container" psql -v ON_ERROR_STOP=1 -U energy -d energy_planner < "$migration" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "Failed to apply $migration" >&2
  docker exec -i "$db_container" psql -v ON_ERROR_STOP=1 -U energy -d energy_planner < "$migration"
}

for migration in migrations/*.sql; do
  apply_migration "$migration"
done

docker run -d \
  --name "$app_container" \
  --network "$network" \
  -p "${port}:8080" \
  -e APP_ENV=development \
  -e APP_MODE=web \
  -e PORT=8080 \
  -e DATABASE_URL=postgres://energy:placeholder@postgres:5432/energy_planner \
  -e JWT_SECRET=change-me \
  -e API_KEY_PEPPER=change-me \
  "$image" >/dev/null

wait_for_app() {
  for _ in $(seq 1 120); do
    if curl -fsS "http://127.0.0.1:${port}/health" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  return 1
}

if ! wait_for_app; then
  docker logs --tail 120 "$app_container" >&2 || true
  exit 1
fi

if ! E2E_BASE_URL="http://127.0.0.1:${port}" npx playwright test; then
  echo "Application logs after failed live API E2E:" >&2
  docker logs --tail 160 "$app_container" >&2 || true
  exit 1
fi
