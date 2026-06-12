#!/usr/bin/env bash
set -euo pipefail

fail() { echo "batch 015 UI screen verification failed: $1" >&2; exit 1; }

[ -f src/ui/routes.nim ] || fail "missing src/ui/routes.nim"
[ -f src/ui/page_context.nim ] || fail "missing src/ui/page_context.nim"
[ -f src/services/ui_read_models.nim ] || fail "missing src/services/ui_read_models.nim"

# Authenticated UI route inventory from PRD §5b/§8.
grep -q 'router.get("/"' src/main.nim || fail "dashboard route must be bound"
grep -q 'router.get("/imports"' src/main.nim || fail "imports route must be bound"
grep -q 'router.get("/assets"' src/main.nim || fail "assets route must be bound"
grep -q 'router.get("/tariffs"' src/main.nim || fail "tariffs route must be bound"
grep -q 'router.get("/plans/@id"' src/main.nim || fail "plan detail route must be bound"
grep -q 'router.get("/replay"' src/main.nim || fail "replay route must be bound"
grep -q 'router.get("/settings/integrations"' src/main.nim || fail "integrations settings route must be bound"
grep -q 'router.get("/settings"' src/main.nim || fail "tenant settings route must be bound"

grep -q 'uiAuthContext' src/main.nim || fail "UI routes must resolve authenticated tenant context"
grep -q 'withUiContext' src/main.nim || fail "UI pages must use authenticated UI context"

# Dashboard must expose risk, forecast, plan summaries, and real run actions.
grep -q 'Current peak risk' src/ui/routes.nim || fail "dashboard current peak risk missing"
grep -q 'Latest forecast' src/ui/routes.nim || fail "dashboard latest forecast missing"
grep -q 'Latest plans' src/ui/routes.nim || fail "dashboard latest plans missing"
grep -Eq 'hx-post=(\\)?"/api/forecasts(\\)?"' src/ui/routes.nim || fail "dashboard run forecast control must post to existing forecast API"
grep -Eq 'hx-post=(\\)?"/api/plans(\\)?"' src/ui/routes.nim || fail "dashboard run plan control must post to existing plan API"

# Imports must cover all import types plus privacy and line-error inspection states.
grep -q 'facility operational data' src/ui/routes.nim || fail "imports privacy warning missing"
grep -q 'Line-error inspection' src/ui/routes.nim || fail "imports line-error inspection missing"
for endpoint in '/api/imports/readings' '/api/imports/tariffs' '/api/imports/assets' '/api/imports/forecasts'; do
  grep -q "$endpoint" src/ui/routes.nim || fail "imports screen missing upload form for $endpoint"
done
grep -q 'completed_with_errors' src/ui/routes.nim || fail "imports screen must disclose validation/error states"

# Assets/tariffs must be admin-only and expose create/edit/activate/retire flows.
grep -q 'admin only' src/ui/routes.nim || fail "admin-only copy missing"
grep -q 'Create asset' src/ui/routes.nim || fail "asset create flow missing"
grep -q 'Edit asset' src/ui/routes.nim || fail "asset edit flow missing"
grep -q 'Activate asset' src/ui/routes.nim || fail "asset activate flow missing"
grep -q 'Retire asset' src/ui/routes.nim || fail "asset retire flow missing"
grep -q 'Create draft tariff' src/ui/routes.nim || fail "tariff create flow missing"
grep -q 'Edit tariff' src/ui/routes.nim || fail "tariff edit flow missing"
grep -q 'Activate tariff' src/ui/routes.nim || fail "tariff activate flow missing"
grep -q 'Retire tariff' src/ui/routes.nim || fail "tariff retire flow missing"
if grep -q 'Edit endpoint pending\|Activate endpoint pending\|Retire endpoint pending' src/ui/routes.nim; then
  fail "admin edit/activate/retire controls must not be placeholder buttons"
fi

# Plan detail must show business explanations, exports, and decision affordances without mutating snapshots here.
grep -q 'Recommended actions' src/ui/routes.nim || fail "plan recommended actions missing"
grep -q 'Rejected actions' src/ui/routes.nim || fail "plan rejected actions missing"
grep -q 'Binding constraints' src/ui/routes.nim || fail "plan binding constraints missing"
grep -q 'Savings estimate' src/ui/routes.nim || fail "plan savings estimate missing"
grep -q 'Decision controls' src/ui/routes.nim || fail "plan decision controls missing"
grep -q 'Export JSON' src/ui/routes.nim || fail "plan JSON export link missing"

# Replay, integrations, and tenant settings screens must render their state tables and disabled-integration behavior.
grep -q 'renderReplay' src/ui/routes.nim || fail "replay renderer missing"
grep -q 'Replay and backtest' src/ui/routes.nim || fail "replay screen heading missing"
grep -q 'planner / no-action / threshold' src/ui/routes.nim || fail "replay policy comparison copy missing"
grep -q 'renderIntegrations' src/ui/routes.nim || fail "integrations renderer missing"
grep -q 'Disabled integrations never block core planning' src/ui/routes.nim || fail "disabled integration behavior missing"
grep -q 'renderSettings' src/ui/routes.nim || fail "tenant settings renderer missing"
grep -q 'Tenant identity and users' src/ui/routes.nim || fail "tenant settings heading missing"

grep -q 'loadReplayContext' src/ui/page_context.nim || fail "replay context loader missing"
grep -q 'loadIntegrationContext' src/ui/page_context.nim || fail "integration context loader missing"
grep -q 'loadSettingsContext' src/ui/page_context.nim || fail "settings context loader missing"
grep -q 'loadReplayRunsForUi' src/services/ui_read_models.nim || fail "replay read model service missing"
grep -q 'loadIntegrationSettingsForUi' src/services/ui_read_models.nim || fail "integration read model service missing"
grep -q 'loadTenantSettingsForUi' src/services/ui_read_models.nim || fail "tenant settings read model service missing"

if grep -q 'db_connector\|repositories\|FROM forecasts\|FROM imports\|FROM tariffs\|FROM curtailment_plans\|FROM replay_runs\|FROM integration_settings\|FROM tenants' src/ui/page_context.nim; then
  fail "UI page context must not query repositories/SQL directly; use service DTO loaders"
fi

# Frontend quality evidence hooks.
grep -q 'min-height:44px' src/ui/routes.nim || fail "touch targets must stay >=44px"
grep -q 'prefers-reduced-motion' src/ui/routes.nim || fail "reduced-motion support missing"
grep -q 'font-display:swap' src/ui/routes.nim || fail "non-generic font loading with swap missing"
grep -q 'operational data is sensitive' src/ui/routes.nim || fail "privacy copy missing"

grep -q 'tests/verify_batch_015_ui_screens.sh' tests/run_tests.sh || fail "batch 015 verifier must be wired into regression"

echo "Batch 015 UI screen verification passed"
