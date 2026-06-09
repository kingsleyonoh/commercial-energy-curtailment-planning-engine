import std/[json, options, os, strformat]
import ../config
import ../auth/tenant_context
import ../db/db_pool
import ../imports/import_service
import ../services/[planning_service, feedback_service]
import ../replay/replay_engine
import job_repository

proc jobTenantContext(job: JobRun): TenantContext =
  let tenantName = if job.payloadSnapshot.hasKey("tenant_name"): job.payloadSnapshot{"tenant_name"}.getStr else: "job tenant"
  TenantContext(tenantId: job.tenantId, tenantName: tenantName, userId: none(string), role: trService, source: "job")

proc completeAfter(pool: DbPool; job: JobRun; action: proc() {.gcsafe.}) =
  action()
  echo fmt"{{\"event\":\"job.completed\",\"job_id\":\"{job.id}\",\"job_type\":\"{job.jobType}\"}}"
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
  of "peak_risk_scan", "emit_outbox_event": retryNotImplemented(pool, job)
  else:
    markJobRetrying(pool, job, "unsupported job_type: " & job.jobType)

proc runWorkerLoop*(pool: DbPool; cfg: AppConfig; once = false) =
  let workerId = getHostname() & ":" & $getCurrentProcessId()
  while true:
    let claimed = claimNextJob(pool, workerId)
    if claimed.isSome:
      try:
        executeJob(pool, cfg, claimed.get)
      except CatchableError as exc:
        markJobRetrying(pool, claimed.get, exc.msg)
    elif once:
      break
    else:
      sleep(1000)
