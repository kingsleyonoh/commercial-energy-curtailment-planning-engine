#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const includes = (haystack, needle, message) => { if (!haystack.includes(needle)) errors.push(message); };
const regex = (haystack, re, message) => { if (!re.test(haystack)) errors.push(message); };

const routes = read('src/api/routes.nim');
includes(routes, 'proc requireRole*', 'routes must expose a shared role authorization guard');
includes(routes, 'FORBIDDEN', 'role authorization failures must return FORBIDDEN evidence');
for (const [handler, roles] of [
  ['handleCreateSite', 'trAdmin'],
  ['handleCreateAsset', 'trAdmin'],
  ['handleImportReadings', 'trOperator'],
  ['handleImportTariffs', 'trAdmin'],
  ['handleImportAssets', 'trAdmin'],
  ['handleImportForecasts', 'trOperator'],
  ['handleCreateForecast', 'trOperator'],
  ['handleCreatePlan', 'trOperator'],
]) {
  const body = (routes.match(new RegExp(`proc ${handler}\\*[\\s\\S]*?(?=\\nproc )`)) || [''])[0];
  includes(body, 'requireRole(', `${handler} must authorize by role before side effects`);
  includes(body, roles, `${handler} must include expected minimum role ${roles}`);
}

const tenantService = read('src/services/tenant_service.nim');
includes(tenantService, '../validation/asset_inputs', 'API asset service must share the asset telemetry validator');
regex(tenantService, /proc addAsset\*[\s\S]*missingRequiredTelemetry\(assetType, constraints\)/, 'POST /api/assets must reject assets missing required matrix telemetry before persistence');

const planner = read('src/planner/planner_core.nim');
includes(planner, '../validation/asset_inputs', 'planner must import the shared asset/input validator');
includes(planner, 'rejectMissingAssetTelemetry', 'planner must reject assets missing required telemetry before economics');
includes(planner, 'missingRequiredTelemetry(asset.assetType, asset.constraints)', 'planner telemetry rejection must evaluate asset constraints through the matrix');
includes(planner, 'addShiftLoadAction', 'planner must generate shift_load candidates');
includes(planner, 'addChargeBatteryAction', 'planner must generate charge_battery candidates');
includes(planner, 'patShiftLoad', 'planner must route shift_load through tariff/action matrix decisions');
includes(planner, 'patChargeBattery', 'planner must route charge_battery through tariff/action matrix decisions');
includes(planner, '"action_type": "shift_load"', 'shift_load must be observable in selected plan actions');
includes(planner, '"action_type": "charge_battery"', 'charge_battery must be observable in selected plan actions');
includes(planner, 'ASSET_TELEMETRY_INVALID', 'planner must persist missing asset telemetry as rejected action reasons');

const unit = read('tests/unit/test_batch_009_forecasts_and_plans.nim');
includes(unit, 'test_plan_selects_shift_load_from_matrix_candidate', 'unit coverage must prove shift_load matrix reachability through planner output');
includes(unit, 'test_plan_selects_charge_battery_from_matrix_candidate', 'unit coverage must prove charge_battery matrix reachability through planner output');
includes(unit, 'test_plan_rejects_asset_missing_required_telemetry_before_scoring', 'unit coverage must prove asset telemetry rejection before economics');

if (errors.length > 0) {
  console.error('Batch 010 validation recovery failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Batch 010 validation recovery passed');
NODE
