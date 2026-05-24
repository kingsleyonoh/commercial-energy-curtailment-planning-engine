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

  for (const table of ['tenants', 'users', 'sites', 'assets', 'interval_readings']) {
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

  for (const table of ['users', 'sites', 'assets', 'interval_readings']) {
    requireRegex(new RegExp(`${table}[\\s\\S]*tenant_id uuid not null references tenants\\(id\\)`), `${table} must have tenant_id FK to tenants(id)`);
  }

  requireIncludes("role text not null check (role in ('admin', 'operator', 'analyst', 'auditor'))", 'users.role check constraint missing');
  requireIncludes('unique (tenant_id, email)', 'users must enforce UNIQUE(tenant_id, email)');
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
}

if (errors.length > 0) {
  console.error('Phase 1 core schema verification failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}

console.log('Phase 1 core schema verification passed');
NODE
