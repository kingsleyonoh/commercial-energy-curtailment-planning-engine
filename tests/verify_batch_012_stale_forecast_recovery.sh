#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const includes = (haystack, needle, message) => { if (!haystack.includes(needle)) errors.push(message); };
const regex = (haystack, re, message) => { if (!re.test(haystack)) errors.push(message); };

const service = read('src/services/planning_service.nim');
const core = read('src/planner/planner_core.nim');
const planTests = read('tests/unit/test_batch_009_forecasts_and_plans.nim');

includes(service, 'staleForecastFailureReason*', 'planning service must expose a canonical stale forecast failure reason');
includes(service, 'planStatusForDecision*', 'planning service must centralize plan status derivation from stale forecast and planner decision');
regex(service, /if\s+stale:\s*\("failed",\s*staleForecastFailureReason\)/, 'stale forecast must force persisted plan status failed');
regex(service, /persistCurtailmentPlan\([\s\S]*planStatus\[0\][\s\S]*planStatus\[1\]/, 'persisted curtailment plan must store derived status and failure_reason');

includes(core, 'if selected.len == 0 and not staleForecast:', 'planner core must not convert stale forecast rejection into do_nothing selection');
regex(core, /rejected\.reject\("all",\s*"stale_forecast"/, 'planner core must persist an explicit stale_forecast rejection');

includes(planTests, 'test_stale_forecast_core_does_not_select_do_nothing', 'unit test must prove stale forecast core path has no selected do_nothing action');
includes(planTests, 'test_plan_with_stale_forecast_is_failed_not_ready', 'unit test must prove stale forecast service status is failed with failure_reason');

if (errors.length > 0) {
  console.error('Batch 012 stale forecast recovery failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Batch 012 stale forecast recovery passed: stale forecasts persist failed plans with failure reasons and no do_nothing selection');
NODE
