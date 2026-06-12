#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const includes = (haystack, needle, message) => { if (!haystack.includes(needle)) errors.push(message); };
const regex = (haystack, re, message) => { if (!re.test(haystack)) errors.push(message); };

const routes = read('src/api/routes.nim');
includes(routes, 'malformed JSON request body', 'routeRequest must convert malformed JSON into canonical validation error');
regex(routes, /try:\s*case httpMethod\.toUpperAscii[\s\S]*except JsonParsingError/, 'routeRequest must catch JsonParsingError around JSON body parsing');
for (const handler of ['handleImportReadings*', 'handleImportTariffs*', 'handleImportAssets*', 'handleImportForecasts*']) {
  regex(routes, new RegExp(`proc ${handler.replace('*', '\\*')}\\(pool: DbPool;`), `${handler} must receive DbPool for DB-backed import persistence`);
}

const service = read('src/imports/import_service.nim');
includes(service, '../db/[db_pool, import_repositories]', 'import service must use DB pool/import repository seam');
for (const symbol of ['resolveImportSite', 'persistImportReport', 'persistImportedIntervalReading', 'persistImportedTariff', 'persistImportedAsset', 'persistImportedForecast']) {
  includes(service, symbol, `import service missing DB persistence/site seam symbol: ${symbol}`);
}
for (const required of ['site_id is required', 'SITE_NOT_FOUND']) {
  includes(service, required, `import service must enforce tenant-scoped site context: ${required}`);
}
for (const importer of ['importReadings*', 'importTariffs*', 'importAssets*', 'importForecasts*']) {
  regex(service, new RegExp(`proc ${importer.replace('*', '\\*')}\\(pool: DbPool; ctx: TenantContext`), `${importer} must take DbPool and tenant context`);
}
const importerBodies = {
  importReadings: /proc importReadings\*[\s\S]*?proc importTariffs\*/,
  importTariffs: /proc importTariffs\*[\s\S]*?proc importAssets\*/,
  importAssets: /proc importAssets\*[\s\S]*?proc importForecasts\*/,
  importForecasts: /proc importForecasts\*[\s\S]*?$/,
};
for (const [name, re] of Object.entries(importerBodies)) {
  const body = (service.match(re) || [''])[0];
  includes(body, 'rowMatchesTenant(row, ctx)', `${name} must inspect row tenant_id through the shared tenant isolation guard`);
  includes(body, 'rejectTenantMismatch', `${name} must reject cross-tenant rows`);
  includes(body, 'persistImportReport', `${name} must persist the import report`);
}
includes(service, 'detectMissingIntervals', 'readings import must detect implicit missing interval gaps');
includes(service, 'missing interval synthesized from timestamp gap', 'gap detection must synthesize/report missing readings, not only honor pre-marked rows');
includes(service, 'persistImportedIntervalReading(pool', 'readings import must persist interval readings');

const repos = read('src/db/import_repositories.nim');
for (const symbol of ['findSiteForImport*', 'persistImportReport*', 'persistImportedIntervalReading*', 'persistImportedTariff*', 'persistImportedAsset*', 'persistImportedForecast*']) {
  includes(repos, symbol, `repositories missing ${symbol}`);
}
for (const table of ['INSERT INTO imports', 'INSERT INTO interval_readings', 'INSERT INTO tariffs', 'INSERT INTO assets', 'INSERT INTO forecasts']) {
  includes(repos, table, `repository must persist to ${table}`);
}
regex(repos, /WHERE tenant_id = \?::uuid[\s\S]*AND id = \?::uuid/, 'site lookup must be tenant-scoped by site_id');
regex(repos, /WHERE tenant_id = \?::uuid[\s\S]*AND name = \?/, 'site lookup must be tenant-scoped by site_name');

const unit = read('tests/unit/test_batch_008_matrix_and_forecast.nim');
for (const asset of ['building_load', 'battery', 'solar', 'flexible_process']) {
  for (const input of ['meter_kw', 'battery_soc', 'forecast_kw', 'comfort_limit', 'max_cycles']) {
    includes(unit, `test_asset_${asset}_${input}_matrix`, `missing executable asset/input matrix test test_asset_${asset}_${input}_matrix`);
  }
}

if (errors.length > 0) {
  console.error('Batch 008 validation recovery failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Batch 008 validation recovery passed');
NODE
