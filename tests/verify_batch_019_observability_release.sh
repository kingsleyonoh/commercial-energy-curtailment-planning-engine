#!/usr/bin/env bash
set -euo pipefail
fail(){ echo "FAIL: $1" >&2; exit 1; }

require_file(){ [[ -f "$1" ]] || fail "$1 missing"; }
require_grep(){ local pattern="$1" file="$2" msg="$3"; grep -Eq "$pattern" "$file" || fail "$msg"; }
require_literal(){ local needle="$1" file="$2" msg="$3"; grep -Fq "$needle" "$file" || fail "$msg"; }

require_file src/observability/logging.nim
require_file src/observability/metrics.nim
require_file src/observability/health.nim
require_file src/integrations/notification_hub_client.nim
require_file src/integrations/workflow_engine_client.nim
require_file docs/deployment.md
require_file .github/workflows/ghcr.yml

require_literal 'proc logInfo*' src/observability/logging.nim 'structured info logger missing'
require_literal 'proc logError*' src/observability/logging.nim 'structured error logger missing'
require_literal 'parseJson($entry)' src/observability/logging.nim 'structured logger must emit JSON parseable stdout lines'
require_literal 'proc renderPrometheusMetrics*' src/observability/metrics.nim 'Prometheus metrics renderer missing'
require_literal 'energy_outbox_dead_letters_total' src/observability/metrics.nim 'dead-letter alert counter missing'
require_literal 'energy_forecast_failures_total' src/observability/metrics.nim 'forecast failure alert counter missing'
require_literal 'energy_jobs_failed_total' src/observability/metrics.nim 'failed job counter missing'
require_literal 'proc readinessStatus*' src/observability/health.nim 'readiness DB/job-table check missing'
require_literal '/health/db' src/main.nim 'DB health route missing'
require_literal '/health/ready' src/main.nim 'readiness route missing'
require_literal '/metrics' src/main.nim 'metrics route missing'
require_literal 'dispatchPeakRiskScanJob' src/jobs/job_runner.nim 'peak risk scan job dispatcher missing'
require_literal 'dispatchOutboxEventJob' src/jobs/job_runner.nim 'outbox dispatch job dispatcher missing'
require_literal 'energy.peak_risk_detected' src/jobs/job_repository.nim 'peak-risk scan must enqueue event payload'
require_literal 'claimNextOutboxEvent' src/integrations/events_outbox.nim 'outbox claim helper missing'
require_literal 'markOutboxSent' src/integrations/events_outbox.nim 'outbox sent transition missing'
require_literal 'markOutboxRetrying' src/integrations/events_outbox.nim 'outbox retry/dead-letter transition missing'
require_literal 'postNotificationHubEvent' src/integrations/notification_hub_client.nim 'Notification Hub adapter missing'
require_literal 'postWorkflowTrigger' src/integrations/workflow_engine_client.nim 'Workflow Engine adapter missing'
require_literal 'release_migrate' commercial_energy_planner.nimble 'migration release command missing'
require_literal 'HEALTHCHECK' Dockerfile 'container healthcheck missing'
require_literal 'command: ["/app/commercial_energy_planner"]' docker-compose.prod.yml 'production web/worker split command missing'
require_literal 'ghcr.io' .github/workflows/ghcr.yml 'GHCR workflow missing image target'
require_literal 'nimble release_migrate' docs/deployment.md 'deployment docs must describe release migration command'
require_literal 'APP_MODE=worker' docs/deployment.md 'deployment docs must describe worker split'

if command -v nim >/dev/null 2>&1; then
  nim check src/main.nim
else
  echo "WARN: nim not available; static observability/release checks completed"
fi
