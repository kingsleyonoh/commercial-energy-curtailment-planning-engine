# DB Pool Lifecycle

## What it establishes

`src/db/db_pool.nim` owns database lifecycle state and validates configuration before tenant-scoped modules perform data access.

## Files

- `src/db/db_pool.nim` — pool object, start/stop/requireStarted lifecycle.
- `src/db/migrations.nim` — migration discovery and release-command entrypoint.
- `migrations/001_foundation.sql` — idempotent migration ledger and Timescale extension check.
- `tests/verify_foundation.sh` — static wiring checks for migration and pool files.

## When to read this

Before writing any code that:
- Opens database connections.
- Runs migrations or first-run setup.
- Adds repositories, jobs, API routes, import services, replay, or planner persistence.

## Contract

- Data access must require an already-started pool and a tenant context where the table is tenant-scoped.
- Migrations must be idempotent and live under `migrations/`.
- `nimble migrate` is the release-command entrypoint; do not create parallel migration scripts.
- Tests must use local PostgreSQL/TimescaleDB for integration surfaces rather than mocks.

## Cross-references

- Related modules: `src/auth/tenant_context.nim`, `src/config.nim`.
- PRD: §7 shared utilities, §10 deployment, §10b health checks.
