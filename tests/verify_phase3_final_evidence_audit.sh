#!/usr/bin/env bash
set -euo pipefail
node <<'NODE'
const fs = require('fs');
function read(path) { if (!fs.existsSync(path)) throw new Error(`${path} is missing`); return fs.readFileSync(path, 'utf8'); }
function includes(path, token, code) { const text = read(path); if (!text.includes(token)) throw new Error(`${code}: missing ${token} in ${path}`); }
function json(path) { return JSON.parse(read(path)); }

includes('scripts/performance_final_audit.js', '35_000', 'PERFORMANCE_AUDIT_SCRIPT_MISSING_35K_TARGET');
includes('scripts/performance_final_audit.js', '24-hour plan', 'PERFORMANCE_AUDIT_SCRIPT_MISSING_PLAN_TARGET');
includes('scripts/performance_final_audit.js', '12-month replay', 'PERFORMANCE_AUDIT_SCRIPT_MISSING_REPLAY_TARGET');
includes('scripts/performance_final_audit.js', 'outbox dispatch', 'PERFORMANCE_AUDIT_SCRIPT_MISSING_OUTBOX_TARGET');
includes('scripts/performance_final_audit.js', 'GET /tenants/me', 'SETUP_AUDIT_MISSING_TENANTS_ME');
includes('scripts/performance_final_audit.js', 'line-level errors', 'IMPORT_AUDIT_MISSING_INVALID_ROW_EVIDENCE');
includes('scripts/performance_final_audit.js', 'tariff/action', 'MATRIX_AUDIT_MISSING_TARIFF_ACTION');
includes('scripts/performance_final_audit.js', 'asset/input', 'MATRIX_AUDIT_MISSING_ASSET_INPUT');

const manifest = json('tests/fixtures/performance/final_audit_manifest.json');
for (const key of ['import_35000_rows','plan_24_hour','replay_12_month','outbox_dispatch']) {
  if (!manifest.targets || !manifest.targets[key]) throw new Error(`PERFORMANCE_MANIFEST_TARGET_MISSING: ${key}`);
}
if (manifest.targets.import_35000_rows.row_count !== 35000) throw new Error('PERFORMANCE_MANIFEST_35K_ROW_COUNT_MISMATCH');
if (!manifest.audit_modes || !manifest.audit_modes.includes('deterministic-local')) throw new Error('PERFORMANCE_MANIFEST_MODE_MISSING');

includes('docs/final-success-criteria-evidence.md', 'Self-hosted setup audit', 'FINAL_REPORT_SETUP_SECTION_MISSING');
includes('docs/final-success-criteria-evidence.md', 'Unsupported / blocked claims', 'FINAL_REPORT_BLOCKED_SECTION_MISSING');
includes('docs/final-success-criteria-evidence.md', 'honest deterministic fixture', 'FINAL_REPORT_HONESTY_MARKER_MISSING');
includes('docs/progress.md', 'Phase 3 final evidence lane audit', 'PROGRESS_EVIDENCE_LEDGER_MISSING');
console.log('Phase 3 final evidence audit contract passed');
NODE
