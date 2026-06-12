# Commercial Energy Curtailment Planning Engine — forecast-backed peak demand planning for commercial facilities

Built by [Kingsley Onoh](https://kingsleyonoh.com) · Systems Architect

## The Problem

Commercial facilities often know a costly peak window is coming, but the decision to curtail, shift load, discharge a battery, or do nothing still depends on spreadsheets and operator judgment. This engine turns interval-meter history, tariffs, forecasts, and asset constraints into explainable plans that show savings, comfort risk, battery-cycle impact, binding constraints, and rejected actions before the peak happens.

The shipped target is operational, not theoretical: 35,000 interval rows import in under 60 seconds, 24-hour plans stay under 15 seconds p95, and 12-month replays stay under 3 minutes on the fixture dataset.

## Architecture

```mermaid
%%{init: {'theme':'base','themeVariables':{'primaryColor':'#3B82F6','primaryTextColor':'#F0F0F5','primaryBorderColor':'#3B82F6','lineColor':'#3B82F6','secondaryColor':'#141418','tertiaryColor':'#0D0D0F','background':'#0D0D0F','mainBkg':'#141418','nodeBorder':'#3B82F6','clusterBkg':'#0D0D0F','clusterBorder':'#33333F','titleColor':'#F0F0F5','edgeLabelBackground':'#141418'}}}%%
graph TB
    Operator[Facility operator]
    UI[Server-rendered HTMX UI]
    API[Mummy HTTP API]

    subgraph Core[Planning core]
        Imports[Import service]
        Forecast[Forecast builder]
        Planner[Feasibility planner]
        Replay[DuckDB replay engine]
    end

    subgraph Data[Data store]
        PG[(PostgreSQL 16 + TimescaleDB)]
        Jobs[Advisory-lock jobs]
        Outbox[Event outbox]
    end

    subgraph Optional[Optional integrations]
        IoT[NATS sensor adapter]
        Hub[Notification Hub]
        Workflow[Workflow Engine]
    end

    Operator --> UI
    UI --> API
    API --> Imports
    API --> Forecast
    API --> Planner
    API --> Replay
    Imports --> PG
    Forecast --> PG
    Planner --> PG
    Replay --> PG
    Jobs --> Replay
    Jobs --> Outbox
    IoT --> Imports
    Outbox --> Hub
    Outbox --> Workflow
```

## Key Decisions

- I chose Nim with Mummy over a large web framework because the business logic matters more than framework convention, and compiled route handlers keep the service small.
- I chose PostgreSQL 16 with TimescaleDB over a separate time-series service because interval readings, tenants, tariffs, jobs, and audit records need one transactional boundary.
- I chose DuckDB for replay analytics over a second OLAP server because backtests need fast local scans without adding another deployed service.
- I chose explicit tariff/action and asset/input matrices over implicit planner branching because excluded actions must be rejected with a reason, not silently skipped.
- I chose optional adapters behind feature flags over mandatory ecosystem dependencies because CSV, JSON, and local forecasts must run the product by themselves.

## Setup

### Prerequisites

- Nim 2.x
- Nimble
- Docker and Docker Compose
- PostgreSQL 16 with TimescaleDB, or the bundled Compose stack
- DuckDB CLI, available as `duckdb` or set with `DUCKDB_CLI_PATH`
- Node.js 20+ for Playwright tests

### Installation

```bash
git clone https://github.com/kingsleyonoh/commercial-energy-curtailment-planning-engine.git
cd commercial-energy-curtailment-planning-engine
nimble install -d
```

### Environment

```bash
cp .env.example .env
```

| Variable | What it controls |
|---|---|
| `APP_ENV` | Runtime environment; production requires real secrets. |
| `APP_BASE_URL` | Public base URL used by generated links and local tests. |
| `APP_MODE` | `web` for HTTP server or `worker` for background jobs. |
| `PORT` | HTTP port. |
| `JWT_SECRET` | HMAC secret for UI/API JWT sessions. |
| `API_KEY_PEPPER` | Pepper used when hashing tenant API keys. |
| `POSTGRES_DB` | Database name for Compose. |
| `POSTGRES_USER` | Database user for Compose. |
| `POSTGRES_PASSWORD` | Database password for Compose. |
| `DATABASE_URL` | PostgreSQL connection string. |
| `DB_POOL_SIZE` | Database connection pool size. |
| `MAX_UPLOAD_BYTES` | Import body size limit. |
| `TRUST_PROXY_HEADERS` | Whether reverse-proxy headers are trusted. |
| `RATE_LIMIT_WINDOW_SECONDS` | Shared rate-limit window. |
| `RATE_LIMIT_TENANT_REGISTER_PER_MINUTE` | Tenant registration limit. |
| `RATE_LIMIT_AUTH_LOGIN_PER_MINUTE` | Login limit. |
| `RATE_LIMIT_TENANT_PROFILE_PER_MINUTE` | Tenant profile read limit. |
| `RATE_LIMIT_SITE_WRITE_PER_MINUTE` | Site write limit. |
| `RATE_LIMIT_SITE_READ_PER_MINUTE` | Site read limit. |
| `RATE_LIMIT_ASSET_WRITE_PER_MINUTE` | Asset write limit. |
| `RATE_LIMIT_ASSET_READ_PER_MINUTE` | Asset read limit. |
| `RATE_LIMIT_IMPORT_PER_MINUTE` | Import limit. |
| `RATE_LIMIT_FORECAST_WRITE_PER_MINUTE` | Forecast creation limit. |
| `RATE_LIMIT_FORECAST_READ_PER_MINUTE` | Forecast read limit. |
| `RATE_LIMIT_PLAN_WRITE_PER_MINUTE` | Plan creation and decision limit. |
| `RATE_LIMIT_PLAN_READ_PER_MINUTE` | Plan read limit. |
| `SELF_REGISTRATION_ENABLED` | Enables public tenant registration. |
| `DEFAULT_TENANT_NAME` | First-run seed tenant name. |
| `DEFAULT_ADMIN_EMAIL` | First-run seed admin login identifier. |
| `DEFAULT_ADMIN_PASSWORD` | First-run seed admin password. |
| `DEFAULT_INTERVAL_MINS` | Interval length for readings and planning. |
| `FORECAST_MIN_HISTORY_DAYS` | Minimum preferred history for forecasts. |
| `FORECAST_PREFERRED_HISTORY_DAYS` | Preferred history window for forecasts. |
| `PLAN_EXPIRY_MINUTES` | Time before ready plans expire. |
| `DEFAULT_CONFIDENCE_BAND` | Default planner band, normally `p90`. |
| `DUCKDB_CLI_PATH` | DuckDB executable path. |
| `IOT_ENABLED` | Enables the optional NATS sensor adapter. |
| `IOT_NATS_URL` | NATS broker URL. |
| `IOT_NATS_CREDS` | Optional NATS credentials file path. |
| `NOTIFICATION_HUB_ENABLED` | Enables Notification Hub dispatch. |
| `NOTIFICATION_HUB_URL` | Notification Hub base URL. |
| `NOTIFICATION_HUB_API_KEY` | Notification Hub API key. |
| `WORKFLOW_ENGINE_ENABLED` | Enables Workflow Engine calls. |
| `WORKFLOW_ENGINE_URL` | Workflow Engine base URL. |
| `WORKFLOW_ENGINE_API_KEY` | Workflow Engine API key. |
| `WORKFLOW_PLAN_APPROVAL_ID` | Workflow id for plan approvals. |
| `WORKFLOW_PEAK_RISK_ID` | Workflow id for peak-risk escalation. |
| `SENTRY_DSN` | Optional Sentry DSN. |
| `LOG_LEVEL` | Structured log level. |
| `METRICS_ENABLED` | Enables Prometheus metrics. |

### Run

```bash
# Start PostgreSQL/TimescaleDB and optional local services
docker compose up -d

# Run migrations and first-run seed
nimble setup

# Start the web process
nimble dev
```

The setup command prints a one-time tenant API key. Use it as `X-API-Key` for service calls.

## How It Works

```text
1. Register or seed a tenant.
2. Create a site and define assets with physical limits.
3. Import interval readings, tariffs, assets, and optional forecast files.
4. Build p10/p50/p90 forecasts for a peak window.
5. Generate a plan for a selected confidence band.
6. Inspect selected actions, rejected actions, binding constraints, savings, and risk.
7. Accept, reject, or modify the plan without changing the original recommendation.
8. Replay historical windows against planner, no-action, and threshold baselines.
9. Optional adapters emit alerts or workflow triggers without blocking the core plan.
```

## Usage

### Fast path: seed and inspect the tenant

```bash
nimble setup
curl -s http://localhost:8080/tenants/me \
  -H "X-API-Key: $ENERGY_PLANNER_API_KEY"
```

Expected shape:

```json
{
  "id": "tenant-id",
  "name": "Default Facilities Operator",
  "feature_flags": {
    "iot_enabled": false,
    "notification_hub_enabled": false,
    "workflow_engine_enabled": false
  }
}
```

### Create a site

```bash
curl -s -X POST http://localhost:8080/api/sites \
  -H "X-API-Key: $ENERGY_PLANNER_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"name":"North Plant","timezone":"UTC","location":{"country":"GB"}}'
```

Expected shape:

```json
{
  "id": "site-id",
  "tenant_id": "tenant-id",
  "name": "North Plant",
  "timezone": "UTC",
  "status": "active"
}
```

### Import readings and assets

```bash
curl -s -X POST http://localhost:8080/api/imports/readings \
  -H "X-API-Key: $ENERGY_PLANNER_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "site_id":"site-id",
    "source_name":"readings.csv",
    "format":"csv",
    "content":"observed_at,kw,kwh,quality,source\n2026-03-30T16:00:00Z,260,65,actual,csv"
  }'
```

```bash
curl -s -X POST http://localhost:8080/api/assets \
  -H "X-API-Key: $ENERGY_PLANNER_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "site_id":"site-id",
    "asset_type":"building_load",
    "name":"Main load",
    "capacity_kw":320,
    "constraints":{"meter_kw":260,"forecast_kw":310,"comfort_limit":1.5}
  }'
```

Import reports include valid and invalid counts plus line-level errors when rows fail validation.

### Build a forecast and plan

```bash
curl -s -X POST http://localhost:8080/api/forecasts \
  -H "X-API-Key: $ENERGY_PLANNER_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"site_id":"site-id","window_start":"2026-03-30T16:00:00Z","window_end":"2026-03-30T18:00:00Z"}'
```

```bash
curl -s -X POST http://localhost:8080/api/plans \
  -H "X-API-Key: $ENERGY_PLANNER_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"site_id":"site-id","forecast_id":"forecast-id","confidence_band":"p90"}'
```

Plan responses include:

```json
{
  "id": "plan-id",
  "status": "ready",
  "confidence_band": "p90",
  "selected_actions": [],
  "rejected_actions": [],
  "savings_estimate": {
    "expected_savings": 0,
    "currency": "GBP",
    "forecast_band_kw": 310
  },
  "risk_summary": {
    "binding_constraints": [],
    "comfort_risk": "low",
    "battery_cycle_impact": "one_cycle_or_less"
  }
}
```

Open `http://localhost:8080/plans/{plan-id}` with a tenant JWT cookie to review the same data as operator-readable tables and cards.

### Record an operator decision

Plan decisions require a JWT session because the audit record needs a user identity.

```bash
curl -s -X POST http://localhost:8080/api/plans/plan-id/decision \
  -H "Authorization: Bearer $TENANT_JWT" \
  -H "Content-Type: application/json" \
  -d '{"decision":"accept","reason_code":"operator_approved","note":"Approved for the peak window"}'
```

The feedback record preserves `original_snapshot`; modified actions do not overwrite the planner output.

### Replay a historical window

```bash
curl -s -X POST http://localhost:8080/api/replays \
  -H "X-API-Key: $ENERGY_PLANNER_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "site_id":"site-id",
    "tariff_id":"tariff-id",
    "window_start":"2026-03-01T00:00:00Z",
    "window_end":"2026-03-31T23:45:00Z",
    "policies":["planner","no_action","threshold"],
    "confidence_band":"p90"
  }'
```

```bash
curl -s http://localhost:8080/api/replays/replay-id/export.json \
  -H "X-API-Key: $ENERGY_PLANNER_API_KEY"
```

Replay results compare planner, no-action, and threshold policies using the same historical input snapshot. CSV export is also available at `/api/replays/{id}/export.csv`.

### Web UI routes

| Route | What the operator does |
|---|---|
| `/` | See peak risk, latest forecast, latest plans, and run planning actions. |
| `/imports` | Upload readings, tariffs, assets, forecasts, and inspect line errors. |
| `/assets` | Review and administer asset constraints. |
| `/tariffs` | Review and administer tariff rules. |
| `/plans/:id` | Inspect actions, rejections, binding constraints, exports, and decision audit. |
| `/replay` | Run and compare backtests; download evidence. |
| `/settings/integrations` | See disabled/degraded optional adapters and admin settings. |
| `/settings` | Manage tenant identity and users. |

## Tests

```bash
nimble test
npx playwright test
bash tests/verify_operator_plan_qa_fixes.sh
bash tests/verify_replay_export_api_qa_fixes.sh
bash scripts/scan-secrets.sh --mode all
```

## AI Integration

This project includes machine-readable context for AI tools:

| File | What it does |
|------|-------------|
| [`llms.txt`](llms.txt) | Project summary for LLMs ([llmstxt.org](https://llmstxt.org)) |
| [`AGENTS.md`](AGENTS.md) | Full codebase instructions for AI coding agents |
| [`openapi.yaml`](openapi.yaml) | OpenAPI 3.1 API specification |
| [`mcp.json`](mcp.json) | MCP server definition for AI IDEs |

### Cursor / Other AI IDEs

Point your AI agent at `AGENTS.md` for full codebase context.

## Deployment

This project can run as separate web and worker containers with PostgreSQL/TimescaleDB behind them.

### Production Stack

| Component | Role |
|-----------|------|
| `web` | HTTP API and server-rendered UI. |
| `worker` | Background jobs, replay completion, outbox dispatch, peak-risk scans. |
| `db` | PostgreSQL 16 with TimescaleDB storage. |
| `energy_planner_pgdata` | Persistent database volume. |

### Self-Host

```bash
# Pull the image
docker pull ghcr.io/kingsleyonoh/commercial-energy-curtailment-planning-engine:latest

# Or use the compose file
docker compose -f docker-compose.prod.yml up -d
```

Set the environment variables listed in **Setup > Environment** before starting.

---

Full case study, architectural breakdown, and engineering deep-dive at [kingsleyonoh.com/projects/peak-demand-planning-engine](https://www.kingsleyonoh.com/projects/peak-demand-planning-engine)
