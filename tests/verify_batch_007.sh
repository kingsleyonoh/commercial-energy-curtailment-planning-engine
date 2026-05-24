#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const migrationSql = read('migrations/002_phase1_core_schema.sql') + '\n' + read('migrations/003_phase1_operations_schema.sql');
const migration = migrationSql.replace(/\s+/g, ' ').toLowerCase();
const rawMigration = migrationSql.toLowerCase();
const requireIncludes = (haystack, needle, message) => { if (!haystack.toLowerCase().includes(needle.toLowerCase())) errors.push(message); };
const requireRegex = (haystack, regex, message) => { if (!regex.test(haystack)) errors.push(message); };

for (const table of ['replay_runs', 'job_runs', 'outbox_events', 'integration_settings']) {
  requireRegex(migration, new RegExp(`create table if not exists ${table} \\(`), `${table} table must be created idempotently`);
  requireRegex(migration, new RegExp(`${table}[\\s\\S]*tenant_id uuid not null references tenants\\(id\\)`), `${table} must be tenant-scoped`);
}
requireIncludes(migration, "status text not null check (status in ('queued', 'running', 'completed', 'failed'))", 'replay_runs status constraint missing');
requireIncludes(migration, "policy text not null check (policy in ('planner', 'no_action', 'threshold'))", 'replay_runs policy constraint missing');
requireIncludes(migration, 'constraint fk_replay_runs_tenant_site foreign key (tenant_id, site_id) references sites(tenant_id, id)', 'replay_runs tenant/site FK missing');
requireIncludes(migration, 'constraint fk_replay_runs_tenant_tariff foreign key (tenant_id, tariff_id) references tariffs(tenant_id, id)', 'replay_runs tenant/tariff FK missing');
requireIncludes(migration, 'create index if not exists idx_replay_runs_tenant_site_status on replay_runs (tenant_id, site_id, status)', 'replay_runs tenant/site/status index missing');
requireIncludes(migration, 'create index if not exists idx_replay_runs_tenant_created on replay_runs (tenant_id, created_at)', 'replay_runs tenant/created index missing');
requireIncludes(migration, "job_type text not null check (job_type in ('ingest_interval_batch', 'build_forecast', 'generate_plan', 'plan_expiry_checker', 'replay_backtest', 'peak_risk_scan', 'emit_outbox_event'))", 'job_runs job_type constraint missing');
requireIncludes(migration, "status text not null check (status in ('queued', 'running', 'completed', 'retrying', 'failed', 'cancelled'))", 'job_runs status constraint missing');
requireIncludes(migration, 'payload jsonb not null', 'job_runs payload missing');
requireIncludes(migration, 'create index if not exists idx_job_runs_tenant_status_run_after on job_runs (tenant_id, status, run_after)', 'job_runs dispatch index missing');
requireIncludes(migration, 'create index if not exists idx_job_runs_tenant_type_created on job_runs (tenant_id, job_type, created_at)', 'job_runs type index missing');
requireIncludes(migration, "destination text not null check (destination in ('notification_hub', 'workflow_engine', 'local'))", 'outbox_events destination constraint missing');
requireIncludes(migration, "status text not null check (status in ('queued', 'sent', 'retrying', 'dead_letter'))", 'outbox_events status constraint missing');
requireIncludes(migration, 'unique (tenant_id, destination, event_id)', 'outbox_events idempotency unique constraint missing');
requireIncludes(migration, 'create index if not exists idx_outbox_events_tenant_status_next_attempt on outbox_events (tenant_id, status, next_attempt_at)', 'outbox_events retry index missing');
requireIncludes(migration, "integration text not null check (integration in ('iot_sensor_data_aggregator', 'notification_hub', 'workflow_engine'))", 'integration_settings integration constraint missing');
requireIncludes(migration, "status text not null check (status in ('disabled', 'healthy', 'degraded', 'failed'))", 'integration_settings status constraint missing');
requireIncludes(migration, 'unique (tenant_id, integration)', 'integration_settings unique constraint missing');
requireIncludes(migration, 'create index if not exists idx_integration_settings_tenant_status on integration_settings (tenant_id, status)', 'integration_settings status index missing');

const auth = read('src/auth/api_keys.nim') + '\n' + read('src/auth/jwt.nim') + '\n' + read('src/auth/tenant_context.nim');
requireIncludes(auth, 'proc hashApiKey*', 'API key hashing helper missing');
requireIncludes(auth, 'proc generateApiKey*', 'API key generation helper missing');
requireIncludes(auth, 'proc issueJwt*', 'JWT issue helper missing');
requireIncludes(auth, 'proc verifyJwt*', 'JWT verification helper missing');
requireIncludes(auth, 'proc resolveTenantFromHeaders*', 'tenant resolver from headers missing');

const repo = read('src/db/repositories.nim');
for (const procName of ['createTenantRegistration*', 'authenticateUser*', 'tenantProfile*', 'createSite*', 'listSites*', 'createAsset*', 'listAssets*', 'runFirstSetupSeed*']) {
  requireIncludes(repo, `proc ${procName}`, `repository proc missing: ${procName}`);
}
requireIncludes(repo, 'requireStarted(pool)', 'repositories must require started DB pool');
requireIncludes(repo, 'ctx.tenantId', 'repositories must scope by tenant context');

const routes = read('src/api/routes.nim');
for (const routeName of ['handleTenantMe*', 'handleTenantRegister*', 'handleAuthLogin*', 'handleCreateSite*', 'handleListSites*', 'handleCreateAsset*', 'handleListAssets*']) {
  requireIncludes(routes, `proc ${routeName}`, `API route handler missing: ${routeName}`);
}
requireIncludes(routes, 'resolveTenantFromHeaders', 'API routes must resolve tenant from auth headers');
requireIncludes(routes, 'newApiError(ecUnauthorized', 'API routes must return canonical unauthorized errors');

const main = read('src/main.nim');
requireIncludes(main, 'api/routes', 'main must import API routes for wiring');
requireIncludes(main, 'registeredRouteInventory', 'main must expose wired route inventory');

const setup = read('src/setup.nim');
requireIncludes(setup, 'runFirstSetupSeed', 'nimble setup must call first-run seed repository');
requireIncludes(setup, 'Your API Key:', 'setup must print one-time API key');
requireIncludes(setup, 'Already initialized', 'setup must be idempotent and report existing initialization');

if (errors.length > 0) {
  console.error('Batch 007 verification failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Batch 007 verification passed');
NODE
