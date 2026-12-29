import std/[json]
import db_connector/db_postgres
import ../config
import ../db/db_pool
import logging

proc dbHealthStatus*(pool: DbPool): JsonNode =
  try:
    let db = pool.openConnection()
    defer: db.close()
    let value = db.getValue(sql"SELECT 1")
    %*{"ok": value == "1", "database": "reachable"}
  except CatchableError as exc:
    logError("health.db_unreachable", "database health check failed", %*{"error": exc.msg})
    %*{"ok": false, "database": "unreachable", "error": "database connection failed"}

proc readinessStatus*(pool: DbPool; cfg: AppConfig): JsonNode =
  try:
    let db = pool.openConnection()
    defer: db.close()
    let migrations = db.getValue(sql"SELECT COUNT(*)::text FROM information_schema.tables WHERE table_name IN ('job_runs','outbox_events')")
    let ready = migrations == "2"
    %*{"ok": ready, "mode": $cfg.appMode, "job_table": ready, "outbox_table": ready, "integrations": {
      "iot_enabled": cfg.features.iotEnabled,
      "notification_hub_enabled": cfg.features.notificationHubEnabled,
      "workflow_engine_enabled": cfg.features.workflowEngineEnabled
    }}
  except CatchableError as exc:
    logError("health.readiness_failed", "readiness check failed", %*{"error": exc.msg})
    %*{"ok": false, "mode": $cfg.appMode, "job_table": false, "outbox_table": false, "error": "readiness check failed"}
