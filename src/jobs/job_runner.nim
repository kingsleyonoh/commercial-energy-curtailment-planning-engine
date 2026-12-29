import std/[json, options, os]
import ../config
import ../auth/tenant_context
import ../db/db_pool
import ../imports/import_service
import ../services/[planning_service, feedback_service]
import ../replay/replay_engine
import ../integrations/[events_outbox, notification_hub_client, workflow_engine_client]
import ../observability/logging
import job_repository

proc jobTenantContext(job: JobRun): TenantContext =
  let tenantName = if job.payloadSnapshot.hasKey("tenant_name"): job.payloadSnapshot{"tenant_name"}.getStr else: "job tenant"
  TenantContext(tenantId: job.tenantId, tenantName: tenantName, userId: none(string), role: trService, source: "job")

proc completeAfter(pool: DbPool; job: JobRun; action: proc() {.gcsafe.}) =
  action()
  logInfo("job.completed", "background job completed", %*{"job_id": job.id, "job_type": job.jobType})
  markJobCompleted(pool, job)

proc dispatchBuildForecastJob(pool: DbPool; cfg: AppConfig; job: JobRun) =
  let ctx = jobTenantContext(job)
  completeAfter(pool, job, proc() {.gcsafe.} = discard createForecast(pool, ctx, cfg, job.payloadSnapshot))

proc dispatchGeneratePlanJob(pool: DbPool; cfg: AppConfig; job: JobRun) =
  let ctx = jobTenantContext(job)
  completeAfter(pool, job, proc() {.gcsafe.} = discard createPlan(pool, ctx, cfg, job.payloadSnapshot))

proc dispatchIntervalImportJob(pool: DbPool; cfg: AppConfig; job: JobRun) =
  let ctx = jobTenantContext(job)
  completeAfter(pool, job, proc() {.gcsafe.} = discard importReadings(pool, ctx, cfg, job.payloadSnapshot))

proc dispatchPlanExpiryJob(pool: DbPool; cfg: AppConfig; job: JobRun) =
  let ctx = jobTenantContext(job)
  completeAfter(pool, job, proc() {.gcsafe.} = discard runPlanExpiryChecker(pool, ctx))

proc dispatchReplayBacktestJob(pool: DbPool; cfg: AppConfig; job: JobRun) =
  let ctx = jobTenantContext(job)
  completeAfter(pool, job, proc() {.gcsafe.} = discard runReplayBacktest(pool, cfg, ctx, job.payloadSnapshot{"replay_id"}.getStr))


proc dispatchPeakRiskScanJob(pool: DbPool; cfg: AppConfig; job: JobRun) =
  let ctx = jobTenantContext(job)
  completeAfter(pool, job, proc() {.gcsafe.} =
    let localCount = enqueuePeakRiskEvents(pool, ctx, job.payloadSnapshot)
    var integrationCount = 0
    if cfg.features.notificationHubEnabled or cfg.features.workflowEngineEnabled:
      integrationCount = enqueueOptionalPeakRiskIntegrations(pool, ctx, job.payloadSnapshot)
    logInfo("job.peak_risk_scan", "peak risk scan queued alerts", %*{"job_id": job.id, "local_events": localCount, "integration_events": integrationCount}))

proc dispatchOneOutbox(record: OutboxRecord; pool: DbPool; cfg: AppConfig) =
  case record.destination
  of "notification_hub": discard postNotificationHubEvent(cfg, record.tenantId, record.eventType, record.eventId, record.payload)
  of "workflow_engine": discard postWorkflowTrigger(cfg, record.tenantId, record.eventId, record.payload)
  of "local": discard 204
  else: raise newException(ValueError, "unsupported outbox destination: " & record.destination)

proc dispatchOutboxEventJob(pool: DbPool; cfg: AppConfig; job: JobRun) =
  completeAfter(pool, job, proc() {.gcsafe.} =
    let tenantFilter = if job.payloadSnapshot.hasKey("tenant_id"): job.payloadSnapshot{"tenant_id"}.getStr else: job.tenantId
    let claimed = claimNextOutboxEvent(pool, tenantFilter)
    if claimed.isSome:
      try:
        dispatchOneOutbox(claimed.get, pool, cfg)
        markOutboxSent(pool, claimed.get)
        logInfo("outbox.sent", "outbox event dispatched", %*{"outbox_id": claimed.get.id, "destination": claimed.get.destination})
      except CatchableError as exc:
        let safeError = sanitizeLogText(exc.msg)
        markOutboxRetrying(pool, claimed.get, safeError)
        logError("outbox.retrying", "outbox event dispatch failed", %*{"outbox_id": claimed.get.id, "destination": claimed.get.destination, "error": safeError})
    else:
      logInfo("outbox.empty", "no queued outbox event available", %*{"job_id": job.id}))

proc retryNotImplemented(pool: DbPool; job: JobRun) =
  markJobRetrying(pool, job, "job_type not implemented from payload snapshot: " & job.jobType)

proc executeJob*(pool: DbPool; cfg: AppConfig; job: JobRun) =
  ## Domain jobs must produce their side effects from job.payloadSnapshot before completion.
  ## Not-yet-wired jobs retry/fail visibly instead of recording false completed status.
  case job.jobType
  of "build_forecast": dispatchBuildForecastJob(pool, cfg, job)
  of "generate_plan": dispatchGeneratePlanJob(pool, cfg, job)
  of "ingest_interval_batch": dispatchIntervalImportJob(pool, cfg, job)
  of "plan_expiry_checker": dispatchPlanExpiryJob(pool, cfg, job)
  of "replay_backtest": dispatchReplayBacktestJob(pool, cfg, job)
  of "peak_risk_scan": dispatchPeakRiskScanJob(pool, cfg, job)
  of "emit_outbox_event": dispatchOutboxEventJob(pool, cfg, job)
  else:
    markJobRetrying(pool, job, "unsupported job_type: " & job.jobType)

proc runWorkerLoop*(pool: DbPool; cfg: AppConfig; once = false) =
  let workerId = "worker:" & $getCurrentProcessId()
  while true:
    let claimed = claimNextJob(pool, workerId)
    if claimed.isSome:
      try:
        executeJob(pool, cfg, claimed.get)
      except CatchableError as exc:
        markJobRetrying(pool, claimed.get, sanitizeLogText(exc.msg))
    elif once:
      break
    else:
      sleep(1000)
