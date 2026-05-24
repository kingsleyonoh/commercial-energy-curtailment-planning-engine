# Tenant, Error, and Planner Foundation Patterns

## What it establishes

Tenant context, canonical API error envelopes, tenant-scoped tariff cache keys, qualified time-series loading, planner input validation, and retry-safe outbox payload construction are shared contracts.

## Files

- `src/auth/tenant_context.nim` — tenant resolution result and role checks.
- `src/api/errors.nim` — `{ error: { code, message, details, timestamp } }` envelope.
- `src/tariffs/tariff_evaluator.nim` — tenant-scoped tariff parse cache.
- `src/timeseries/time_series_loader.nim` — tenant/site/window qualified readings.
- `src/planner/planner_core.nim` — planner input validation and deterministic decision shell.
- `src/integrations/events_outbox.nim` — retry-safe event envelope construction.
- `tests/unit/test_foundation_contracts.nim` — verifies tenant/cache/error/planner contracts.

## When to read this

Before writing any code that:
- Resolves tenant identity for API, UI, jobs, imports, planner, replay, or outbox.
- Returns API errors.
- Parses or caches tariffs.
- Loads interval readings.
- Generates planner decisions or outbox events.

## Contract

- Tenant context must be resolved before data-bearing access.
- Cache keys include `tenant_id`; no cross-tenant cache entries.
- Planner inputs must match the current tenant before feasibility/economics run.
- Error responses use the canonical envelope from `src/api/errors.nim`.
- Outbox payloads are built with immutable payload data so retries do not re-query mutable state.

## Cross-references

- Related modules: future `src/api/routes.nim`, `src/jobs/job_runner.nim`, `src/imports/import_service.nim`.
- PRD: §2 architecture principles, §7 shared utilities, §8b errors, §10b caching.
