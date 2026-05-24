#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const includes = (haystack, needle, message) => { if (!haystack.includes(needle)) errors.push(message); };
const regex = (haystack, re, message) => { if (!re.test(haystack)) errors.push(message); };

const routes = read('src/api/routes.nim');
for (const route of [
  'POST /api/imports/readings',
  'POST /api/imports/tariffs',
  'POST /api/imports/assets',
  'POST /api/imports/forecasts'
]) {
  includes(routes, route, `import endpoint not routed: ${route}`);
}
for (const handler of ['handleImportReadings*', 'handleImportTariffs*', 'handleImportAssets*', 'handleImportForecasts*']) {
  includes(routes, `proc ${handler}`, `missing import handler ${handler}`);
}
includes(routes, 'requireResolvedTenant(pool, cfg, headers)', 'import handlers must resolve tenant before parsing');

const main = read('src/main.nim');
for (const path of ['/api/imports/readings', '/api/imports/tariffs', '/api/imports/assets', '/api/imports/forecasts']) {
  includes(main, `router.post("${path}"`, `main must bind ${path}`);
}

const importService = read('src/imports/import_service.nim');
for (const symbol of ['parseImportPayload*', 'importReadings*', 'importTariffs*', 'importAssets*', 'importForecasts*', 'ImportReport*']) {
  includes(importService, symbol, `import service missing ${symbol}`);
}
for (const behavior of ['missing_interval', 'duplicate_interval', 'dst_crossing', 'tenant_isolation_violation', 'completed_with_errors']) {
  includes(importService, behavior, `import correctness behavior missing: ${behavior}`);
}
includes(importService, 'ctx.tenantId', 'imports must use tenant context');
includes(importService, 'sourcePriorityRank', 'duplicate intervals must use source priority');

const assetInputs = read('src/validation/asset_inputs.nim');
const assetTypes = ['building_load', 'battery', 'solar', 'flexible_process'];
const inputs = ['meter_kw', 'battery_soc', 'forecast_kw', 'comfort_limit', 'max_cycles'];
for (const asset of assetTypes) {
  for (const input of inputs) {
    includes(assetInputs, `asset_${asset}_requires_${input}*`, `missing asset/input matrix symbol asset_${asset}_requires_${input}`);
    const fixture = `tests/fixtures/assets/${asset}_${input}.json`;
    if (!fs.existsSync(fixture)) errors.push(`missing asset/input fixture ${fixture}`);
  }
}
includes(assetInputs, 'validateAssetTelemetry*', 'asset telemetry validator missing');

const actionMatrix = read('src/planner/action_matrix.nim');
for (const tariff of ['flat_rate', 'time_of_use', 'demand_charge', 'critical_peak']) {
  for (const action of ['curtail', 'shift_load', 'charge_battery', 'discharge_battery', 'do_nothing']) {
    includes(actionMatrix, `tariff_${tariff}_allows_${action}*`, `missing tariff/action rule tariff_${tariff}_allows_${action}`);
    includes(actionMatrix, `test_${tariff}_${action}_matrix`, `missing tariff/action test marker test_${tariff}_${action}_matrix`);
  }
}
includes(actionMatrix, 'flat_rate_curtail_reason', 'flat-rate curtail rejection reason missing');

const forecast = read('src/forecast/forecast_builder.nim');
for (const symbol of ['buildForecast*', 'ForecastBandSet*', 'isForecastStale*', 'confidenceBandCorrect*']) {
  includes(forecast, symbol, `forecast builder missing ${symbol}`);
}
for (const band of ['p10', 'p50', 'p90']) includes(forecast, band, `forecast band missing ${band}`);
includes(forecast, 'missing data widens p10/p90', 'forecast missing-data widening rule must be documented in code');
includes(forecast, 'stale forecast cannot be used', 'stale forecast rule must be documented in code');

const tests = read('tests/unit/test_batch_008_matrix_and_forecast.nim');
for (const name of [
  'test_flat_rate_curtail_matrix', 'test_time_of_use_discharge_battery_matrix',
  'test_asset_battery_battery_soc_matrix', 'test_asset_solar_comfort_limit_matrix',
  'test_forecast_confidence_band_ordering', 'test_stale_forecast_rejected'
]) includes(tests, name, `missing unit test ${name}`);

for (const fixture of [
  'tests/fixtures/imports/readings_missing_data.csv',
  'tests/fixtures/imports/readings_duplicate_interval.csv',
  'tests/fixtures/imports/readings_dst_crossing.csv',
  'tests/fixtures/imports/readings_tenant_isolation.json'
]) if (!fs.existsSync(fixture)) errors.push(`missing import fixture ${fixture}`);

if (errors.length > 0) {
  console.error('Batch 008 verification failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Batch 008 verification passed');
NODE
