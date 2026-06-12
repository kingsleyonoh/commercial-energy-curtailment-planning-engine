#!/usr/bin/env bash
set -euo pipefail
node <<'NODE'
const fs = require('fs');
function read(path) { if (!fs.existsSync(path)) throw new Error(`${path} is missing`); return fs.readFileSync(path, 'utf8'); }
function fail(code, message) { throw new Error(`${code}: ${message}`); }
function includes(path, token, code, message) { const text = read(path); if (!text.includes(token)) fail(code, `${message} (missing ${token} in ${path})`); }
function regex(path, pattern, code, message) { const text = read(path); if (!pattern.test(text)) fail(code, `${message} (pattern ${pattern} missing in ${path})`); }

// PRD §5.1: imported DST/missing/tenant-scoped intervals must be the same replay inputs.
includes('tests/fixtures/imports/readings_dst_crossing.csv', 'observed_at', 'IMPORT_DST_FIXTURE_MISSING', 'DST import fixture must remain present');
includes('tests/fixtures/imports/readings_tenant_isolation.json', 'tenant', 'IMPORT_TENANT_FIXTURE_MISSING', 'two-tenant import fixture must remain present');
includes('src/services/replay_service.nim', 'source_import_ids', 'REPLAY_INPUT_IMPORT_LINK_MISSING', 'replay input snapshots must name import report ids that supplied historical intervals');
includes('src/services/replay_service.nim', 'quality_counts', 'REPLAY_INPUT_QUALITY_COUNTS_MISSING', 'replay input snapshots must disclose actual/estimated/missing interval counts');
includes('src/services/replay_service.nim', 'tenant_scope', 'REPLAY_TENANT_SCOPE_EVIDENCE_MISSING', 'replay input snapshot must disclose tenant/site scope used for historical inputs');
includes('src/replay/replay_engine.nim', 'REPLAY_MISSING_INTERVALS', 'REPLAY_MISSING_INTERVAL_REJECTION_MISSING', 'replay engine must fail or flag missing historical intervals instead of silently treating them as zero');

// PRD §5.2: replay output must preserve the forecast/confidence band label used by planner replay decisions.
includes('src/replay/replay_engine.nim', 'forecast_band', 'REPLAY_FORECAST_BAND_LABEL_MISSING', 'replay summary must include forecast_band label');
includes('src/replay/replay_engine.nim', 'confidence_band', 'REPLAY_CONFIDENCE_BAND_LABEL_MISSING', 'replay summary must include confidence_band label');
regex('src/replay/replay_engine.nim', /confidenceBand:\s*replayConfidenceBand\(/, 'REPLAY_CONFIDENCE_BAND_NOT_CONFIGURABLE', 'planner replay policy must derive confidence band from replay snapshot instead of hardcoded p50');

// PRD §5.5/§13: API, UI, CSV, JSON, and golden fixture totals must be comparable from one parity contract.
includes('src/services/replay_service.nim', 'replay_totals_parity', 'REPLAY_PARITY_CONTRACT_MISSING', 'replay API/export payloads must carry a replay_totals_parity object');
includes('src/services/ui_read_models.nim', 'replay_totals_parity', 'REPLAY_UI_PARITY_MISSING', 'replay UI read-model rows must expose the same replay_totals_parity object as API/export');
includes('src/services/replay_service.nim', 'golden_12_month_expected', 'REPLAY_GOLDEN_EXPECTED_LINK_MISSING', 'replay export/API code must reference the golden expected totals fixture for close-out parity evidence');
includes('src/services/replay_service.nim', 'exportReplayCsv', 'REPLAY_CSV_EXPORT_MISSING', 'CSV export must remain present');
includes('src/services/replay_service.nim', 'exportReplayJson', 'REPLAY_JSON_EXPORT_MISSING', 'JSON export must remain present');
includes('tests/e2e/batch017-journeys.spec.ts', 'replay_totals_parity', 'LIVE_REPLAY_E2E_PARITY_ASSERTION_MISSING', 'live replay E2E must assert API/export replay_totals_parity when fixtures are configured');

console.log('Batch 018 Phase 2 close-out recovery verification passed');
NODE
