-- Foundation migration ledger. Detailed tenant-scoped schema lands in Phase 1 data items.
CREATE TABLE IF NOT EXISTS schema_migrations (
  version TEXT PRIMARY KEY,
  applied_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE EXTENSION IF NOT EXISTS timescaledb;
