#!/usr/bin/env bash
set -euo pipefail
node <<'NODE'
const fs = require('fs');
function read(path) { if (!fs.existsSync(path)) throw new Error(`${path} is missing`); return fs.readFileSync(path, 'utf8'); }
function fail(code, message) { throw new Error(`${code}: ${message}`); }
function includes(path, token, code, message) { const text = read(path); if (!text.includes(token)) fail(code, `${message} (missing ${token} in ${path})`); }
function notIncludes(path, token, code, message) { const text = read(path); if (text.includes(token)) fail(code, `${message} (unexpected ${token} in ${path})`); }
function regex(path, pattern, code, message) { const text = read(path); if (!pattern.test(text)) fail(code, `${message} (pattern ${pattern} missing in ${path})`); }

includes('playwright.config.ts', 'webServer', 'LIVE_E2E_WEBSERVER_MISSING', 'Playwright must start the local Docker-backed app instead of skipping live routes when E2E_BASE_URL is absent');
includes('tests/start_batch018_e2e_stack.sh', 'migrations/*.sql', 'LIVE_E2E_MIGRATION_MISSING', 'E2E stack startup must apply the production migrations before route tests run');
includes('tests/start_batch018_e2e_stack.sh', 'docker compose --profile app up -d --build app', 'LIVE_E2E_APP_START_MISSING', 'E2E stack startup must run the real app service');
includes('tests/start_batch018_e2e_stack.sh', '/health', 'LIVE_E2E_HEALTH_WAIT_MISSING', 'E2E stack startup must wait for the real HTTP health endpoint');

includes('tests/e2e/live_helpers.ts', "'http://127.0.0.1:8080'", 'LIVE_E2E_BASE_URL_DEFAULT_MISSING', 'live journeys need a local default base URL');
notIncludes('tests/e2e/batch017-journeys.spec.ts', "test.skip(apiBaseUrl.length === 0", 'LIVE_E2E_BASE_URL_SKIP_STILL_PRESENT', 'base URL absence must not skip the whole live suite');
notIncludes('tests/e2e/batch017-journeys.spec.ts', 'Set E2E_OPERATOR_JWT', 'LIVE_DECISION_FIXTURE_SKIP_STILL_PRESENT', 'decision flows must self-seed JWT/plan fixtures');
notIncludes('tests/e2e/batch017-journeys.spec.ts', 'Set E2E_REPLAY_API_KEY', 'LIVE_REPLAY_FIXTURE_SKIP_STILL_PRESENT', 'replay flows must self-seed API key/site/tariff fixtures');
includes('tests/e2e/live_helpers.ts', 'issueE2eJwt', 'LIVE_JWT_SELF_SEED_MISSING', 'decision/UI tests must create a signed JWT from the seeded tenant instead of external env');
includes('tests/e2e/batch017-journeys.spec.ts', 'prepareDecisionPlan', 'LIVE_DECISION_PLAN_SELF_SEED_MISSING', 'decision tests must create their own ready plans');
includes('tests/e2e/batch017-journeys.spec.ts', 'prepareReplayScenario', 'LIVE_REPLAY_SELF_SEED_MISSING', 'replay tests must create their own replay site/tariff/readings');
includes('tests/e2e/batch017-journeys.spec.ts', 'runQueuedReplayJobs', 'LIVE_REPLAY_JOB_EXECUTION_MISSING', 'replay export tests must complete queued replay jobs through the real worker path');
includes('tests/e2e/batch017-journeys.spec.ts', 'LIVE_E2E_NO_SKIPS', 'LIVE_SKIP_ASSERTION_MISSING', 'live suite should make skipped-test regressions detectable in source review');

console.log('Batch 018 live E2E stack verification passed');
NODE
