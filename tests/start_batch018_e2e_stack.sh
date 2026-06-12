#!/usr/bin/env bash
set -euo pipefail

export POSTGRES_DB=${POSTGRES_DB:-energy_planner}
export POSTGRES_USER=${POSTGRES_USER:-placeholder}
export POSTGRES_PASSWORD=${POSTGRES_PASSWORD:-placeholder}
export DATABASE_URL=${DATABASE_URL:-postgres://placeholder:placeholder@postgres:5432/energy_planner}
export APP_ENV=${APP_ENV:-development}
export SELF_REGISTRATION_ENABLED=${SELF_REGISTRATION_ENABLED:-true}
export JWT_SECRET=${JWT_SECRET:-change-me}
export API_KEY_PEPPER=${API_KEY_PEPPER:-change-me}
export RATE_LIMIT_TENANT_REGISTER_PER_MINUTE=${RATE_LIMIT_TENANT_REGISTER_PER_MINUTE:-100}
export RATE_LIMIT_AUTH_LOGIN_PER_MINUTE=${RATE_LIMIT_AUTH_LOGIN_PER_MINUTE:-100}
export RATE_LIMIT_IMPORT_PER_MINUTE=${RATE_LIMIT_IMPORT_PER_MINUTE:-200}
export RATE_LIMIT_PLAN_WRITE_PER_MINUTE=${RATE_LIMIT_PLAN_WRITE_PER_MINUTE:-200}
export RATE_LIMIT_PLAN_READ_PER_MINUTE=${RATE_LIMIT_PLAN_READ_PER_MINUTE:-200}

cleanup() {
  if [ "${BATCH018_E2E_KEEP_STACK:-0}" != "1" ]; then
    docker compose --profile app down >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT INT TERM

docker compose --profile app up -d postgres
for attempt in $(seq 1 60); do
  if docker compose exec -T postgres pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1; then
    break
  fi
  sleep 1
  if [ "$attempt" = "60" ]; then
    echo "Postgres did not become ready" >&2
    exit 1
  fi
done

for migration in migrations/*.sql; do
  docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" < "$migration" >/dev/null
done

docker compose --profile app up -d --build app
for attempt in $(seq 1 90); do
  if curl -fsS http://127.0.0.1:8080/health >/dev/null 2>&1; then
    echo "Batch 018 E2E stack ready at http://127.0.0.1:8080"
    break
  fi
  sleep 1
  if [ "$attempt" = "90" ]; then
    echo "App did not become healthy" >&2
    docker compose logs app >&2 || true
    exit 1
  fi
done

if [ "${BATCH018_E2E_DETACHED:-0}" = "1" ]; then
  trap - EXIT INT TERM
  exit 0
fi

while true; do sleep 3600; done
