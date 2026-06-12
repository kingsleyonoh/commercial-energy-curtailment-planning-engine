# Core Config Loading

## What it establishes

Environment parsing is centralized in `src/config.nim`; feature flags, planner defaults, optional integration URLs, source priority, and production secret validation must flow through `loadConfig()`.

## Files

- `src/config.nim` — config object, env parsing, feature flags, source priority.
- `.env.example` — committed placeholder documentation for every supported variable.
- `tests/unit/test_foundation_contracts.nim` — verifies source priority ordering.

## When to read this

Before writing any code that:
- Reads environment variables.
- Adds a feature flag or integration URL.
- Changes source priority for interval readings.
- Needs app mode, DB pool size, planner defaults, or production secret checks.

## Contract

- Do not call `getEnv` outside `src/config.nim` unless adding a low-level bootstrap exception with tests.
- Optional ecosystem integrations default disabled.
- Source priority is tenant-safe and ordered `iot > api > csv > manual > fixture`.
- Production must reject placeholder `JWT_SECRET` and `API_KEY_PEPPER` values.
- `.env.example` may contain placeholders only; local `.env*` files are not committed.

## Cross-references

- Related modules: `src/db/db_pool.nim`, `src/main.nim`.
- PRD: §5.1 source priority, §10 deployment, §14 environment variables.
