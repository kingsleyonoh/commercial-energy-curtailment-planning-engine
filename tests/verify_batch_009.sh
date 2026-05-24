#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const includes = (haystack, needle, message) => { if (!haystack.includes(needle)) errors.push(message); };
const regex = (haystack, re, message) => { if (!re.test(haystack)) errors.push(message); };

const routes = read('src/api/routes.nim');
for (const route of ['POST /api/forecasts', 'GET /api/forecasts/:id', 'POST /api/plans', 'GET /api/plans', 'GET /api/plans/:id']) {
  includes(routes, route, `route inventory missing ${route}`);
}
for (const handler of ['handleCreateForecast*', 'handleGetForecast*', 'handleCreatePlan*', 'handleListPlans*', 'handleGetPlan*']) {
  includes(routes, `proc ${handler}`, `missing API handler ${handler}`);
}
for (const required of ['valid API key or JWT required', 'forecast not found', 'plan not found', 'malformed JSON request body']) {
  includes(routes, required, `API error path missing: ${required}`);
}
includes(routes, 'path.startsWith("/api/forecasts/")', 'forecast detail route must handle dynamic ids');
includes(routes, 'path.startsWith("/api/plans/")', 'plan detail route must handle dynamic ids');

const main = read('src/main.nim');
for (const path of ['/api/forecasts', '/api/forecasts/@id', '/api/plans', '/api/plans/@id']) {
  includes(main, path, `main router must bind ${path}`);
}

const service = read('src/services/planning_service.nim');
for (const symbol of ['createForecast*', 'getForecast*', 'createPlan*', 'listPlans*', 'getPlan*']) {
  includes(service, symbol, `planning service missing ${symbol}`);
}
for (const behavior of ['buildForecast', 'confidenceBandCorrect', 'generateCurtailmentPlan', 'isForecastStale', 'captureTenantSiteSnapshot']) {
  includes(service, behavior, `planning service missing business behavior ${behavior}`);
}

const repos = read('src/db/planning_repositories.nim');
for (const symbol of ['persistForecast*', 'getForecastById*', 'findActiveTariffForPlan*', 'getTariffForPlan*', 'listAssetsForPlan*', 'persistCurtailmentPlan*', 'listCurtailmentPlans*', 'getCurtailmentPlanById*', 'captureTenantSiteSnapshot*']) {
  includes(repos, symbol, `planning repository missing ${symbol}`);
}
for (const sql of ['INSERT INTO forecasts', 'FROM forecasts WHERE tenant_id = ?::uuid AND id = ?::uuid', 'INSERT INTO curtailment_plans', 'FROM curtailment_plans WHERE tenant_id = ?::uuid', 'JOIN sites s ON s.tenant_id = t.id']) {
  includes(repos, sql, `planning repository missing tenant-scoped SQL: ${sql}`);
}

const planner = read('src/planner/planner_core.nim');
for (const symbol of ['PlannerAsset*', 'PlannerTariff*', 'generateCurtailmentPlan*', 'binding_constraints', 'expected_savings', 'comfort_risk', 'battery_cycle_impact']) {
  includes(planner, symbol, `planner core missing feasibility/scoring symbol ${symbol}`);
}
for (const rejection of ['tariff_matrix_rejected', 'battery_soc_limit', 'comfort_limit', 'battery_cycle_limit', 'stale_forecast']) {
  includes(planner, rejection, `planner rejected-action explanation missing ${rejection}`);
}
includes(planner, 'physical feasibility before economics', 'planner must document physical feasibility before economics');
regex(planner, /selectedActions:[\s\S]*rejectedActions:[\s\S]*savingsEstimate/, 'planner decision must return selected actions, rejected actions, and savings');

const tests = read('tests/unit/test_batch_009_forecasts_and_plans.nim');
for (const name of [
  'test_create_forecast_requires_site_and_window',
  'test_forecast_detail_is_tenant_scoped',
  'test_plan_rejects_flat_rate_curtail_with_reason',
  'test_plan_blocks_battery_discharge_below_soc_limit',
  'test_plan_selects_feasible_action_with_savings_and_risk',
  'test_plan_api_routes_are_registered'
]) includes(tests, name, `missing unit test ${name}`);

if (errors.length > 0) {
  console.error('Batch 009 verification failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Batch 009 verification passed');
NODE
