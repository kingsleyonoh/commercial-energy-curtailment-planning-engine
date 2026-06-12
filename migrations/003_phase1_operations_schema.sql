CREATE TABLE IF NOT EXISTS replay_runs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  site_id UUID NOT NULL REFERENCES sites(id),
  tariff_id UUID NOT NULL REFERENCES tariffs(id),
  status TEXT NOT NULL CHECK (status IN ('queued', 'running', 'completed', 'failed')),
  window_start TIMESTAMPTZ NOT NULL,
  window_end TIMESTAMPTZ NOT NULL,
  policy TEXT NOT NULL CHECK (policy IN ('planner', 'no_action', 'threshold')),
  input_snapshot JSONB NOT NULL,
  result_summary JSONB NOT NULL DEFAULT '{}',
  failure_reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (window_end > window_start),
  CONSTRAINT fk_replay_runs_tenant_site FOREIGN KEY (tenant_id, site_id) REFERENCES sites(tenant_id, id),
  CONSTRAINT fk_replay_runs_tenant_tariff FOREIGN KEY (tenant_id, tariff_id) REFERENCES tariffs(tenant_id, id)
);

CREATE INDEX IF NOT EXISTS idx_replay_runs_tenant_site_status ON replay_runs (tenant_id, site_id, status);
CREATE INDEX IF NOT EXISTS idx_replay_runs_tenant_created ON replay_runs (tenant_id, created_at);

CREATE TABLE IF NOT EXISTS job_runs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  job_type TEXT NOT NULL CHECK (job_type IN ('ingest_interval_batch', 'build_forecast', 'generate_plan', 'plan_expiry_checker', 'replay_backtest', 'peak_risk_scan', 'emit_outbox_event')),
  status TEXT NOT NULL CHECK (status IN ('queued', 'running', 'completed', 'retrying', 'failed', 'cancelled')),
  run_after TIMESTAMPTZ NOT NULL DEFAULT now(),
  attempts INT NOT NULL DEFAULT 0,
  max_attempts INT NOT NULL DEFAULT 3,
  payload JSONB NOT NULL,
  locked_by TEXT NULL,
  locked_at TIMESTAMPTZ NULL,
  last_error TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (attempts >= 0),
  CHECK (max_attempts > 0),
  CHECK (attempts <= max_attempts)
);

CREATE INDEX IF NOT EXISTS idx_job_runs_tenant_status_run_after ON job_runs (tenant_id, status, run_after);
CREATE INDEX IF NOT EXISTS idx_job_runs_tenant_type_created ON job_runs (tenant_id, job_type, created_at);

CREATE TABLE IF NOT EXISTS outbox_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  event_type TEXT NOT NULL,
  event_id TEXT NOT NULL,
  destination TEXT NOT NULL CHECK (destination IN ('notification_hub', 'workflow_engine', 'local')),
  payload JSONB NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('queued', 'sent', 'retrying', 'dead_letter')),
  attempts INT NOT NULL DEFAULT 0,
  next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_error TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, destination, event_id),
  CHECK (attempts >= 0)
);

CREATE INDEX IF NOT EXISTS idx_outbox_events_tenant_status_next_attempt ON outbox_events (tenant_id, status, next_attempt_at);

CREATE TABLE IF NOT EXISTS integration_settings (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id),
  integration TEXT NOT NULL CHECK (integration IN ('iot_sensor_data_aggregator', 'notification_hub', 'workflow_engine')),
  enabled BOOLEAN NOT NULL DEFAULT false,
  config JSONB NOT NULL DEFAULT '{}',
  last_checked_at TIMESTAMPTZ NULL,
  status TEXT NOT NULL CHECK (status IN ('disabled', 'healthy', 'degraded', 'failed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, integration)
);

CREATE INDEX IF NOT EXISTS idx_integration_settings_tenant_status ON integration_settings (tenant_id, status);
