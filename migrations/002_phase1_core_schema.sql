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
  UNIQUE (tenant_id, email),
  UNIQUE (tenant_id, id)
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

CREATE TABLE IF NOT EXISTS tariffs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  site_id UUID NOT NULL REFERENCES sites(id),
  name TEXT NOT NULL,
  tariff_type TEXT NOT NULL CHECK (tariff_type IN ('flat_rate', 'time_of_use', 'demand_charge', 'critical_peak')),
  currency TEXT NOT NULL,
  rules JSONB NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('draft', 'active', 'retired')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, site_id, name),
  UNIQUE (tenant_id, id),
  CONSTRAINT fk_tariffs_tenant_site FOREIGN KEY (tenant_id, site_id) REFERENCES sites(tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_tariffs_tenant_site_status ON tariffs (tenant_id, site_id, status);

CREATE TABLE IF NOT EXISTS imports (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  site_id UUID NULL REFERENCES sites(id),
  import_type TEXT NOT NULL CHECK (import_type IN ('readings', 'tariff', 'assets', 'forecast')),
  source_name TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('queued', 'processing', 'completed', 'completed_with_errors', 'failed')),
  row_count INT NOT NULL DEFAULT 0,
  valid_count INT NOT NULL DEFAULT 0,
  invalid_count INT NOT NULL DEFAULT 0,
  error_report JSONB NOT NULL DEFAULT '[]',
  raw_file_path TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (row_count >= 0),
  CHECK (valid_count >= 0),
  CHECK (invalid_count >= 0),
  CONSTRAINT fk_imports_tenant_site FOREIGN KEY (tenant_id, site_id) REFERENCES sites(tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_imports_tenant_type_status ON imports (tenant_id, import_type, status);
CREATE INDEX IF NOT EXISTS idx_imports_tenant_site_created ON imports (tenant_id, site_id, created_at);

CREATE TABLE IF NOT EXISTS forecasts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  site_id UUID NOT NULL REFERENCES sites(id),
  forecast_at TIMESTAMPTZ NOT NULL,
  window_start TIMESTAMPTZ NOT NULL,
  window_end TIMESTAMPTZ NOT NULL,
  p10 JSONB NOT NULL,
  p50 JSONB NOT NULL,
  p90 JSONB NOT NULL,
  input_snapshot JSONB NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('queued', 'running', 'ready', 'failed')),
  failure_reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  CHECK (window_end > window_start),
  CONSTRAINT fk_forecasts_tenant_site FOREIGN KEY (tenant_id, site_id) REFERENCES sites(tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_forecasts_tenant_site_forecast_at ON forecasts (tenant_id, site_id, forecast_at);
CREATE INDEX IF NOT EXISTS idx_forecasts_tenant_status ON forecasts (tenant_id, status);

CREATE TABLE IF NOT EXISTS curtailment_plans (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  site_id UUID NOT NULL REFERENCES sites(id),
  tariff_id UUID NOT NULL REFERENCES tariffs(id),
  forecast_id UUID NULL REFERENCES forecasts(id),
  status TEXT NOT NULL CHECK (status IN ('queued', 'planning', 'ready', 'accepted', 'rejected', 'modified', 'expired', 'failed')),
  confidence_band TEXT NOT NULL CHECK (confidence_band IN ('p10', 'p50', 'p90')),
  input_snapshot JSONB NOT NULL,
  plan_actions JSONB NOT NULL DEFAULT '[]',
  rejected_actions JSONB NOT NULL DEFAULT '[]',
  savings_estimate JSONB NOT NULL DEFAULT '{}',
  risk_summary JSONB NOT NULL DEFAULT '{}',
  failure_reason TEXT NULL,
  expires_at TIMESTAMPTZ NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  CONSTRAINT fk_curtailment_plans_tenant_site FOREIGN KEY (tenant_id, site_id) REFERENCES sites(tenant_id, id),
  CONSTRAINT fk_curtailment_plans_tenant_tariff FOREIGN KEY (tenant_id, tariff_id) REFERENCES tariffs(tenant_id, id),
  CONSTRAINT fk_curtailment_plans_tenant_forecast FOREIGN KEY (tenant_id, forecast_id) REFERENCES forecasts(tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_curtailment_plans_tenant_site_status ON curtailment_plans (tenant_id, site_id, status);
CREATE INDEX IF NOT EXISTS idx_curtailment_plans_tenant_expires_at ON curtailment_plans (tenant_id, expires_at);

CREATE TABLE IF NOT EXISTS operator_feedback (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  plan_id UUID NOT NULL REFERENCES curtailment_plans(id),
  user_id UUID NOT NULL REFERENCES users(id),
  decision TEXT NOT NULL CHECK (decision IN ('accepted', 'rejected', 'modified')),
  reason_code TEXT NOT NULL CHECK (reason_code IN ('comfort_risk', 'production_risk', 'forecast_doubt', 'manual_override', 'other')),
  modified_actions JSONB NOT NULL DEFAULT '[]',
  original_snapshot JSONB NOT NULL,
  note TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT fk_operator_feedback_tenant_plan FOREIGN KEY (tenant_id, plan_id) REFERENCES curtailment_plans(tenant_id, id),
  CONSTRAINT fk_operator_feedback_tenant_user FOREIGN KEY (tenant_id, user_id) REFERENCES users(tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_operator_feedback_tenant_plan ON operator_feedback (tenant_id, plan_id);
CREATE INDEX IF NOT EXISTS idx_operator_feedback_tenant_user_created ON operator_feedback (tenant_id, user_id, created_at);
