#!/usr/bin/env bash
set -euo pipefail

required_files=(
  "commercial_energy_planner.nimble"
  "src/main.nim"
  "src/config.nim"
  "src/db/migrations.nim"
  "src/db/db_pool.nim"
  "src/auth/tenant_context.nim"
  "src/api/errors.nim"
  "src/tariffs/tariff_evaluator.nim"
  "docker-compose.yml"
  ".env.example"
  "tests/unit/test_foundation_contracts.nim"
  "tests/integration/README.md"
  "tests/e2e/foundation.spec.ts"
  "playwright.config.ts"
)

for path in "${required_files[@]}"; do
  test -s "$path" || { echo "missing required foundation file: $path" >&2; exit 1; }
done

grep -q "timescale/timescaledb:.*pg16" docker-compose.yml || { echo "docker-compose.yml must use TimescaleDB on PostgreSQL 16" >&2; exit 1; }
grep -q "profiles: \[\"optional\"\]" docker-compose.yml || { echo "optional services must be profile-gated" >&2; exit 1; }
grep -q "TenantContext\* = object" src/auth/tenant_context.nim || { echo "tenant context type missing" >&2; exit 1; }
grep -q "ApiErrorCode\* = enum" src/api/errors.nim || { echo "api error code enum missing" >&2; exit 1; }
grep -q "SourcePriority" src/config.nim || { echo "source priority config missing" >&2; exit 1; }
grep -q "TariffCacheKey" src/tariffs/tariff_evaluator.nim || { echo "tariff cache key missing" >&2; exit 1; }
grep -q "MOBILE_VIEWPORT_PASS" DESIGN.md || { echo "design evidence gates missing" >&2; exit 1; }
grep -q "task migrate" commercial_energy_planner.nimble || { echo "nimble migrate task missing" >&2; exit 1; }
grep -q 'exec "nim c -r src/db/migrations.nim"' commercial_energy_planner.nimble || { echo "nimble migrate must run src/db/migrations.nim" >&2; exit 1; }
grep -q "task setup" commercial_energy_planner.nimble || { echo "nimble setup task missing" >&2; exit 1; }
grep -q 'exec "nim c -r src/setup.nim"' commercial_energy_planner.nimble || { echo "nimble setup must run src/setup.nim" >&2; exit 1; }
grep -q "import db/migrations" src/setup.nim || { echo "setup must import migration runner" >&2; exit 1; }
grep -q "runMigrations(cfg)" src/setup.nim || { echo "setup must call runMigrations" >&2; exit 1; }

secret_report="$(bash scripts/scan-secrets.sh --mode all)" || {
  echo "$secret_report" >&2
  exit 1
}

grep -q "db_postgres" src/db/migrations.nim || { echo "migration runner must use PostgreSQL driver" >&2; exit 1; }
grep -q "openPostgres(cfg.databaseUrl" src/db/migrations.nim || { echo "migration runner must open DATABASE_URL through shared PostgreSQL URL parser" >&2; exit 1; }
grep -q "schema_migrations" src/db/migrations.nim || { echo "migration runner must check schema_migrations ledger" >&2; exit 1; }
grep -q "INSERT INTO schema_migrations" src/db/migrations.nim || { echo "migration runner must record applied migrations" >&2; exit 1; }
grep -q "db.exec(sql(migration.sql))" src/db/migrations.nim || { echo "migration runner must execute migration SQL" >&2; exit 1; }

empty_fixture_dirs="$(find tests/fixtures -type d -empty -print | sort)"
if [ -n "$empty_fixture_dirs" ]; then
  echo "fixture directories must contain tracked marker files:" >&2
  echo "$empty_fixture_dirs" >&2
  exit 1
fi

grep -q "MOBILE_VIEWPORT_PASS" tests/e2e/foundation.spec.ts || { echo "Playwright must assert mobile viewport evidence" >&2; exit 1; }
grep -q "PRIVACY_MATRIX_PASS" tests/e2e/foundation.spec.ts || { echo "Playwright must assert privacy matrix evidence" >&2; exit 1; }
grep -q "BUNDLE_DYNAMIC_IMPORT_AUDIT_PASS" tests/e2e/foundation.spec.ts || { echo "Playwright must assert bundle/dynamic-import evidence" >&2; exit 1; }
grep -q "390" tests/e2e/foundation.spec.ts || { echo "Playwright must cover 390px mobile viewport" >&2; exit 1; }
grep -q "768" tests/e2e/foundation.spec.ts || { echo "Playwright must cover 768px tablet viewport" >&2; exit 1; }
grep -q "1440" tests/e2e/foundation.spec.ts || { echo "Playwright must cover 1440px desktop viewport" >&2; exit 1; }

progress_errors="$(awk '
/^- \[[ x/]\]/ {
  if ($0 !~ /^- \[[ x/]\] \[[A-Z-]+\] / || $0 !~ /— PRD (§|N\/A)/) {
    print "malformed progress checkbox line " NR ": " $0
  }
}
' docs/progress.md)"
if [ -n "$progress_errors" ]; then
  echo "$progress_errors" >&2
  exit 1
fi

progress_audit_errors="$(awk '
function flush_phase() {
  if (closeout_count > 1) print "multiple audit close-outs: " phase
  if (closeout_count == 1 && closeout_index != item_count) print "audit closeout not last: " phase
}
/^```/ { in_fence = !in_fence; next }
in_fence { next }
/^## Phase/ {
  flush_phase()
  phase = $0
  sub(/^## /, "", phase)
  item_count = 0
  closeout_count = 0
  closeout_index = 0
}
/^- \[[ x/]\] \[[A-Z]+\] / {
  item_count++
  if (tolower($0) ~ /phase [0-9]+ close-out/) {
    closeout_count++
    closeout_index = item_count
  }
}
END { flush_phase() }
' docs/progress.md)"
if [ -n "$progress_audit_errors" ]; then
  echo "$progress_audit_errors" >&2
  exit 1
fi

echo "foundation verification passed"
