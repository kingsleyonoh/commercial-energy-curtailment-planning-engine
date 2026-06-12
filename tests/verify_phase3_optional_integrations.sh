#!/usr/bin/env bash
set -euo pipefail
node <<'NODE'
const fs = require('fs');
function read(path) { return fs.existsSync(path) ? fs.readFileSync(path, 'utf8') : ''; }
function requireIncludes(text, needle, message) {
  if (!text.toLowerCase().includes(needle.toLowerCase())) throw new Error(message + ` (missing: ${needle})`);
}
function requireFile(path) {
  if (!fs.existsSync(path)) throw new Error(`Missing required file: ${path}`);
  return read(path);
}
const config = requireFile('src/config.nim');
requireIncludes(config, 'IOT_ENABLED", false', 'IOT_ENABLED must default to disabled');
requireIncludes(config, 'NOTIFICATION_HUB_ENABLED", false', 'Notification Hub must default to disabled');
requireIncludes(config, 'WORKFLOW_ENGINE_ENABLED", false', 'Workflow Engine must default to disabled');
requireIncludes(config, 'WORKFLOW_ENGINE_URL", "http://localhost', 'Workflow default URL must be local-only');

const iot = requireFile('src/integrations/iot_nats_adapter.nim');
requireIncludes(iot, 'iot_sensor_data_aggregator', 'IoT adapter must use canonical integration key');
requireIncludes(iot, 'IOT_ENABLED=false', 'IoT disabled health must explain feature flag behavior');
requireIncludes(iot, 'degraded', 'IoT adapter must expose degraded health');
requireIncludes(iot, 'fixtureCount', 'IoT adapter must disclose recorded fixture count');

const hub = requireFile('src/integrations/notification_hub_adapter.nim');
requireIncludes(hub, 'POST', 'Notification Hub adapter must build POST request');
requireIncludes(hub, '/api/events', 'Notification Hub adapter must target /api/events');
requireIncludes(hub, 'X-API-Key', 'Notification Hub adapter must use X-API-Key header');
requireIncludes(hub, 'tenant_id', 'Notification Hub envelope must include tenant_id');
requireIncludes(hub, 'event_type', 'Notification Hub envelope must include event_type');
requireIncludes(hub, 'event_id', 'Notification Hub envelope must include event_id');
requireIncludes(hub, 'classifyOutboxDelivery', 'Outbox dispatch classifications must be pure/testable');
requireIncludes(hub, 'dead_letter', 'Outbox dispatch must include dead-letter behavior');

const workflow = requireFile('src/integrations/workflow_engine_adapter.nim');
requireIncludes(workflow, '/triggers/manual', 'Workflow adapter must target manual trigger endpoint');
requireIncludes(workflow, '/api/workflow-runs/', 'Workflow adapter must build status polling request');
requireIncludes(workflow, 'idempotency_key', 'Workflow trigger must include retry-safe idempotency metadata');
requireIncludes(workflow, 'X-API-Key', 'Workflow adapter must use X-API-Key header');

const jobs = requireFile('src/jobs/job_runner.nim');
requireIncludes(jobs, 'emit_outbox_event', 'Worker must route outbox dispatch jobs');
requireIncludes(jobs, 'dispatchOutboxEventJob', 'Worker must wire outbox dispatch implementation');

const ui = requireFile('src/ui/routes.nim');
requireIncludes(ui, 'Disabled integrations never block core planning', 'Integration UI must explain disabled behavior');
requireIncludes(ui, 'degradation', 'Integration UI must show degradation banner/copy');
requireIncludes(ui, 'aria-disabled="true"', 'Integration UI must expose disabled controls accessibly');

const fixtures = ['tests/fixtures/iot_sensor_data_aggregator/recorded_meter_reading.json','tests/fixtures/notification_hub/plan_expired_event.json','tests/fixtures/workflow_engine/manual_trigger_response.json'];
for (const fixture of fixtures) requireFile(fixture);
console.log('PHASE3_OPTIONAL_INTEGRATIONS_STATIC_PASS');
NODE
