# Coverage Matrix Fixtures

Fixtures in this directory support PRD §2b matrix coverage.

- Tariff/action fixtures belong under `tests/fixtures/coverage_matrix/tariffs/`.
- Asset/input fixtures belong under `tests/fixtures/assets/` using `{asset_type}_{input}.json` names.
- Every `✓` matrix cell needs a reachable implementation and a test.
- Every `✗` matrix cell needs an explicit rejection reason.
