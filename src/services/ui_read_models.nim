import std/[json, strutils]
import db_connector/db_postgres
import ../auth/tenant_context
import ../config
import ../db/[db_pool, json_helpers, repositories]
import planning_service
import feedback_service
import tenant_service

proc forecastRowJson(row: Row): JsonNode =
  %*{"id": row[0], "site_id": row[1], "forecast_at": row[2], "status": row[3],
    "p10": parseJsonOrEmpty(row[4]), "p50": parseJsonOrEmpty(row[5]), "p90": parseJsonOrEmpty(row[6])}

proc latestForecastForUi(pool: DbPool; ctx: TenantContext): JsonNode =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, site_id::text,
      to_char(forecast_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      status, p10::text, p50::text, p90::text
    FROM forecasts WHERE tenant_id = ?::uuid ORDER BY forecast_at DESC LIMIT 1
  """, ctx.tenantId)
  if row.len == 0 or row[0].len == 0: newJObject() else: forecastRowJson(row)

proc importReportsForUi(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT id::text, site_id::text, import_type, source_name, status,
      row_count::text, valid_count::text, invalid_count::text, error_report::text
    FROM imports WHERE tenant_id = ?::uuid ORDER BY created_at DESC LIMIT 10
  """, ctx.tenantId):
    result.add(%*{"id": row[0], "site_id": row[1], "import_type": row[2],
      "source_name": row[3], "status": row[4], "row_count": row[5],
      "valid_count": row[6], "invalid_count": row[7], "error_report": parseJsonOrEmpty(row[8])})

proc assetsForUi(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  for asset in listAssets(pool, ctx):
    result.add(%*{"id": asset.id, "site_id": asset.siteId, "asset_type": asset.assetType,
      "name": asset.name, "capacity_kw": asset.capacityKw, "capacity_kwh": asset.capacityKwh,
      "status": asset.status, "constraints": asset.constraints})

proc tariffsForUi(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT id::text, site_id::text, name, tariff_type, status, currency, rules::text,
      to_char(updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    FROM tariffs WHERE tenant_id = ?::uuid ORDER BY updated_at DESC LIMIT 25
  """, ctx.tenantId):
    result.add(%*{"id": row[0], "site_id": row[1], "name": row[2],
      "tariff_type": row[3], "status": row[4], "currency": row[5],
      "rules": parseJsonOrEmpty(row[6]), "updated_at": row[7]})

proc peakRiskFromPlans(plans: JsonNode): string =
  if plans.kind == JArray and plans.len > 0:
    let first = plans[0]
    if first{"status"}.getStr in ["failed", "expired"]: return "action required"
    if first{"risk_summary"}.kind == JObject and first{"risk_summary"}.len > 0: return "review plan risk"
    return first{"status"}.getStr
  "no current plan"

proc replayRowsForUi(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT id::text, site_id::text, tariff_id::text, status, policy,
      to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_end AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      result_summary::text, COALESCE(failure_reason, '')
    FROM replay_runs WHERE tenant_id = ?::uuid ORDER BY created_at DESC LIMIT 25
  """, ctx.tenantId):
    result.add(%*{"id": row[0], "site_id": row[1], "tariff_id": row[2],
      "status": row[3], "policy": row[4], "window_start": row[5], "window_end": row[6],
      "result_summary": parseJsonOrEmpty(row[7]), "failure_reason": row[8],
      "replay_totals_parity": parseJsonOrEmpty(row[7]){"replay_totals_parity"},
      "same_historical_input_snapshot": parseJsonOrEmpty(row[7]){"same_historical_input_snapshot"}.getBool})

proc integrationRowsFromDb(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT integration, enabled::text, config::text, status,
      COALESCE(to_char(last_checked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '')
    FROM integration_settings WHERE tenant_id = ?::uuid ORDER BY integration
  """, ctx.tenantId):
    result.add(%*{"integration": row[0], "enabled": row[1] == "true",
      "config": parseJsonOrEmpty(row[2]), "status": row[3], "last_checked_at": row[4]})

proc hasIntegration(rows: JsonNode; name: string): bool =
  for row in rows:
    if row{"integration"}.getStr == name: return true
  false

proc addDefaultIntegration(rows: JsonNode; name: string; enabled: bool) =
  if not rows.hasIntegration(name):
    rows.add(%*{"integration": name, "enabled": enabled, "config": {},
      "status": (if enabled: "degraded" else: "disabled"), "last_checked_at": ""})

proc localAlertsFromDb(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT event_type, payload::text, status,
      to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    FROM outbox_events
    WHERE tenant_id = ?::uuid AND destination = 'local'
      AND event_type IN ('energy.plan_expired', 'energy.forecast_failed', 'energy.integration_failed')
    ORDER BY created_at DESC LIMIT 10
  """, ctx.tenantId):
    result.add(%*{"event_type": row[0], "payload": parseJsonOrEmpty(row[1]),
      "status": row[2], "created_at": row[3]})

proc usersForSettings(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT id::text, email, name, role, is_active::text
    FROM users WHERE tenant_id = ?::uuid ORDER BY role, email LIMIT 50
  """, ctx.tenantId):
    result.add(%*{"id": row[0], "email": row[1], "name": row[2],
      "role": row[3], "is_active": row[4] == "true"})

proc loadDashboardSummaryForUi*(pool: DbPool; ctx: TenantContext): JsonNode =
  let plans = listPlans(pool, ctx)
  %*{"latest_forecast": latestForecastForUi(pool, ctx), "latest_plans": plans,
    "current_peak_risk": peakRiskFromPlans(plans), "local_alerts": localAlertsFromDb(pool, ctx)}

proc loadImportReportsForUi*(pool: DbPool; ctx: TenantContext): JsonNode =
  importReportsForUi(pool, ctx)

proc loadAdminInventoryForUi*(pool: DbPool; ctx: TenantContext): JsonNode =
  %*{"assets": assetsForUi(pool, ctx), "tariffs": tariffsForUi(pool, ctx)}

proc loadFeedbackForPlan*(pool: DbPool; ctx: TenantContext; planId: string): JsonNode =
  feedbackForPlan(pool, ctx, planId)

proc loadLocalAlertsForUi*(pool: DbPool; ctx: TenantContext): JsonNode =
  localAlertsFromDb(pool, ctx)

proc loadPlanDetailForUi*(pool: DbPool; ctx: TenantContext; planId: string): JsonNode =
  getPlan(pool, ctx, planId)

proc loadReplayRunsForUi*(pool: DbPool; ctx: TenantContext): JsonNode =
  replayRowsForUi(pool, ctx)

proc loadIntegrationSettingsForUi*(pool: DbPool; cfg: AppConfig; ctx: TenantContext): JsonNode =
  result = integrationRowsFromDb(pool, ctx)
  result.addDefaultIntegration("iot_sensor_data_aggregator", cfg.features.iotEnabled)
  result.addDefaultIntegration("notification_hub", cfg.features.notificationHubEnabled)
  result.addDefaultIntegration("workflow_engine", cfg.features.workflowEngineEnabled)

proc loadTenantSettingsForUi*(pool: DbPool; cfg: AppConfig; ctx: TenantContext): JsonNode =
  %*{"tenant": profileTenant(pool, cfg, ctx), "users": usersForSettings(pool, ctx)}
