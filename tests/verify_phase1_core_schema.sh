#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const path = 'migrations/002_phase1_core_schema.sql';
const errors = [];

if (!fs.existsSync(path)) {
  errors.push('missing migration: migrations/002_phase1_core_schema.sql');
} else {
  const sql = fs.readFileSync(path, 'utf8').replace(/\s+/g, ' ').toLowerCase();
  const raw = fs.readFileSync(path, 'utf8').toLowerCase();
  const requireIncludes = (needle, message) => {
    if (!sql.includes(needle.toLowerCase())) errors.push(message);
  };
  const requireRegex = (regex, message) => {
    if (!regex.test(sql)) errors.push(message);
  };

  for (const table of ['tenants', 'users', 'sites', 'assets', 'interval_readings', 'tariffs', 'imports', 'forecasts', 'curtailment_plans', 'operator_feedback']) {
    requireRegex(new RegExp(`create table if not exists ${table} \\(`), `${table} table must be created idempotently`);
  }

  requireIncludes('create extension if not exists pgcrypto', 'migration must enable pgcrypto for UUID generation');
  requireIncludes('create extension if not exists timescaledb', 'migration must enable TimescaleDB');

  const tenantsStart = raw.indexOf('create table if not exists tenants');
  const tenantsEnd = raw.indexOf(');', tenantsStart);
  const tenantsBlock = tenantsStart >= 0 && tenantsEnd >= 0 ? raw.slice(tenantsStart, tenantsEnd) : '';
  if (/tenant_id/.test(tenantsBlock)) errors.push('tenants table must define tenancy and not contain tenant_id');
  for (const column of ['id uuid primary key', 'name text not null', 'api_key_hash text not null', 'legal_name text not null', 'full_legal_name text not null', 'display_name text not null', 'address jsonb not null default', 'registration jsonb not null default', 'contact jsonb not null default', 'wordmark text', 'timezone text not null default', 'currency text not null default', 'is_active boolean not null default true', 'created_at timestamptz not null default now()', 'updated_at timestamptz not null default now()']) {
    if (!tenantsBlock.replace(/\s+/g, ' ').includes(column)) errors.push(`tenants missing column/constraint: ${column}`);
  }
  requireIncludes('unique (api_key_hash)', 'tenants.api_key_hash must be unique');

  for (const table of ['users', 'sites', 'assets', 'interval_readings', 'tariffs', 'imports', 'forecasts', 'curtailment_plans', 'operator_feedback']) {
    requireRegex(new RegExp(`${table}[\\s\\S]*tenant_id uuid not null references tenants\\(id\\)`), `${table} must have tenant_id FK to tenants(id)`);
  }

  requireIncludes("role text not null check (role in ('admin', 'operator', 'analyst', 'auditor'))", 'users.role check constraint missing');
  requireIncludes('unique (tenant_id, email)', 'users must enforce UNIQUE(tenant_id, email)');
  requireIncludes('unique (tenant_id, id)', 'users must expose UNIQUE(tenant_id, id) for tenant-scoped feedback FKs');
  requireIncludes('create index if not exists idx_users_tenant_role on users (tenant_id, role)', 'users tenant-role index missing');

  requireIncludes("status text not null check (status in ('active', 'inactive'))", 'sites.status check constraint missing');
  requireIncludes('unique (tenant_id, name)', 'sites must enforce UNIQUE(tenant_id, name)');
  requireIncludes('unique (tenant_id, id)', 'sites must expose UNIQUE(tenant_id, id) for tenant-scoped child FKs');
  requireIncludes('create index if not exists idx_sites_tenant_status on sites (tenant_id, status)', 'sites tenant-status index missing');

  requireIncludes("asset_type text not null check (asset_type in ('building_load', 'battery', 'solar', 'flexible_process'))", 'assets.asset_type check constraint missing');
  requireIncludes("status text not null check (status in ('active', 'inactive', 'maintenance'))", 'assets.status check constraint missing');
  requireRegex(/site_id uuid not null references sites\(id\)/, 'assets.site_id FK to sites(id) missing');
  requireIncludes('constraint fk_assets_tenant_site foreign key (tenant_id, site_id) references sites(tenant_id, id)', 'assets must enforce tenant/site composite FK');
  requireIncludes('create index if not exists idx_assets_tenant_site on assets (tenant_id, site_id)', 'assets tenant-site index missing');
  requireIncludes('create index if not exists idx_assets_tenant_type_status on assets (tenant_id, asset_type, status)', 'assets tenant-type-status index missing');

  requireRegex(/site_id uuid not null references sites\(id\)/, 'interval_readings.site_id FK to sites(id) missing');
  requireIncludes('constraint fk_interval_readings_tenant_site foreign key (tenant_id, site_id) references sites(tenant_id, id)', 'interval_readings must enforce tenant/site composite FK');
  requireIncludes("source text not null check (source in ('csv', 'api', 'iot', 'manual', 'fixture'))", 'interval_readings.source check constraint missing');
  requireIncludes("quality text not null check (quality in ('actual', 'estimated', 'missing'))", 'interval_readings.quality check constraint missing');
  requireIncludes('unique (tenant_id, site_id, source, observed_at)', 'interval_readings duplicate interval uniqueness missing');
  requireIncludes('create index if not exists idx_interval_readings_tenant_site_observed on interval_readings (tenant_id, site_id, observed_at)', 'interval_readings tenant/site/observed index missing');
  requireRegex(/create_hypertable\(\s*'interval_readings'\s*,\s*'observed_at'/, 'interval_readings must be converted to Timescale hypertable on observed_at');

  requireIncludes("tariff_type text not null check (tariff_type in ('flat_rate', 'time_of_use', 'demand_charge', 'critical_peak'))", 'tariffs.tariff_type check constraint missing');
  requireIncludes("status text not null check (status in ('draft', 'active', 'retired'))", 'tariffs.status check constraint missing');
  requireIncludes('rules jsonb not null', 'tariffs.rules JSONB column missing');
  requireIncludes('unique (tenant_id, site_id, name)', 'tariffs must enforce UNIQUE(tenant_id, site_id, name)');
  requireIncludes('unique (tenant_id, id)', 'tariffs must expose UNIQUE(tenant_id, id) for tenant-scoped plan FKs');
  requireIncludes('constraint fk_tariffs_tenant_site foreign key (tenant_id, site_id) references sites(tenant_id, id)', 'tariffs must enforce tenant/site composite FK');
  requireIncludes('create index if not exists idx_tariffs_tenant_site_status on tariffs (tenant_id, site_id, status)', 'tariffs tenant/site/status index missing');

  requireIncludes("import_type text not null check (import_type in ('readings', 'tariff', 'assets', 'forecast'))", 'imports.import_type check constraint missing');
  requireIncludes("status text not null check (status in ('queued', 'processing', 'completed', 'completed_with_errors', 'failed'))", 'imports.status check constraint missing');
  requireIncludes("error_report jsonb not null default '[]'", 'imports.error_report JSONB line-error report field missing');
  requireIncludes('constraint fk_imports_tenant_site foreign key (tenant_id, site_id) references sites(tenant_id, id)', 'imports must enforce tenant/site composite FK when site_id is present');
  requireIncludes('create index if not exists idx_imports_tenant_type_status on imports (tenant_id, import_type, status)', 'imports tenant/import_type/status index missing');
  requireIncludes('create index if not exists idx_imports_tenant_site_created on imports (tenant_id, site_id, created_at)', 'imports tenant/site/created index missing');

  for (const band of ['p10', 'p50', 'p90']) {
    requireIncludes(`${band} jsonb not null`, `forecasts.${band} JSONB band missing`);
  }
  requireIncludes("status text not null check (status in ('queued', 'running', 'ready', 'failed'))", 'forecasts.status check constraint missing');
  requireIncludes('input_snapshot jsonb not null', 'forecasts.input_snapshot missing');
  requireIncludes('unique (tenant_id, id)', 'forecasts must expose UNIQUE(tenant_id, id) for tenant-scoped plan FKs');
  requireIncludes('constraint fk_forecasts_tenant_site foreign key (tenant_id, site_id) references sites(tenant_id, id)', 'forecasts must enforce tenant/site composite FK');
  requireIncludes('create index if not exists idx_forecasts_tenant_site_forecast_at on forecasts (tenant_id, site_id, forecast_at)', 'forecasts tenant/site/forecast_at index missing');
  requireIncludes('create index if not exists idx_forecasts_tenant_status on forecasts (tenant_id, status)', 'forecasts tenant/status index missing');

  requireIncludes("status text not null check (status in ('queued', 'planning', 'ready', 'accepted', 'rejected', 'modified', 'expired', 'failed'))", 'curtailment_plans.status check constraint missing');
  requireIncludes("confidence_band text not null check (confidence_band in ('p10', 'p50', 'p90'))", 'curtailment_plans.confidence_band check constraint missing');
  for (const column of ['input_snapshot jsonb not null', "plan_actions jsonb not null default '[]'", "rejected_actions jsonb not null default '[]'", "savings_estimate jsonb not null default '{}'", "risk_summary jsonb not null default '{}'"]) {
    requireIncludes(column, `curtailment_plans missing replayable column/default: ${column}`);
  }
  requireIncludes('unique (tenant_id, id)', 'curtailment_plans must expose UNIQUE(tenant_id, id) for tenant-scoped feedback FKs');
  requireIncludes('constraint fk_curtailment_plans_tenant_site foreign key (tenant_id, site_id) references sites(tenant_id, id)', 'curtailment_plans must enforce tenant/site composite FK');
  requireIncludes('constraint fk_curtailment_plans_tenant_tariff foreign key (tenant_id, tariff_id) references tariffs(tenant_id, id)', 'curtailment_plans must enforce tenant/tariff composite FK');
  requireIncludes('constraint fk_curtailment_plans_tenant_forecast foreign key (tenant_id, forecast_id) references forecasts(tenant_id, id)', 'curtailment_plans must enforce tenant/forecast composite FK');
  requireIncludes('create index if not exists idx_curtailment_plans_tenant_site_status on curtailment_plans (tenant_id, site_id, status)', 'curtailment_plans tenant/site/status index missing');
  requireIncludes('create index if not exists idx_curtailment_plans_tenant_expires_at on curtailment_plans (tenant_id, expires_at)', 'curtailment_plans tenant/expires_at index missing');

  requireIncludes("decision text not null check (decision in ('accepted', 'rejected', 'modified'))", 'operator_feedback.decision check constraint missing');
  requireIncludes("reason_code text not null check (reason_code in ('comfort_risk', 'production_risk', 'forecast_doubt', 'manual_override', 'other'))", 'operator_feedback.reason_code check constraint missing');
  requireIncludes("modified_actions jsonb not null default '[]'", 'operator_feedback.modified_actions default missing');
  requireIncludes('original_snapshot jsonb not null', 'operator_feedback.original_snapshot must preserve original planner snapshot');
  requireIncludes('constraint fk_operator_feedback_tenant_plan foreign key (tenant_id, plan_id) references curtailment_plans(tenant_id, id)', 'operator_feedback must enforce tenant/plan composite FK');
  requireIncludes('constraint fk_operator_feedback_tenant_user foreign key (tenant_id, user_id) references users(tenant_id, id)', 'operator_feedback must enforce tenant/user composite FK');
  requireIncludes('create index if not exists idx_operator_feedback_tenant_plan on operator_feedback (tenant_id, plan_id)', 'operator_feedback tenant/plan index missing');
  requireIncludes('create index if not exists idx_operator_feedback_tenant_user_created on operator_feedback (tenant_id, user_id, created_at)', 'operator_feedback tenant/user/created index missing');
}

if (errors.length > 0) {
  console.error('Phase 1 core schema verification failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}

console.log('Phase 1 core schema verification passed');
NODE
