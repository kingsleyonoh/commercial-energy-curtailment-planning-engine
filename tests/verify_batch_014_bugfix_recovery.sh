#!/usr/bin/env bash
set -euo pipefail

fail() { echo "batch 014 bugfix recovery failed: $1" >&2; exit 1; }

[ -f tests/e2e/batch014-ui.spec.ts ] || fail "missing Batch 014 UI E2E spec"
[ -f src/ui/page_context.nim ] || fail "missing UI page context"
[ -f src/ui/routes.nim ] || fail "missing UI routes"

if grep -q 'data:text/html\|previewHtml\|setContent' tests/e2e/batch014-ui.spec.ts; then
  fail "Batch 014 UI E2E must not use synthetic HTML/data-url preview evidence"
fi
grep -q 'E2E_BASE_URL' tests/e2e/batch014-ui.spec.ts || fail "Batch 014 UI E2E must declare the live server base URL requirement"
grep -q 'page.goto.*apiBaseUrl' tests/e2e/batch014-ui.spec.ts || fail "Batch 014 UI E2E must navigate live app routes"
grep -q "getByRole('heading'.*Current peak risk" tests/e2e/batch014-ui.spec.ts || fail "live dashboard assertions must cover current peak risk"
grep -q "getByRole('heading'.*Line-error inspection" tests/e2e/batch014-ui.spec.ts || fail "live imports assertions must cover line-error inspection"
grep -q "getByRole('heading'.*Recommended actions" tests/e2e/batch014-ui.spec.ts || fail "live plan detail assertions must cover recommended actions"

if grep -q 'db_connector\|repositories\|FROM forecasts\|FROM imports\|FROM tariffs\|FROM curtailment_plans' src/ui/page_context.nim; then
  fail "UI page context must not query repositories/SQL directly; route through service DTO seams"
fi
grep -q 'loadDashboardSummaryForUi' src/ui/page_context.nim || fail "dashboard UI context must call a service DTO loader"
grep -q 'loadImportReportsForUi' src/ui/page_context.nim || fail "imports UI context must call a service DTO loader"
grep -q 'loadAdminInventoryForUi' src/ui/page_context.nim || fail "admin UI context must call a service DTO loader"
grep -q 'loadPlanDetailForUi' src/ui/page_context.nim || fail "plan UI context must call a service DTO loader"

if grep -q 'disabled aria-disabled="true">Run forecast\|disabled aria-disabled="true">Run plan\|disabled aria-disabled="true">Upload readings CSV\|disabled aria-disabled="true">Validate latest import' src/ui/routes.nim; then
  fail "dashboard/import run actions must be wired to POST endpoints or HTMX, not disabled placeholders"
fi
grep -Eq 'hx-post=(\\)?"/api/forecasts(\\)?"' src/ui/routes.nim || fail "dashboard run forecast control must be wired"
grep -Eq 'hx-post=(\\)?"/api/plans(\\)?"' src/ui/routes.nim || fail "dashboard run plan control must be wired"
grep -Eq 'hx-post=(\\)?"/api/imports/readings(\\)?"' src/ui/routes.nim || fail "imports upload control must be wired"

if grep -q 'result: PASSED' .yolo/gates/e2e-batch-014.md && grep -q 'data-url preview\|data:text/html' .yolo/gates/e2e-batch-014.md; then
  fail "E2E gate must not claim PASSED for data-url preview evidence"
fi

echo "Batch 014 bugfix recovery verification passed"
