#!/usr/bin/env bash
set -euo pipefail

fail() { echo "$1" >&2; exit 1; }

node <<'NODE'
const fs = require('fs');
function read(path) { return fs.readFileSync(path, 'utf8'); }
function fail(code, msg) { console.error(`${code}: ${msg}`); process.exit(1); }
function includes(path, needle, code, msg) {
  if (!read(path).includes(needle)) fail(code, msg);
}
function regex(path, re, code, msg) {
  if (!re.test(read(path))) fail(code, msg);
}

const replayService = read('src/services/replay_service.nim');
const apiRoutes = read('src/api/routes.nim');
const uiRoutes = read('src/ui/routes.nim');
const uiModels = read('src/services/ui_read_models.nim');
const importsRepo = read('src/db/import_repositories.nim');
const importService = read('src/imports/import_service.nim');
const replayEngine = read('src/replay/replay_engine.nim');

includes('src/services/replay_service.nim', 'completeQueuedReplayBacktests*', 'REPLAY_SYNC_HELPER_MISSING', 'replay service must expose a local synchronous job helper for verifiable completion');
includes('src/api/routes.nim', 'completeQueuedReplayBacktests', 'REPLAY_API_COMPLETION_MISSING', 'API replay creation must complete queued backtests through real replay worker path for local evidence');
includes('src/services/replay_service.nim', 'status == "queued"', 'REPLAY_COMPLETION_GUARD_MISSING', 'helper must only run queued replay jobs');
includes('src/services/replay_service.nim', 'runReplayBacktest', 'REPLAY_ENGINE_PATH_MISSING', 'completion helper must call real replay engine, not mock summaries');
if (!replayEngine.includes('replayFallbackForecastBandKw') || !replayEngine.includes('forecast_kw') || !replayEngine.includes('meter_kw')) fail('REPLAY_FORECAST_DRIVER_FALLBACK_MISSING', 'replay planner must not display zero forecast driver when asset telemetry is available');

includes('src/services/ui_read_models.nim', 'summaryText', 'REPLAY_UI_SUMMARY_FIELD_MISSING', 'replay UI read model must expose completed summary text');
includes('src/services/ui_read_models.nim', 'replay_totals_parity', 'REPLAY_UI_PARITY_FIELD_MISSING', 'replay UI read model must expose parity evidence');
includes('src/ui/routes.nim', 'Backtest summary', 'REPLAY_UI_SUMMARY_COPY_MISSING', 'replay UI must label completed backtest summaries');
includes('src/ui/routes.nim', 'Shared historical snapshot', 'REPLAY_UI_SHARED_SNAPSHOT_COPY_MISSING', 'replay UI must show shared historical snapshot evidence');
includes('src/ui/routes.nim', 'Totals parity', 'REPLAY_UI_PARITY_COPY_MISSING', 'replay UI must show replay totals parity evidence');

regex('src/db/import_repositories.nim', /proc\s+persistImportedTariff\*[^=]*:\s*string\s*=/, 'TARIFF_IMPORT_ID_RETURN_MISSING', 'persistImportedTariff must return persisted tariff id');
includes('src/imports/import_service.nim', 'row["id"]', 'TARIFF_IMPORT_RECORD_ID_MISSING', 'tariff import records must include persisted tariff id');

includes('src/api/routes.nim', 'Content-Disposition', 'PLAN_EXPORT_FILENAME_HEADER_MISSING', 'plan JSON export must set a JSON filename download header');
includes('src/api/routes.nim', 'application/json; charset=utf-8', 'PLAN_EXPORT_JSON_CONTENT_TYPE_MISSING', 'plan JSON export must have JSON content-type');
includes('src/api/routes.nim', '.json', 'PLAN_EXPORT_JSON_EXTENSION_MISSING', 'plan JSON export filename must use .json extension');
console.log('Replay/export/API QA static contract passed');
NODE
