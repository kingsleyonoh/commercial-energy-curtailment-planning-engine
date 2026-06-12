#!/usr/bin/env bash
set -euo pipefail
node <<'NODE'
const fs = require('fs');
function read(path) { if (!fs.existsSync(path)) throw new Error(`${path} is missing`); return fs.readFileSync(path, 'utf8'); }
function includes(path, token, message) { const text = read(path); if (!text.includes(token)) throw new Error(message + ` (missing ${token} in ${path})`); }
function regex(path, pattern, message) { const text = read(path); if (!pattern.test(text)) throw new Error(message + ` (pattern ${pattern} missing in ${path})`); }
function notRegex(path, pattern, message) { const text = read(path); if (pattern.test(text)) throw new Error(message + ` (forbidden pattern ${pattern} in ${path})`); }

// Operator decision API and service: role, expiry, duplicate-decision conflict, snapshot preservation.
includes('src/services/feedback_service.nim', 'submitPlanDecision*', 'feedback service must expose submitPlanDecision');
includes('src/services/feedback_service.nim', 'DecisionPayload', 'feedback service must validate a typed decision payload');
includes('src/services/feedback_service.nim', 'PLAN_EXPIRED', 'expired ready plans must be rejected before feedback insert');
includes('src/services/feedback_service.nim', 'DUPLICATE_PLAN_DECISION', 'duplicate decisions must return conflict');
includes('src/services/feedback_service.nim', 'original_snapshot', 'feedback must preserve the original planner snapshot');
regex('src/services/feedback_service.nim', /trAdmin[\s\S]*trOperator|trOperator[\s\S]*trAdmin/, 'decision service must authorize only admin/operator roles');
notRegex('src/services/feedback_service.nim', /SET\s+plan_actions/i, 'modified decisions must not overwrite original curtailment_plans.plan_actions');
includes('src/db/planning_repositories.nim', 'getPlanForDecision*', 'repository must load tenant-scoped plan for decision');
includes('src/db/planning_repositories.nim', 'feedbackExistsForPlan*', 'repository must check duplicate feedback per plan');
includes('src/db/planning_repositories.nim', 'insertOperatorFeedback*', 'repository must insert operator_feedback with snapshot');
includes('src/db/planning_repositories.nim', 'transitionPlanAfterFeedback*', 'repository must transition plan status after feedback');
includes('src/api/routes.nim', 'handlePlanDecision*', 'API must expose plan decision handler');
includes('src/api/routes.nim', 'POST /api/plans/:id/decision', 'route inventory must include decision endpoint');
includes('src/api/routes.nim', 'JWT_REQUIRED', 'decision endpoint must require JWT actor identity, not API key service auth');
regex('src/api/routes.nim', /requireRole\(tenant, \[trAdmin, trOperator\]/, 'decision endpoint must require admin/operator roles');
includes('src/main.nim', 'POST /api/plans/:id/decision', 'main route manifest must include decision endpoint');

// UI: accept/reject/modify controls are live, audit-visible, accessible, and no longer disabled placeholders.
includes('src/ui/routes.nim', 'hx-post="/api/plans/:id/decision"', 'plan detail UI must submit decisions to the API via reachable path');
includes('src/ui/routes.nim', '/decision', 'plan detail UI must wire to decision endpoint');
includes('src/ui/routes.nim', 'reason_code', 'decision UI must collect mandatory reason_code');
includes('src/ui/routes.nim', 'modified_actions', 'modify UI must collect modified_actions without changing original snapshot');
includes('src/ui/routes.nim', 'Operator feedback audit', 'plan detail UI must render feedback audit visibility');
includes('src/ui/routes.nim', 'original_snapshot', 'audit UI must disclose preserved original snapshot');
notRegex('src/ui/routes.nim', /Accept<\/button>\s*<button disabled|Accept\" disabled|Accept<\/button> <button disabled/, 'decision controls must not remain disabled placeholders');
includes('src/services/ui_read_models.nim', 'loadFeedbackForPlan', 'UI read model must load operator feedback through service boundary');
includes('src/ui/page_context.nim', 'feedback', 'plan page context must carry feedback audit rows');

// Expiry job and local in-app alert banner.
includes('src/services/feedback_service.nim', 'runPlanExpiryChecker*', 'expiry checker service must be callable by jobs');
includes('src/db/planning_repositories.nim', 'expireReadyPlans*', 'repository must atomically expire stale ready plans');
includes('src/jobs/job_runner.nim', 'runPlanExpiryChecker', 'job runner must dispatch plan_expiry_checker to service');
includes('src/services/ui_read_models.nim', 'loadLocalAlertsForUi', 'UI read model must expose local in-app alerts');
includes('src/ui/routes.nim', 'energy.plan_expired', 'local alert banner must identify plan expiry events');
regex('src/ui/routes.nim', /role=['\"]alert['\"]/, 'alert banner must be accessible as an alert');

// Replay engine, golden fixture, API, and export parity.
includes('src/replay/replay_engine.nim', 'runReplayBacktest*', 'replay engine must expose runReplayBacktest');
includes('src/replay/replay_engine.nim', 'duckdb', 'replay engine must use DuckDB/DuckDB-compatible runner for historical scans');
includes('src/replay/replay_engine.nim', 'planner', 'replay engine must simulate planner policy');
includes('src/replay/replay_engine.nim', 'no_action', 'replay engine must simulate no-action policy');
includes('src/replay/replay_engine.nim', 'threshold', 'replay engine must simulate threshold policy');
includes('src/replay/replay_engine.nim', 'same_historical_input_snapshot', 'replay summary must prove all policies use the same input snapshot');
includes('src/jobs/job_runner.nim', 'runReplayBacktest', 'job runner must dispatch replay_backtest to replay engine');
includes('src/db/planning_repositories.nim', 'createReplayRun*', 'repository must create replay_runs records');
includes('src/db/planning_repositories.nim', 'getReplayRunById*', 'repository must load replay_runs by tenant/id');
includes('src/db/planning_repositories.nim', 'completeReplayRun*', 'repository must store replay result summary');
includes('src/api/routes.nim', 'handleCreateReplay*', 'API must expose replay creation handler');
includes('src/api/routes.nim', 'handleGetReplay*', 'API must expose replay read handler');
includes('src/api/routes.nim', 'handleExportReplay*', 'API must expose replay export handler');
for (const route of ['POST /api/replays', 'GET /api/replays/:id', 'GET /api/replays/:id/export.csv', 'GET /api/replays/:id/export.json']) {
  includes('src/api/routes.nim', route, `route inventory missing ${route}`);
  includes('src/main.nim', route, `main route manifest missing ${route}`);
}
includes('src/ui/routes.nim', 'hx-post="/api/replays"', 'replay UI must provide live run control');
includes('src/ui/routes.nim', '/api/replays/', 'replay UI must link exports to replay API');
includes('src/services/ui_read_models.nim', 'same_historical_input_snapshot', 'UI replay rows must disclose shared input snapshot evidence');
includes('tests/fixtures/replay/golden_12_month.csv', 'observed_at,kw', 'golden replay CSV fixture must exist');
includes('tests/fixtures/replay/golden_12_month_expected.json', 'planner', 'golden expected replay JSON must include planner policy');
includes('tests/fixtures/replay/golden_12_month_expected.json', 'no_action', 'golden expected replay JSON must include no_action policy');
includes('tests/fixtures/replay/golden_12_month_expected.json', 'threshold', 'golden expected replay JSON must include threshold policy');

console.log('Batch 016 feedback/replay verification passed');
NODE
