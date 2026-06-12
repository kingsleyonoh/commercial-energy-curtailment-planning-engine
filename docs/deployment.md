# Deployment

This project ships as a GHCR container image for VPS/NAS-style self-hosting. Do not put secrets in tracked files; populate `.env` on the host from `.env.example` placeholders.

## Release migration command

Run migrations before replacing web/worker processes:

```bash
nimble release_migrate
```

The command compiles the idempotent migration runner in release mode and applies all SQL migrations to `DATABASE_URL`.

## Production process split

Production should run separate web and worker containers from the same image:

```bash
APP_MODE=web /app/commercial_energy_planner
APP_MODE=worker /app/commercial_energy_planner
```

The web process exposes `/health`, `/health/db`, `/health/ready`, and `/metrics`. The worker process claims durable `job_runs`, including `peak_risk_scan` and `emit_outbox_event`.

## GHCR

`.github/workflows/ghcr.yml` builds and pushes a `ghcr.io` image on `main`. This lane only creates local files; do not deploy or push from an agent session.
