CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS timescaledb;

CREATE TABLE IF NOT EXISTS tenants (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  api_key_hash TEXT NOT NULL,
  legal_name TEXT NOT NULL,
  full_legal_name TEXT NOT NULL,
  display_name TEXT NOT NULL,
  address JSONB NOT NULL DEFAULT '{}',
  registration JSONB NOT NULL DEFAULT '{}',
  contact JSONB NOT NULL DEFAULT '{}',
  wordmark TEXT NULL,
  timezone TEXT NOT NULL DEFAULT 'UTC',
  currency TEXT NOT NULL DEFAULT 'GBP',
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (api_key_hash)
);

CREATE TABLE IF NOT EXISTS users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  email TEXT NOT NULL,
  name TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('admin', 'operator', 'analyst', 'auditor')),
  password_hash TEXT NULL,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, email)
);

CREATE INDEX IF NOT EXISTS idx_users_tenant_role ON users (tenant_id, role);

CREATE TABLE IF NOT EXISTS sites (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  name TEXT NOT NULL,
  timezone TEXT NOT NULL,
  location JSONB NOT NULL DEFAULT '{}',
  status TEXT NOT NULL CHECK (status IN ('active', 'inactive')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, name),
  UNIQUE (tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_sites_tenant_status ON sites (tenant_id, status);

CREATE TABLE IF NOT EXISTS assets (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  site_id UUID NOT NULL REFERENCES sites(id),
  asset_type TEXT NOT NULL CHECK (asset_type IN ('building_load', 'battery', 'solar', 'flexible_process')),
  name TEXT NOT NULL,
  capacity_kw NUMERIC NULL,
  capacity_kwh NUMERIC NULL,
  constraints JSONB NOT NULL DEFAULT '{}',
  status TEXT NOT NULL CHECK (status IN ('active', 'inactive', 'maintenance')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT fk_assets_tenant_site FOREIGN KEY (tenant_id, site_id) REFERENCES sites(tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_assets_tenant_site ON assets (tenant_id, site_id);
CREATE INDEX IF NOT EXISTS idx_assets_tenant_type_status ON assets (tenant_id, asset_type, status);

CREATE TABLE IF NOT EXISTS interval_readings (
  id UUID NOT NULL DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  site_id UUID NOT NULL REFERENCES sites(id),
  source TEXT NOT NULL CHECK (source IN ('csv', 'api', 'iot', 'manual', 'fixture')),
  observed_at TIMESTAMPTZ NOT NULL,
  interval_mins INT NOT NULL DEFAULT 15,
  kw NUMERIC NOT NULL,
  kwh NUMERIC NOT NULL,
  quality TEXT NOT NULL CHECK (quality IN ('actual', 'estimated', 'missing')),
  payload JSONB NOT NULL DEFAULT '{}',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (id, observed_at),
  UNIQUE (tenant_id, site_id, source, observed_at),
  CHECK (interval_mins > 0),
  CONSTRAINT fk_interval_readings_tenant_site FOREIGN KEY (tenant_id, site_id) REFERENCES sites(tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_interval_readings_tenant_site_observed ON interval_readings (tenant_id, site_id, observed_at);

SELECT create_hypertable('interval_readings', 'observed_at', if_not_exists => TRUE);
