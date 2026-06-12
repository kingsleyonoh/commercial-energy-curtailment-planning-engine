#!/usr/bin/env bash
set -euo pipefail

fail() { echo "batch 015 bugfix UI admin validation failed: $1" >&2; exit 1; }

[ -f src/services/ui_admin_commands.nim ] || fail "missing UI admin command service"
[ -f src/main.nim ] || fail "missing main route binding"
[ -f src/ui/routes.nim ] || fail "missing UI routes/templates"

# Admin asset create must collect the telemetry/constraints that /api/assets
# forwards into tenant_service.addAsset -> missingRequiredTelemetry.
asset_create_segment=$(awk '/proc adminCreatePanel\(kind: string; admin: bool\): string =/{capture=1} capture{print} /proc renderAssets/{capture=0}' src/ui/routes.nim)
printf '%s' "$asset_create_segment" | grep -q 'hx-post=\\"/api/assets\\"' || fail "asset create form must post to /api/assets"
printf '%s' "$asset_create_segment" | grep -q 'name=\\"constraints\\"' || fail "asset create form must include constraints JSON field"
printf '%s' "$asset_create_segment" | grep -q 'Telemetry constraints' || fail "asset create form must explain required telemetry constraints"
printf '%s' "$asset_create_segment" | grep -q 'meter_kw' || fail "asset create form must surface meter telemetry requirement"
printf '%s' "$asset_create_segment" | grep -q 'forecast_kw' || fail "asset create form must surface forecast telemetry requirement"
printf '%s' "$asset_create_segment" | grep -q 'battery_soc' || fail "asset create form must surface battery telemetry requirement"
printf '%s' "$asset_create_segment" | grep -q 'comfort_limit' || fail "asset create form must surface load/flexible telemetry requirement"
printf '%s' "$asset_create_segment" | grep -q 'max_cycles' || fail "asset create form must surface battery cycle telemetry requirement"
grep -q 'constraintsForCreateAsset' src/api/routes.nim || fail "/api/assets must normalize UI constraints payloads before validation"
grep -Eq 'parseJson\(body\{"constraints"\}\.getStr|parseObjectConstraint' src/api/routes.nim || fail "/api/assets must parse textarea JSON constraints into an object"

# Admin asset mutations must reuse the source-of-truth asset/input validator before
# edits or activation can persist active records.
grep -q 'validation/asset_inputs' src/services/ui_admin_commands.nim || fail "UI admin command service must import shared asset/input validator"
grep -Eq 'missingRequiredTelemetry|validateAssetTelemetry' src/services/ui_admin_commands.nim || fail "asset edit/activate must call shared telemetry validation"
grep -q 'ASSET_TELEMETRY_INVALID' src/services/ui_admin_commands.nim || fail "asset validation failures must expose ASSET_TELEMETRY_INVALID"

# Admin tariff mutations must reuse the import/planner tariff validation contract before
# edits or activation can persist source-of-truth rules.
grep -Eq 'imports/import_service|planner/action_matrix|validation/tariff' src/services/ui_admin_commands.nim || fail "UI admin command service must import shared tariff validation source"
grep -Eq 'parseTariff|tariffAllowsAction|validateTariff' src/services/ui_admin_commands.nim || fail "tariff edit/activate must call shared tariff validation"
grep -q 'INVALID_TARIFF_RULE' src/services/ui_admin_commands.nim || fail "tariff validation failures must expose INVALID_TARIFF_RULE"

# Cookie-backed UI POSTs require CSRF protection in the route command path and forms.
grep -q 'requireUiCsrf' src/main.nim || fail "UI POST handlers must call a CSRF guard"
grep -q 'csrf_token' src/ui/routes.nim || fail "UI forms must include a CSRF token"
grep -Eq 'SameSite|sameSite|Origin|Referer|X-CSRF-Token|csrf' src/main.nim || fail "CSRF guard must bind token/origin checks to UI POSTs"

# Tenant settings must expose the PRD-required admin key action to invite users,
# and the affordance must be wired through the same admin/CSRF command path.
grep -Eq 'Invite users|Invite user' src/ui/routes.nim || fail "tenant settings must expose an invite users key action"
grep -q '/ui/settings/users/invite' src/ui/routes.nim || fail "tenant settings invite form must post to a UI users invite route"
grep -q 'router.post("/ui/settings/users/invite"' src/main.nim || fail "settings invite route must be bound"
grep -q 'inviteUserForUi' src/services/ui_admin_commands.nim || fail "settings invite route must call a UI admin command"
grep -q 'INSERT INTO users' src/services/ui_admin_commands.nim || fail "invite command must create a tenant-scoped user record"
grep -Eq 'ensureUserRoleForUi|unsupported user role' src/services/ui_admin_commands.nim || fail "invite command must validate user role input"

# Recovery verifier must run as part of full regression.
grep -q 'tests/verify_batch_015_bugfix_ui_admin_validation.sh' tests/run_tests.sh || fail "bugfix verifier must be wired into regression"

echo "Batch 015 bugfix UI admin validation verification passed"
