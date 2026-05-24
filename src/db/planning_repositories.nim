import std/[json, options, strutils, times]
import std/db_postgres
import ../auth/tenant_context
import ../timeseries/time_series_loader
import db_pool

type
  ForecastRecord* = object
    id*, tenantId*, siteId*, forecastAt*, windowStart*, windowEnd*, status*, failureReason*: string
    p10*, p50*, p90*, inputSnapshot*: JsonNode

  PlanTariffRecord* = object
    id*, tenantId*, siteId*, tariffType*, currency*: string
    rules*: JsonNode
    updatedAt*: string

  PlanAssetRecord* = object
    id*, assetType*: string
    capacityKw*, capacityKwh*: float
    constraints*: JsonNode

  CurtailmentPlanRecord* = object
    id*, tenantId*, siteId*, tariffId*, forecastId*, status*, confidenceBand*, failureReason*, expiresAt*: string
    inputSnapshot*, planActions*, rejectedActions*, savingsEstimate*, riskSummary*: JsonNode

proc parseJsonOrEmpty(value: string): JsonNode =
  if value.len == 0: newJObject() else: parseJson(value)

proc forecastFromRow(row: Row): ForecastRecord =
  ForecastRecord(id: row[0], tenantId: row[1], siteId: row[2], forecastAt: row[3],
    windowStart: row[4], windowEnd: row[5], p10: parseJsonOrEmpty(row[6]),
    p50: parseJsonOrEmpty(row[7]), p90: parseJsonOrEmpty(row[8]),
    inputSnapshot: parseJsonOrEmpty(row[9]), status: row[10], failureReason: row[11])

proc planFromRow(row: Row): CurtailmentPlanRecord =
  CurtailmentPlanRecord(id: row[0], tenantId: row[1], siteId: row[2], tariffId: row[3],
    forecastId: row[4], status: row[5], confidenceBand: row[6], inputSnapshot: parseJsonOrEmpty(row[7]),
    planActions: parseJsonOrEmpty(row[8]), rejectedActions: parseJsonOrEmpty(row[9]),
    savingsEstimate: parseJsonOrEmpty(row[10]), riskSummary: parseJsonOrEmpty(row[11]),
    failureReason: row[12], expiresAt: row[13])

proc parseUtcText(value: string): DateTime =
  parse(value, "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())

proc qualityFromText(value: string): ReadingQuality =
  case value
  of "missing": rqMissing
  of "estimated": rqEstimated
  else: rqActual

proc persistForecast*(pool: DbPool; ctx: TenantContext; siteId, windowStart, windowEnd: string; p10, p50, p90, inputSnapshot: JsonNode; status, failureReason: string): ForecastRecord =
  let db = pool.openConnection()
  defer: db.close()
  forecastFromRow(db.getRow(sql"""
    INSERT INTO forecasts (tenant_id, site_id, forecast_at, window_start, window_end,
      p10, p50, p90, input_snapshot, status, failure_reason)
    VALUES (?::uuid, ?::uuid, now(), ?::timestamptz, ?::timestamptz,
      ?::jsonb, ?::jsonb, ?::jsonb, ?::jsonb, ?, NULLIF(?, ''))
    RETURNING id::text, tenant_id::text, site_id::text,
      to_char(forecast_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_end AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      p10::text, p50::text, p90::text,
      input_snapshot::text, status, COALESCE(failure_reason, '')
  """, ctx.tenantId, siteId, windowStart, windowEnd, $p10, $p50, $p90, $inputSnapshot, status, failureReason))

proc getForecastById*(pool: DbPool; ctx: TenantContext; forecastId: string): Option[ForecastRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, tenant_id::text, site_id::text,
      to_char(forecast_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_end AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      p10::text, p50::text, p90::text,
      input_snapshot::text, status, COALESCE(failure_reason, '')
    FROM forecasts WHERE tenant_id = ?::uuid AND id = ?::uuid
  """, ctx.tenantId, forecastId)
  if row.len == 0 or row[0].len == 0: none(ForecastRecord) else: some(forecastFromRow(row))

proc findActiveTariffForPlan*(pool: DbPool; ctx: TenantContext; siteId: string): Option[PlanTariffRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, tenant_id::text, site_id::text, tariff_type, currency, rules::text,
      to_char(updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    FROM tariffs WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND status = 'active'
    ORDER BY updated_at DESC LIMIT 1
  """, ctx.tenantId, siteId)
  if row.len == 0 or row[0].len == 0: return none(PlanTariffRecord)
  some(PlanTariffRecord(id: row[0], tenantId: row[1], siteId: row[2], tariffType: row[3], currency: row[4], rules: parseJsonOrEmpty(row[5]), updatedAt: row[6]))

proc getTariffForPlan*(pool: DbPool; ctx: TenantContext; tariffId: string): Option[PlanTariffRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, tenant_id::text, site_id::text, tariff_type, currency, rules::text,
      to_char(updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    FROM tariffs WHERE tenant_id = ?::uuid AND id = ?::uuid AND status = 'active'
  """, ctx.tenantId, tariffId)
  if row.len == 0 or row[0].len == 0: return none(PlanTariffRecord)
  some(PlanTariffRecord(id: row[0], tenantId: row[1], siteId: row[2], tariffType: row[3], currency: row[4], rules: parseJsonOrEmpty(row[5]), updatedAt: row[6]))

proc loadQualifiedIntervalWindow*(pool: DbPool; ctx: TenantContext; siteId: string; windowStart, windowEnd: DateTime): QualifiedIntervalWindow =
  let db = pool.openConnection()
  defer: db.close()
  var readings: seq[IntervalReading] = @[]
  for row in db.getAllRows(sql"""
    SELECT to_char(observed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      interval_mins::text, kw::text, kwh::text, quality, source
    FROM interval_readings
    WHERE tenant_id = ?::uuid AND site_id = ?::uuid
      AND observed_at >= ?::timestamptz AND observed_at < ?::timestamptz
    ORDER BY observed_at
  """, ctx.tenantId, siteId, windowStart.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"), windowEnd.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")):
    readings.add(IntervalReading(tenantId: ctx.tenantId, siteId: siteId,
      source: row[5], observedAt: parseUtcText(row[0]), intervalMins: parseInt(row[1]),
      kw: parseFloat(row[2]), kwh: parseFloat(row[3]), quality: qualityFromText(row[4])))
  qualifyReadings(ctx, siteId, windowStart, windowEnd, readings)

proc listAssetsForPlan*(pool: DbPool; ctx: TenantContext; siteId: string): seq[PlanAssetRecord] =
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT id::text, asset_type, COALESCE(capacity_kw, 0)::text,
      COALESCE(capacity_kwh, 0)::text, constraints::text
    FROM assets WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND status = 'active'
  """, ctx.tenantId, siteId):
    result.add(PlanAssetRecord(id: row[0], assetType: row[1], capacityKw: parseFloat(row[2]), capacityKwh: parseFloat(row[3]), constraints: parseJsonOrEmpty(row[4])))

proc captureTenantSiteSnapshot*(pool: DbPool; ctx: TenantContext; siteId: string): JsonNode =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT t.id::text, t.name, t.legal_name, t.full_legal_name, t.display_name,
      t.address::text, t.registration::text, t.contact::text, COALESCE(t.wordmark, ''),
      t.timezone, t.currency, s.id::text, s.name, s.timezone, s.location::text
    FROM tenants t JOIN sites s ON s.tenant_id = t.id
    WHERE t.id = ?::uuid AND s.id = ?::uuid AND t.is_active = true
  """, ctx.tenantId, siteId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "site not found")
  %*{"tenant": {"id": row[0], "name": row[1], "legal_name": row[2],
      "full_legal_name": row[3], "display_name": row[4], "address": parseJsonOrEmpty(row[5]),
      "registration": parseJsonOrEmpty(row[6]), "contact": parseJsonOrEmpty(row[7]),
      "wordmark": row[8], "timezone": row[9], "currency": row[10]},
    "site": {"id": row[11], "name": row[12], "timezone": row[13], "location": parseJsonOrEmpty(row[14])}}

proc persistCurtailmentPlan*(pool: DbPool; ctx: TenantContext; siteId, tariffId, forecastId, confidenceBand, status: string; inputSnapshot, planActions, rejectedActions, savingsEstimate, riskSummary: JsonNode; failureReason: string): CurtailmentPlanRecord =
  let db = pool.openConnection()
  defer: db.close()
  planFromRow(db.getRow(sql"""
    INSERT INTO curtailment_plans (tenant_id, site_id, tariff_id, forecast_id, status,
      confidence_band, input_snapshot, plan_actions, rejected_actions, savings_estimate,
      risk_summary, failure_reason, expires_at)
    VALUES (?::uuid, ?::uuid, ?::uuid, NULLIF(?, '')::uuid, ?, ?, ?::jsonb,
      ?::jsonb, ?::jsonb, ?::jsonb, ?::jsonb, NULLIF(?, ''), now() + interval '60 minutes')
    RETURNING id::text, tenant_id::text, site_id::text, tariff_id::text,
      COALESCE(forecast_id::text, ''), status, confidence_band, input_snapshot::text,
      plan_actions::text, rejected_actions::text, savings_estimate::text, risk_summary::text,
      COALESCE(failure_reason, ''), COALESCE(expires_at::text, '')
  """, ctx.tenantId, siteId, tariffId, forecastId, status, confidenceBand, $inputSnapshot,
    $planActions, $rejectedActions, $savingsEstimate, $riskSummary, failureReason))

proc listCurtailmentPlans*(pool: DbPool; ctx: TenantContext; siteId = ""; status = ""): seq[CurtailmentPlanRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let rows = db.getAllRows(sql"""
    SELECT id::text, tenant_id::text, site_id::text, tariff_id::text,
      COALESCE(forecast_id::text, ''), status, confidence_band, input_snapshot::text,
      plan_actions::text, rejected_actions::text, savings_estimate::text, risk_summary::text,
      COALESCE(failure_reason, ''), COALESCE(expires_at::text, '')
    FROM curtailment_plans WHERE tenant_id = ?::uuid
      AND (NULLIF(?, '')::uuid IS NULL OR site_id = NULLIF(?, '')::uuid)
      AND (NULLIF(?, '') IS NULL OR status = NULLIF(?, ''))
    ORDER BY created_at DESC LIMIT 100
  """, ctx.tenantId, siteId, siteId, status, status)
  for row in rows: result.add(planFromRow(row))

proc getCurtailmentPlanById*(pool: DbPool; ctx: TenantContext; planId: string): Option[CurtailmentPlanRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, tenant_id::text, site_id::text, tariff_id::text,
      COALESCE(forecast_id::text, ''), status, confidence_band, input_snapshot::text,
      plan_actions::text, rejected_actions::text, savings_estimate::text, risk_summary::text,
      COALESCE(failure_reason, ''), COALESCE(expires_at::text, '')
    FROM curtailment_plans WHERE tenant_id = ?::uuid AND id = ?::uuid
  """, ctx.tenantId, planId)
  if row.len == 0 or row[0].len == 0: none(CurtailmentPlanRecord) else: some(planFromRow(row))
