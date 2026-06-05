import std/[json, options, times, strutils]
import db_connector/db_postgres
import ../auth/tenant_context
import ../db/db_pool
import ../db/json_helpers

const RetryBackoffSeconds* = 60

type
  JobRun* = object
    id*, tenantId*, jobType*, status*, lockedBy*, lastError*: string
    attempts*, maxAttempts*: int
    runAfter*, lockedAt*: string
    payloadSnapshot*: JsonNode

proc jobFromRow(row: Row): JobRun =
  JobRun(id: row[0], tenantId: row[1], jobType: row[2], status: row[3],
    runAfter: row[4], attempts: parseInt(row[5]), maxAttempts: parseInt(row[6]),
    payloadSnapshot: parseJsonOrEmpty(row[7]), lockedBy: row[8], lockedAt: row[9], lastError: row[10])

proc enqueueJobRun*(pool: DbPool; ctx: TenantContext; jobType: string; payloadSnapshot: JsonNode; runAfter = "now()"; maxAttempts = 3): string =
  ## The payload is a frozen snapshot required for replayable deferred work.
  let db = pool.openConnection()
  defer: db.close()
  db.getValue(sql"""
    INSERT INTO job_runs (tenant_id, job_type, status, run_after, max_attempts, payload)
    VALUES (?::uuid, ?, 'queued', CASE WHEN ? = 'now()' THEN now() ELSE ?::timestamptz END, ?, ?::jsonb)
    RETURNING id::text
  """, ctx.tenantId, jobType, runAfter, runAfter, maxAttempts, $payloadSnapshot)

proc claimNextJob*(pool: DbPool; workerId: string): Option[JobRun] =
  ## Uses a transaction-scoped Postgres advisory lock so only one worker can own a runnable job.
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    WITH candidate AS (
      SELECT id FROM job_runs
      WHERE status IN ('queued', 'retrying') AND run_after <= now()
      ORDER BY run_after, created_at
      LIMIT 1
    ), locked AS (
      SELECT j.id FROM job_runs j JOIN candidate c ON c.id = j.id
      WHERE pg_try_advisory_lock(hashtext(j.tenant_id::text), hashtext(j.id::text))
    )
    UPDATE job_runs j
    SET status = 'running', locked_by = ?, locked_at = now(),
        attempts = attempts + 1, updated_at = now()
    FROM locked WHERE j.id = locked.id
    RETURNING j.id::text, j.tenant_id::text, j.job_type, j.status,
      to_char(j.run_after AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      j.attempts::text, j.max_attempts::text, j.payload::text,
      COALESCE(j.locked_by, ''), COALESCE(to_char(j.locked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), ''),
      COALESCE(j.last_error, '')
  """, workerId)
  if row.len == 0 or row[0].len == 0: none(JobRun) else: some(jobFromRow(row))

proc markJobCompleted*(pool: DbPool; job: JobRun) =
  let db = pool.openConnection()
  defer: db.close()
  db.exec(sql"""
    UPDATE job_runs SET status = 'completed', locked_by = NULL, locked_at = NULL,
      last_error = NULL, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid AND status = 'running'
  """, job.tenantId, job.id)

proc markJobRetrying*(pool: DbPool; job: JobRun; error: string) =
  let db = pool.openConnection()
  defer: db.close()
  db.exec(sql"""
    UPDATE job_runs
    SET status = CASE WHEN attempts >= max_attempts THEN 'failed' ELSE 'retrying' END,
      run_after = now() + (? || ' seconds')::interval,
      locked_by = NULL, locked_at = NULL, last_error = ?, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid AND status = 'running'
  """, $RetryBackoffSeconds, error.strip, job.tenantId, job.id)

proc cancelJobRun*(pool: DbPool; ctx: TenantContext; jobId: string) =
  let db = pool.openConnection()
  defer: db.close()
  db.exec(sql"""
    UPDATE job_runs SET status = 'cancelled', locked_by = NULL, locked_at = NULL, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid AND status IN ('queued', 'retrying', 'running')
  """, ctx.tenantId, jobId)
