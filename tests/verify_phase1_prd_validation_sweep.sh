#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const includes = (haystack, needle, message) => { if (!haystack.includes(needle)) errors.push(message); };
const regex = (haystack, re, message) => { if (!re.test(haystack)) errors.push(message); };

const progress = read('docs/progress.md');
const prd = read('docs/commercial-energy-curtailment-planning-engine_prd.md');
const coreSchema = read('migrations/002_phase1_core_schema.sql');
const opsSchema = read('migrations/003_phase1_operations_schema.sql');
const routes = read('src/api/routes.nim');
const actionMatrix = read('src/planner/action_matrix.nim');
const assetInputs = read('src/validation/asset_inputs.nim');
const matrixTests = read('tests/unit/test_batch_008_matrix_and_forecast.nim');
const planTests = read('tests/unit/test_batch_009_forecasts_and_plans.nim');

const phase1Progress = (progress.match(/## Phase 1: Data, Tenant, and Planning Core(?<body>[\s\S]*?)(?:\n## Phase 2:|$)/) || {groups:{body:''}}).groups.body;
if (!phase1Progress) errors.push('progress.md missing Phase 1 body');

const supportTitle = '[FIX] Phase 1: Data, Tenant, and Planning Core support — run PRD validation sweep — PRD N/A (runtime support)';
if (!phase1Progress.includes(`- [x] ${supportTitle}`)) {
  errors.push('Phase 1 PRD validation support item must be present and ticked before Phase 1 close-out');
}
const supportIndex = phase1Progress.indexOf(supportTitle);
const auditIndex = phase1Progress.indexOf('[AUDIT] Phase 1 close-out');
if (supportIndex < 0 || auditIndex < 0 || supportIndex > auditIndex) {
  errors.push('Phase 1 PRD validation support item must appear before the Phase 1 audit close-out item');
}

const phase1Items = phase1Progress.split(/\r?\n/).filter((line) => /^- \[[ x]\]/.test(line));
for (const line of phase1Items) {
  if (!line.startsWith('- [x] ')) errors.push(`Phase 1 contains an unticked item during validation sweep: ${line}`);
}

const requiredPrdPhase1Phrases = [
  'Create Nim project, Docker Compose, config loader',
  'Implement `tenants`, `users`, API key auth, JWT auth, `GET /tenants/me`, and `POST /api/tenants/register`',
  'Implement first-run `nimble setup`',
  'Implement schema migrations for sites, assets, interval readings, tariffs, imports, forecasts, plans, feedback, replay runs, job runs, outbox events, and integration settings',
  'Implement shared utilities: `db_pool.nim`, `tenant_context.nim`, `time_series_loader.nim`, `tariff_evaluator.nim`, `planner_core.nim`, and `events_outbox.nim`',
  'Implement import endpoints and parser fixtures for readings, tariffs, and assets',
  'Implement asset telemetry validators and tariff/action matrix rules with tests for every ✓/✗ cell',
  'Implement forecast builder with p10/p50/p90 bands',
  'Implement planner feasibility, scoring, rejected-action explanations',
  '[AUDIT] Phase 1 close-out'
];
for (const phrase of requiredPrdPhase1Phrases) {
  if (!prd.includes(phrase)) errors.push(`PRD §13 Phase 1 deliverable missing from PRD: ${phrase}`);
}

const requiredProgressMappings = [
  'Create Nim project skeleton',
  'Implement `tenants` migration',
  'Implement `users` migration',
  'Implement API key auth, JWT auth, tenant context, `GET /tenants/me`, `POST /api/tenants/register`, and `POST /api/auth/login`',
  'Implement first-run `nimble setup`',
  'Implement shared utilities: `db_pool.nim`, `tenant_context.nim`, `time_series_loader.nim`, `tariff_evaluator.nim`, `planner_core.nim`, `events_outbox.nim`',
  'Implement import endpoints for readings, tariffs, assets, forecasts',
  'Implement asset telemetry validator matrix symbols and fixtures for every asset/input ✓/✗ cell',
  'Implement tariff/action matrix rules in `src/planner/action_matrix.nim` and tests for every tariff/action ✓/✗ cell',
  'Implement forecast builder with p10/p50/p90 bands',
  'Implement planner feasibility, scoring, rejected-action explanations, `POST /api/plans`, `GET /api/plans`, and `GET /api/plans/:id`',
  'Phase 1 close-out — verify tariff/action and asset/input matrices, tenant indexes, and core correctness paths'
];
for (const phrase of requiredProgressMappings) {
  if (!progress.includes(`- [x]`) || !progress.includes(phrase)) errors.push(`progress.md lacks completed mapping for PRD Phase 1 deliverable: ${phrase}`);
}

const schema = `${coreSchema}\n${opsSchema}`.replace(/\s+/g, ' ').toLowerCase();
const tenantScopedTables = ['users','sites','assets','interval_readings','tariffs','imports','forecasts','curtailment_plans','operator_feedback','replay_runs','job_runs','outbox_events','integration_settings'];
for (const table of tenantScopedTables) {
  regex(schema, new RegExp(`create table if not exists ${table} \\(`), `${table} table must exist for PRD §4 Phase 1 schema`);
  regex(schema, new RegExp(`${table}[\\s\\S]*tenant_id uuid not null references tenants\\(id\\)`), `${table} must be tenant-scoped with tenant_id FK`);
}
for (const table of ['users','sites','assets','interval_readings','tariffs','imports','forecasts','curtailment_plans','operator_feedback','replay_runs','job_runs','outbox_events','integration_settings']) {
  regex(schema, new RegExp(`create index if not exists idx_${table}[^;]* on ${table} \\(tenant_id`), `${table} must have at least one tenant-leading index`);
}
for (const token of ['input_snapshot jsonb not null', 'original_snapshot jsonb not null', 'payload jsonb not null', 'unique (tenant_id, destination, event_id)']) {
  includes(schema, token, `Phase 1 replay/deferred/idempotency schema token missing: ${token}`);
}

for (const route of ['GET /tenants/me','POST /api/tenants/register','POST /api/auth/login','POST /api/sites','GET /api/sites','POST /api/assets','GET /api/assets','POST /api/imports/readings','POST /api/imports/tariffs','POST /api/imports/assets','POST /api/imports/forecasts','POST /api/forecasts','GET /api/forecasts/:id','POST /api/plans','GET /api/plans','GET /api/plans/:id']) {
  includes(routes, `"${route}"`, `Phase 1 API route missing from production route inventory: ${route}`);
}

for (const tariff of ['flat_rate','time_of_use','demand_charge','critical_peak']) {
  for (const action of ['curtail','shift_load','charge_battery','discharge_battery','do_nothing']) {
    includes(actionMatrix, `tariff_${tariff}_allows_${action}`, `tariff/action matrix symbol missing: tariff_${tariff}_allows_${action}`);
    includes(actionMatrix + matrixTests + planTests, `test_${tariff}_${action}_matrix`, `tariff/action matrix test marker missing: test_${tariff}_${action}_matrix`);
  }
}
for (const asset of ['building_load','battery','solar','flexible_process']) {
  for (const input of ['meter_kw','battery_soc','forecast_kw','comfort_limit','max_cycles']) {
    includes(assetInputs, `asset_${asset}_requires_${input}`, `asset/input validator symbol missing: asset_${asset}_requires_${input}`);
    includes(matrixTests, `test_asset_${asset}_${input}_matrix`, `asset/input matrix test missing: test_asset_${asset}_${input}_matrix`);
  }
}

for (const token of [
  'loadQualifiedIntervalWindow(pool, ctx, siteId',
  'selectedBandPeak(forecastSnapshot, band)',
  'rejectMissingAssetTelemetry',
  'addShiftLoadAction',
  'addChargeBatteryAction',
  'staleForecastFailureReason',
  'planStatusForDecision',
  'if selected.len == 0 and not staleForecast',
  'requireRole(tenant',
  'persistImportReport',
  'detectMissingIntervals'
]) {
  includes(`${routes}\n${read('src/services/planning_service.nim')}\n${read('src/planner/planner_core.nim')}\n${read('src/imports/import_service.nim')}`, token, `Phase 1 PRD validation evidence token missing: ${token}`);
}

if (errors.length > 0) {
  console.error('Phase 1 PRD validation sweep failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Phase 1 PRD validation sweep passed: progress, schema, API, matrix, import, forecast, and planner criteria verified');
NODE
