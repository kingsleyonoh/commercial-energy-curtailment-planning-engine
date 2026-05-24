# Integration Test Harness

Integration tests run against local PostgreSQL 16 + TimescaleDB from `docker compose up -d`.

Rules:
- Do not mock PostgreSQL, TimescaleDB, or owned HTTP routes.
- Apply production migrations through `nimble migrate` before assertions.
- Use at least two tenants for tenant-scoped data tests.
- Keep coverage-matrix fixtures under `tests/fixtures/coverage_matrix/` and domain fixtures under their source-specific directories.
