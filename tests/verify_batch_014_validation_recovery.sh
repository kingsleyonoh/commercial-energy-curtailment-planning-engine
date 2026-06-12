#!/usr/bin/env bash
set -euo pipefail

fail() { echo "batch 014 validation recovery failed: $1" >&2; exit 1; }

[ -f src/jobs/job_runner.nim ] || fail "missing job runner"
[ -f src/ui/page_context.nim ] || fail "missing UI context service seam"

if grep -q 'of "build_forecast", "generate_plan", "ingest_interval_batch", "plan_expiry_checker"' src/jobs/job_runner.nim; then
  fail "job runner still groups domain jobs into direct completed status"
fi
grep -q "createForecast(pool, ctx, cfg, job.payloadSnapshot)" src/jobs/job_runner.nim || fail "build_forecast job must call forecast service from payload snapshot"
grep -q "createPlan(pool, ctx, cfg, job.payloadSnapshot)" src/jobs/job_runner.nim || fail "generate_plan job must call planner service from payload snapshot"
grep -q "importReadings(pool, ctx, cfg, job.payloadSnapshot)" src/jobs/job_runner.nim || fail "ingest_interval_batch job must call import service from payload snapshot"
grep -q "markJobRetrying(pool, job, \"job_type not implemented" src/jobs/job_runner.nim || fail "not-yet-wired jobs must retry/fail, not complete"

grep -q "type DashboardUiContext" src/ui/page_context.nim || fail "dashboard must have typed data context"
grep -q "loadDashboardContext" src/ui/page_context.nim || fail "dashboard data loader missing"
grep -q "loadImportsContext" src/ui/page_context.nim || fail "imports data loader missing"
grep -q "loadAdminContext" src/ui/page_context.nim || fail "admin data loader missing"
grep -q "loadPlanContext" src/ui/page_context.nim || fail "plan data loader missing"
if grep -q 'db_connector\|repositories\|FROM forecasts\|FROM imports\|FROM tariffs\|FROM curtailment_plans' src/ui/page_context.nim; then
  fail "UI page context must route data loading through service DTO seams, not repositories/SQL"
fi
grep -q "loadDashboardSummaryForUi" src/ui/page_context.nim || fail "dashboard must load persisted forecasts through service DTO"
grep -q "loadImportReportsForUi" src/ui/page_context.nim || fail "imports page must load persisted import reports through service DTO"
grep -q "loadAdminInventoryForUi" src/ui/page_context.nim || fail "tariffs page must load persisted tariffs through service DTO"
grep -q "loadPlanDetailForUi" src/ui/page_context.nim || fail "plan page must load plan detail through service DTO"

grep -q "renderDashboard\*(ctx: TenantContext; model: DashboardUiContext)" src/ui/routes.nim || fail "dashboard renderer must consume loaded model"
grep -q "for plan in model.latestPlans" src/ui/routes.nim || fail "dashboard must render persisted latest plans"
grep -q "for report in model.importReports" src/ui/routes.nim || fail "imports must render persisted import reports"
grep -q "if ctx.hasRole(\[trAdmin\])" src/ui/routes.nim || fail "admin controls must be role-gated, not warning-only"
grep -q "disabled aria-disabled=\"true\"" src/ui/routes.nim || fail "non-admin or not-yet-wired controls must render disabled"
grep -q '"/api/plans/" & esc(planId)' src/ui/routes.nim || fail "plan export must include plan id"
if grep -q 'action="/api/plans/"' src/ui/routes.nim; then
  fail "plan decision/export controls still point to /api/plans/ without id"
fi

grep -q "loadDashboardContext(pool, ctx)" src/main.nim || fail "main must load dashboard context before rendering"
grep -q "loadImportsContext(pool, ctx)" src/main.nim || fail "main must load imports context before rendering"
grep -q "loadPlanContext(pool, ctx, request.pathParams\[\"id\"\])" src/main.nim || fail "main must load plan detail context by route id"

grep -q "page.goto" tests/e2e/batch014-ui.spec.ts || fail "Batch 014 E2E must navigate a browser page, not only inspect source"
grep -q "setViewportSize" tests/e2e/batch014-ui.spec.ts || fail "Batch 014 E2E must include viewport evidence"
grep -q "getByRole" tests/e2e/batch014-ui.spec.ts || fail "Batch 014 E2E must assert browser-visible accessible roles"
grep -q "tests/verify_batch_014_validation_recovery.sh" tests/run_tests.sh || fail "validation recovery verifier must be wired into regression"

echo "Batch 014 validation recovery passed"
