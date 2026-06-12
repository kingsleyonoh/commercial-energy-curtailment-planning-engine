#!/usr/bin/env bash
set -euo pipefail
node <<'NODE'
const fs = require('fs');
function read(path) { if (!fs.existsSync(path)) throw new Error(`${path} is missing`); return fs.readFileSync(path, 'utf8'); }
const feedback = read('src/services/feedback_service.nim');
const replayService = read('src/services/replay_service.nim');
const replay = read('src/replay/replay_engine.nim');
const duckdb = read('src/replay/duckdb_runner.nim');
const dockerfile = read('Dockerfile');
const envExample = read('.env.example');

function fail(code, detail) { throw new Error(`${code}: ${detail}`); }

// PRD §5.4 reason codes are underscore tokens and must be accepted exactly as posted by the UI/API.
for (const code of ['comfort_risk', 'production_risk', 'forecast_doubt', 'manual_override', 'other']) {
  if (!feedback.includes(`"${code}"`)) fail('REASON_CODE_MISSING', `feedback service must explicitly allow ${code}`);
}
if (/allowedReasonCodes\.contains\(normalizeReasonCode\(payload\.reasonCode\)\)/.test(feedback)) {
  fail('REASON_CODE_NORMALIZE_MISMATCH', 'feedback service normalizes PRD underscore reason_code before comparing to underscore enum values');
}
if (/replace\([^\n]*_[^\n]*-[^\n]*\)/.test(feedback) || /replace\([^\n]*-[^\n]*_[^\n]*\)/.test(feedback)) {
  fail('REASON_CODE_TOKEN_REWRITE', 'reason_code validation must not rewrite underscore/hyphen tokens');
}

// PRD §5.5 replay policies are underscore tokens; parsing must not destroy no_action.
if (!/const\s+replayPolicies\s*=\s*\["planner",\s*"no_action",\s*"threshold"\]/.test(replayService)) {
  fail('REPLAY_POLICY_ENUM_MISSING', 'replay service must declare the PRD replay policy tokens');
}
if (/body\{"policies"\}[\s\S]{0,120}\.normalize/.test(replayService) || /proc\s+policiesFromBody[\s\S]*?\.normalize[\s\S]*?replayPolicies/.test(replayService)) {
  fail('REPLAY_POLICY_NORMALIZE_MISMATCH', 'replay policies must preserve underscore tokens such as no_action before enum comparison');
}
if (!/proc\s+replayPolicyToken\([^)]*\)[\s\S]*strip\([^)]*\)[\s\S]*toLowerAscii/.test(replayService)) {
  fail('REPLAY_POLICY_TOKEN_HELPER_MISSING', 'replay service must trim/case-fold policy text without Nim normalize underscore rewriting');
}

// PRD §5.5 replay planner policy must use the real planner core, not a separate fixed formula.
if (!/import\s+\.\.\/planner\/planner_core|from\s+\.\.\/planner\/planner_core\s+import/.test(replay)) {
  fail('REPLAY_PLANNER_POLICY_NOT_USING_PLANNER_CORE', 'replay_engine.nim must import planner_core');
}
if (!/generateCurtailmentPlan\(/.test(replay)) {
  fail('REPLAY_PLANNER_POLICY_NOT_USING_PLANNER_CORE', 'planner replay policy must call generateCurtailmentPlan');
}
if (/scan\.peakKw\s*\*\s*0\.12/.test(replay)) {
  fail('REPLAY_PLANNER_POLICY_BYPASS', 'planner replay policy still uses fixed 12% peak reduction formula');
}

// PRD §7 requires a DuckDB-backed historical scan path, not only an in-Nim loop.
if (!/execCmdEx\([^\n]*duckdb|duckdb_open|openDuckDb|DuckDB/.test(duckdb)) {
  fail('NO_REAL_DUCKDB_RUNTIME', 'duckdb_runner.nim must use a DuckDB runtime/API symbol');
}
if (!/SELECT[\s\S]*(SUM|sum)\(kwh\)[\s\S]*(MAX|max)\(kw\)/.test(duckdb)) {
  fail('NO_REAL_DUCKDB_QUERY', 'duckdb_runner.nim must execute DuckDB SQL for replay scans');
}
if (/for item in intervals:\s*\n\s*inc result\.intervalCount[\s\S]*result\.totalKwh[\s\S]*result\.peakKw/.test(duckdb)) {
  fail('NO_REAL_DUCKDB_RUNTIME', 'duckdb_runner.nim still computes the historical scan with an in-Nim loop');
}
if (!/DUCKDB_CLI_PATH/.test(duckdb)) {
  fail('DUCKDB_RUNTIME_CONFIG_MISSING', 'duckdb_runner.nim must read a configured DuckDB CLI path');
}
if (!/DUCKDB_RUNTIME_UNAVAILABLE/.test(duckdb) || !/DUCKDB_CLI_PATH/.test(duckdb)) {
  fail('DUCKDB_RUNTIME_FAIL_CLOSED_MISSING', 'duckdb runtime errors must identify the configured DuckDB CLI path');
}
if (!/duckdb_cli|duckdb_cli_path|duckdb\.org\/docs\/installation|duckdb_cli-linux/.test(dockerfile)) {
  fail('DUCKDB_RUNTIME_NOT_DECLARED', 'Dockerfile must install or declare the DuckDB runtime used by replay scans');
}
if (!/^DUCKDB_CLI_PATH=duckdb$/m.test(envExample)) {
  fail('DUCKDB_ENV_NOT_DOCUMENTED', '.env.example must document DUCKDB_CLI_PATH=duckdb');
}

console.log('Batch 016 business drift recovery verification passed');
NODE
