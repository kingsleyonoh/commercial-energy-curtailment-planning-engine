#!/usr/bin/env bash
set -euo pipefail

fail() { echo "batch 017 Playwright flow verification failed: $1" >&2; exit 1; }

spec="tests/e2e/batch017-journeys.spec.ts"
[ -f "$spec" ] || fail "missing $spec"

grep -q "batch017-journeys.spec.ts" tests/run_tests.sh || fail "batch 017 verifier must be wired into regression"
grep -q "tests/verify_batch_017_playwright_flows.sh" tests/run_tests.sh || fail "batch 017 verifier must be wired into tests/run_tests.sh"

# The new E2E flows must be live-route specs, not synthetic HTML previews.
if grep -Eq 'data:text/html|page\.setContent|previewHtml' "$spec"; then
  fail "batch 017 specs must exercise live HTTP/UI routes, not synthetic HTML previews"
fi
grep -q "E2E_BASE_URL" tests/e2e/live_helpers.ts || fail "live server base URL configuration missing"
grep -q "webServer" playwright.config.ts || fail "live E2E must start the local server when no external URL is configured"
if grep -q "test.skip(apiBaseUrl.length === 0" "$spec"; then
  fail "live E2E must run against the local stack instead of skipping when E2E_BASE_URL is absent"
fi

# PRD §5b user journey: registration -> import -> forecast -> plan.
for token in \
  "/api/tenants/register" \
  "/tenants/me" \
  "/api/sites" \
  "/api/assets" \
  "/api/imports/readings" \
  "/api/imports/tariffs" \
  "/api/imports/assets" \
  "/api/forecasts" \
  "/api/plans"; do
  grep -q "$token" "$spec" tests/e2e/live_helpers.ts || fail "missing live journey endpoint $token"
done

grep -q "line-level import errors are visible" "$spec" || fail "import unhappy-path line-error flow missing"
grep -q "invalid confidence band is rejected" "$spec" || fail "plan unhappy-path confidence-band flow missing"

# PRD §5.4 decisions: accept/reject/modify must hit the decision API and preserve audit visibility.
grep -q "/api/plans/.*decision" "$spec" || fail "decision API flow missing"
for decision in accepted rejected modified; do
  grep -q "$decision" "$spec" || fail "decision flow must cover $decision"
done
grep -q "duplicate decisions conflict" "$spec" || fail "decision duplicate-conflict unhappy path missing"
grep -q "original_snapshot" "$spec" || fail "decision flow must assert original snapshot visibility"

# PRD §5.5 replay: planner/no-action/threshold comparison and exports.
grep -q "/api/replays" "$spec" || fail "replay API flow missing"
grep -q "planner" "$spec" || fail "replay planner policy assertion missing"
grep -q "no_action" "$spec" || fail "replay no_action policy assertion missing"
grep -q "threshold" "$spec" || fail "replay threshold policy assertion missing"
grep -q "export.csv" "$spec" || fail "replay CSV export flow missing"
grep -q "export.json" "$spec" || fail "replay JSON export flow missing"
grep -q "invalid replay policy is rejected" "$spec" || fail "replay unhappy-path invalid-policy flow missing"

# Mobile urgent decision: live plan detail UI at 390px with accessible constraints and >=44px touch targets.
grep -q "setViewportSize({ width: 390" "$spec" || fail "mobile urgent decision viewport missing"
grep -q "/plans/" "$spec" || fail "mobile flow must open plan detail route"
grep -q "Binding constraints" "$spec" || fail "mobile flow must inspect binding constraints"
grep -q "Reject with reason" "$spec" || fail "mobile urgent rejection control missing"
grep -q "boundingBox" "$spec" || fail "mobile flow must measure touch target size"
grep -q "toBeGreaterThanOrEqual(44" "$spec" || fail "mobile touch targets must be asserted >=44px"
grep -q "Authentication required" "$spec" || fail "mobile unauthenticated unhappy path missing"

# Frontend quality evidence hooks for this batch's result flags.
grep -q "MOBILE_VIEWPORT_PASS" PRODUCT.md DESIGN.md || fail "mobile evidence flag must remain documented"
grep -q "PRIVACY_MATRIX_PASS" PRODUCT.md DESIGN.md || fail "privacy evidence flag must remain documented"
grep -q "BUNDLE_DYNAMIC_IMPORT_AUDIT_PASS" PRODUCT.md DESIGN.md || fail "bundle evidence flag must remain documented"

echo "Batch 017 Playwright flow verification passed"
