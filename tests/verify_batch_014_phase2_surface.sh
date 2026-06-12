#!/usr/bin/env bash
set -euo pipefail

fail() { echo "batch 014 phase2 surface check failed: $1" >&2; exit 1; }

[ -f src/jobs/job_repository.nim ] || fail "missing src/jobs/job_repository.nim"
[ -f src/jobs/job_runner.nim ] || fail "missing src/jobs/job_runner.nim"
[ -f src/ui/routes.nim ] || fail "missing src/ui/routes.nim"

grep -q "pg_try_advisory_lock" src/jobs/job_repository.nim || fail "job repository must claim jobs with pg_try_advisory_lock"
grep -q "payloadSnapshot" src/jobs/job_repository.nim || fail "job repository must expose immutable payload snapshots"
grep -q "markJobRetrying" src/jobs/job_repository.nim || fail "job repository must persist retrying transitions"
grep -q "markJobCompleted" src/jobs/job_repository.nim || fail "job repository must persist completed transitions"
grep -q "runWorkerLoop" src/jobs/job_runner.nim || fail "worker loop must be callable from APP_MODE=worker"
grep -Eq "runWorkerLoop\(pool, cfg(, cfg\.workerOnce)?\)" src/main.nim || fail "APP_MODE=worker must wire into job runner"

grep -q "uiAuthContext" src/main.nim || fail "UI routes must require JWT tenant authentication"
grep -q "renderAuthRequired" src/ui/routes.nim || fail "authenticated UI 401 state missing"
grep -q "renderDashboard" src/ui/routes.nim || fail "dashboard renderer missing"
grep -q "renderImports" src/ui/routes.nim || fail "imports renderer missing"
grep -q "renderAssets" src/ui/routes.nim || fail "assets renderer missing"
grep -q "renderTariffs" src/ui/routes.nim || fail "tariffs renderer missing"
grep -q "renderPlanDetail" src/ui/routes.nim || fail "plan detail renderer missing"
grep -q "facility operational data" src/ui/routes.nim || fail "imports privacy warning missing"
grep -q "recommended actions" src/ui/routes.nim || fail "plan detail recommended actions copy missing"
grep -q "rejected actions" src/ui/routes.nim || fail "plan detail rejected actions copy missing"
grep -q "binding constraints" src/ui/routes.nim || fail "plan detail binding constraints copy missing"
grep -q "admin only" src/ui/routes.nim || fail "admin-only admin screen copy missing"

grep -q 'router.get("/"' src/main.nim || fail "dashboard route not bound"
grep -q 'router.get("/imports"' src/main.nim || fail "imports route not bound"
grep -q 'router.get("/assets"' src/main.nim || fail "assets route not bound"
grep -q 'router.get("/tariffs"' src/main.nim || fail "tariffs route not bound"
grep -q 'router.get("/plans/@id"' src/main.nim || fail "plan detail route not bound"

grep -q "tests/verify_batch_014_phase2_surface.sh" tests/run_tests.sh || fail "batch 014 verifier not wired into regression"

echo "Batch 014 phase2 surface verification passed"
