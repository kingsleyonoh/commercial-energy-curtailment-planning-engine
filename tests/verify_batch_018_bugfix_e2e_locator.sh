#!/usr/bin/env bash
set -euo pipefail
node <<'NODE'
const fs = require('fs');
function fail(code, message) { throw new Error(`${code}: ${message}`); }
const specPath = 'tests/e2e/batch014-ui.spec.ts';
if (!fs.existsSync(specPath)) fail('BATCH014_SPEC_MISSING', `${specPath} is missing`);
const spec = fs.readFileSync(specPath, 'utf8');
if (spec.includes("getByRole('heading', { name: /Assets|Permission denied/ })") || spec.includes('getByRole("heading", { name: /Assets|Permission denied/ })')) {
  fail('PLAYWRIGHT_STRICT_AMBIGUOUS_ASSET_HEADING', 'Batch 014 live UI spec must not use a broad Assets|Permission denied heading regex because the live read-only admin page renders both headings and Playwright strict mode resolves two locators.');
}
if (!spec.includes("getByRole('heading', { name: 'Assets' })") && !spec.includes('getByRole("heading", { name: "Assets" })')) {
  fail('PLAYWRIGHT_ASSETS_HEADING_ASSERTION_MISSING', 'Batch 014 live UI spec must assert the Assets page heading with an exact strict locator.');
}
console.log('Batch 018 bugfix E2E locator verification passed');
NODE
