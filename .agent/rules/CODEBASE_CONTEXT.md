# CODEBASE_CONTEXT — Commercial Energy Curtailment Planning Engine

Last updated: 2026-05-24  
Template synced: 2026-05-24

## Project Summary

Multi-tenant commercial energy curtailment planning engine. Operators import interval meter history, tariff rules, assets, and optional forecasts/sensor readings; the system generates feasible, explainable curtailment/shift/storage plans with savings, risk, rejected-action reasons, operator feedback, replay/backtest evidence, and optional ecosystem alerts/workflows.

## Tech Stack

| Layer | Technology |
|---|---|
| Language | Nim 2.x |
| Web | Mummy HTTP + server-rendered Nim templates |
| UI | HTMX + Tailwind CSS |
| Database | PostgreSQL 16 + TimescaleDB |
| Replay | DuckDB embedded |
| Jobs | Postgres-backed job table + advisory locks |
| Tests | testament, integration tests, Playwright |
| Hosting | Docker Compose locally, GHCR image for deployment |

## Commands

| Purpose | Command |
|---|---|
| Install deps | `nimble install -d` |
| Dev server | `nimble dev` |
| Build | `nimble build` |
| Run tests | `nimble test` |
| Run tests (unit only) | `nimble test --unit` |
| Run tests (integration only) | `nimble test --integration` |
| E2E tests | `npx playwright test` |
| Lint/check | `nim check src/main.nim` |
| Migrate | `nimble migrate` |
| First-run setup | `nimble setup` |
| Start infra | `docker compose up -d` |
| Stop infra | `docker compose down` |
| Check infra | `docker compose ps` |
| YOLO dry run | `/yolo-dry` |

## Project Structure

| Path | Purpose |
|---|---|
| `commercial_energy_planner.nimble` | Nim package definition and tasks |
| `migrations/` | SQL schema migrations |
| `src/main.nim` | HTTP server + worker entrypoint |
| `src/config.nim` | Env parsing and defaults |
| `src/auth/` | API key, JWT, tenant context |
| `src/db/` | DB pool, migrations, repositories |
| `src/imports/` | CSV/JSON parser and import service |
| `src/validation/` | Asset input and tariff rule validation |
| `src/timeseries/` | Qualified interval loading and gap detection |
| `src/tariffs/` | Tariff evaluator |
| `src/forecast/` | Forecast builder |
| `src/planner/` | Action matrix, feasibility, scoring, core planner |
| `src/feedback/` | Operator feedback service |
| `src/replay/` | Replay engine + DuckDB runner |
| `src/jobs/` | Job runner/repository |
| `src/integrations/` | Outbox + Hub/Workflow/IoT adapters |
| `src/ui/` | Server-rendered routes/templates |
| `src/api/` | API routes and error responses |
| `tests/fixtures/` | Deterministic import/integration/matrix fixtures |
| `tests/unit/` | Unit tests, especially matrix and feasibility rules |
| `tests/integration/` | DB/API integration tests |
| `tests/e2e/` | Playwright end-to-end flows |

## Shared Foundation

| Concern | Planned Path | Establishes |
|---|---|---|
| Config | `src/config.nim` | Env parsing, defaults, feature flags |
| DB pool | `src/db/db_pool.nim` | Startup/shutdown lifecycle and pooling |
| Tenant context | `src/auth/tenant_context.nim` | API key/JWT tenant resolution for every query/job |
| API errors | `src/api/errors.nim` | Standard `{ error: { code, message, details } }` shape |
| Time-series loader | `src/timeseries/time_series_loader.nim` | Qualified interval selection and quality filtering |
| Tariff evaluator | `src/tariffs/tariff_evaluator.nim` | Parsed tariff rules and cached evaluator output |
| Planner core | `src/planner/planner_core.nim` | Shared deterministic planner/replay decisions |
| Event outbox | `src/integrations/events_outbox.nim` | Retry-safe optional ecosystem events |
| Snapshot builder | `src/planner/snapshots.nim` | Frozen tenant/site/tariff/constraint inputs |

## Deep References

| Area | Path |
|---|---|
| Auth | `src/auth/` |
| Database | `src/db/`, `migrations/` |
| Imports | `src/imports/`, `tests/fixtures/imports/` |
| Coverage matrices | `src/planner/action_matrix.nim`, `src/validation/asset_inputs.nim` |
| Forecasting | `src/forecast/` |
| Planning | `src/planner/` |
| Replay | `src/replay/` |
| Jobs | `src/jobs/` |
| Integrations | `src/integrations/` |
| UI | `src/ui/` |
| API | `src/api/` |

## Database Schema Overview

Tenant root table plus tenant-scoped `users`, `sites`, `assets`, `interval_readings`, `tariffs`, `imports`, `forecasts`, `curtailment_plans`, `operator_feedback`, `replay_runs`, `job_runs`, `outbox_events`, and `integration_settings`. `interval_readings` is a Timescale hypertable on `observed_at`. All tenant-scoped indexes lead with `tenant_id`.

## Tenant Model

- Tenant context comes from `X-API-Key` hash lookup or JWT `tenant_id` claim.
- All DB access requires tenant context.
- `tenants` stores legal/display identity, contact, wordmark, timezone, currency.
- Plan/feedback/export/notification paths must freeze tenant/site identity snapshots.

## External Integrations

| Integration | Mode | Env Vars |
|---|---|---|
| IoT Sensor Data Aggregator | Optional NATS subscription to `sensors.>` | `IOT_ENABLED`, `IOT_NATS_URL`, `IOT_NATS_CREDS` |
| Notification Hub | Optional REST `POST /api/events` | `NOTIFICATION_HUB_ENABLED`, `NOTIFICATION_HUB_URL`, `NOTIFICATION_HUB_API_KEY` |
| Workflow Automation Engine | Optional REST manual triggers | `WORKFLOW_ENGINE_ENABLED`, `WORKFLOW_ENGINE_URL`, `WORKFLOW_ENGINE_API_KEY`, workflow IDs |
| Sentry | Optional errors | `SENTRY_DSN` |

## Key Patterns & Conventions

- Physical feasibility before economics.
- Rejected actions must be persisted and user-visible.
- p10/p50/p90 uncertainty labels must match the band used by planner logic.
- Optional integrations never roll back core planner state.
- Replay policies must use identical historical inputs and tariff snapshots.
- No cross-tenant cache entries.

## Environment Variables

See `.env.example` for full list. Mandatory groups: app, auth secrets, database, first-run tenant defaults, planner defaults, optional IoT/Hub/Workflow settings, observability.

## Gotchas

| Gotcha | Mitigation |
|---|---|
| Nim ecosystem may lack mature web/testing conventions | Keep HTTP and templates simple; isolate business logic for testament tests. |
| Timescale hypertable migrations need idempotency | Migrations must safely check extension/table/hypertable state. |
| DuckDB temp files can drift from UI totals | Replay tests must compare API, UI table, and export totals. |
| Matrix cells can be missed when enum values expand | Keep coverage matrices and explicit matrix tests as phase close-out gates. |
