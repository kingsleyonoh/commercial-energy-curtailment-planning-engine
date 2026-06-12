#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const includes = (haystack, needle, message) => { if (!haystack.includes(needle)) errors.push(message); };
const excludes = (haystack, needle, message) => { if (haystack.includes(needle)) errors.push(message); };
const regex = (haystack, re, message) => { if (!re.test(haystack)) errors.push(message); };

const service = read('src/services/planning_service.nim');
excludes(service, 'proc syntheticWindow', 'forecast API must not fabricate synthetic interval history');
excludes(service, 'kw: 100', 'forecast API must not hardcode synthetic 100kW readings');
includes(service, 'loadQualifiedIntervalWindow(pool, ctx, siteId', 'forecast API must load tenant/site qualified interval readings from PostgreSQL');
includes(service, 'cfg.planner.forecastPreferredHistoryDays', 'forecast API must derive the historical window from planner config');
includes(service, 'forecast.get.siteId != siteId', 'plan creation must reject forecast/site mismatches before scoring');
includes(service, 'tariff.get.siteId != siteId', 'plan creation must reject tariff/site mismatches before scoring');
includes(service, 'selectedBandPeak(forecastSnapshot, band)', 'plan creation must derive planner demand from the selected forecast band');
excludes(service, '[0..18] & "Z"', 'plan stale checks must not slice PostgreSQL timestamptz text');
includes(service, 'parseDbUtc', 'plan stale checks must use a robust DB timestamp parser');

const repos = read('src/db/planning_repositories.nim');
includes(repos, 'loadQualifiedIntervalWindow*', 'planning repository must expose DB-backed qualified interval loading');
includes(repos, 'FROM interval_readings', 'qualified interval loading must query interval_readings');
includes(repos, 'tenant_id = ?::uuid AND site_id = ?::uuid', 'qualified interval loading must be tenant/site scoped');
includes(repos, 'ORDER BY observed_at', 'qualified interval loading must preserve interval order');
includes(repos, 'to_char(forecast_at AT TIME ZONE', 'forecast timestamps must be returned in parseable UTC form');
includes(repos, 'to_char(updated_at AT TIME ZONE', 'tariff timestamps must be returned in parseable UTC form');

const planner = read('src/planner/planner_core.nim');
includes(planner, 'forecastBandKw*', 'planner input must carry selected forecast-band demand');
regex(planner, /forecastBandKw[\s\S]*(min|max|\*)/, 'planner actions/savings must use selected forecast-band demand, not only echo the label');
includes(planner, 'forecast_band_kw', 'risk/savings output must disclose the band demand used for scoring');

const unit = read('tests/unit/test_batch_009_forecasts_and_plans.nim');
includes(unit, '../../src/services/planning_service', 'Batch 009 unit test must import planning_service symbols it calls');
includes(unit, 'test_plan_uses_selected_forecast_band_for_savings', 'unit coverage must prove p50/p90 band selection changes scoring');
includes(unit, 'test_plan_rejects_forecast_site_mismatch', 'unit coverage must prove forecast/site mismatch is rejected');

if (errors.length > 0) {
  console.error('Batch 009 validation recovery failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Batch 009 validation recovery passed');
NODE
