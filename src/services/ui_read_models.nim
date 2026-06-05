import std/[json, strutils]
import db_connector/db_postgres
import ../auth/tenant_context
import ../db/[db_pool, json_helpers, repositories]
import planning_service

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
      "name": asset.name, "status": asset.status, "constraints": asset.constraints})

proc tariffsForUi(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT id::text, site_id::text, name, tariff_type, status, currency,
      to_char(updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    FROM tariffs WHERE tenant_id = ?::uuid ORDER BY updated_at DESC LIMIT 25
  """, ctx.tenantId):
    result.add(%*{"id": row[0], "site_id": row[1], "name": row[2],
      "tariff_type": row[3], "status": row[4], "currency": row[5], "updated_at": row[6]})

proc peakRiskFromPlans(plans: JsonNode): string =
  if plans.kind == JArray and plans.len > 0:
    let first = plans[0]
    if first{"status"}.getStr in ["failed", "expired"]: return "action required"
    if first{"risk_summary"}.kind == JObject and first{"risk_summary"}.len > 0: return "review plan risk"
    return first{"status"}.getStr
  "no current plan"

proc loadDashboardSummaryForUi*(pool: DbPool; ctx: TenantContext): JsonNode =
  let plans = listPlans(pool, ctx)
  %*{"latest_forecast": latestForecastForUi(pool, ctx), "latest_plans": plans,
    "current_peak_risk": peakRiskFromPlans(plans)}

proc loadImportReportsForUi*(pool: DbPool; ctx: TenantContext): JsonNode =
  importReportsForUi(pool, ctx)

proc loadAdminInventoryForUi*(pool: DbPool; ctx: TenantContext): JsonNode =
  %*{"assets": assetsForUi(pool, ctx), "tariffs": tariffsForUi(pool, ctx)}

proc loadPlanDetailForUi*(pool: DbPool; ctx: TenantContext; planId: string): JsonNode =
  getPlan(pool, ctx, planId)
