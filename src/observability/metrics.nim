import std/[strutils]
import db_connector/db_postgres
import ../db/db_pool

proc metricLine(name: string; value: string): string = name & " " & value & "\n"

proc scalar(pool: DbPool; query: SqlQuery): string =
  try:
    let db = pool.openConnection()
    defer: db.close()
    result = db.getValue(query)
    if result.len == 0: result = "0"
  except CatchableError:
    result = "0"

proc renderPrometheusMetrics*(pool: DbPool): string =
  result = "# HELP energy_jobs_failed_total Failed background jobs by durable status.\n"
  result.add("# TYPE energy_jobs_failed_total counter\n")
  result.add(metricLine("energy_jobs_failed_total", scalar(pool, sql"SELECT COUNT(*)::text FROM job_runs WHERE status = 'failed'")))
  result.add("# HELP energy_outbox_dead_letters_total Outbox events in dead-letter state.\n")
  result.add("# TYPE energy_outbox_dead_letters_total gauge\n")
  result.add(metricLine("energy_outbox_dead_letters_total", scalar(pool, sql"SELECT COUNT(*)::text FROM outbox_events WHERE status = 'dead_letter'")))
  result.add("# HELP energy_forecast_failures_total Forecast jobs that failed.\n")
  result.add("# TYPE energy_forecast_failures_total counter\n")
  result.add(metricLine("energy_forecast_failures_total", scalar(pool, sql"SELECT COUNT(*)::text FROM job_runs WHERE job_type = 'build_forecast' AND status = 'failed'")))
  result.add("# HELP energy_outbox_queued_total Outbox events queued or retrying.\n")
  result.add("# TYPE energy_outbox_queued_total gauge\n")
  result.add(metricLine("energy_outbox_queued_total", scalar(pool, sql"SELECT COUNT(*)::text FROM outbox_events WHERE status IN ('queued','retrying')")))
