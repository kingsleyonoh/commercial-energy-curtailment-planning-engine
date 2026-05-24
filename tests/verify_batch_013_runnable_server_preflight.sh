#!/usr/bin/env bash
set -euo pipefail

if grep -Eq 'apk add .*\bduckdb(-dev)?\b' Dockerfile; then
  echo "Dockerfile must not install Alpine duckdb packages until the project declares and uses DuckDB runtime dependencies; these packages are unavailable in the current base repositories and block live E2E server builds" >&2
  exit 1
fi

if grep -Eq 'nimble install.*\|\| *true' Dockerfile; then
  echo "Dockerfile must not ignore nimble dependency installation failures; swallowed build failures prevent truthful live E2E evidence" >&2
  exit 1
fi

if ! grep -Fq -- '--out:/app/bin/commercial_energy_planner' Dockerfile; then
  echo "Dockerfile must compile src/main.nim to /app/bin/commercial_energy_planner so the runtime COPY path is real" >&2
  exit 1
fi

if ! grep -Fq 'COPY --from=build /app/bin/commercial_energy_planner /app/commercial_energy_planner' Dockerfile; then
  echo "Dockerfile runtime stage must copy the compiled /app/bin/commercial_energy_planner binary" >&2
  exit 1
fi

echo "Batch 013 runnable server preflight passed: Dockerfile uses available packages, fail-closed dependency install, and a real runtime binary path"
