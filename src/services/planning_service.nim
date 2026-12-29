import std/[json, math, options, strutils, times]
import ../auth/tenant_context
import ../config
import ../db/[db_pool, planning_repositories]
import ../forecast/forecast_builder
import ../planner/planner_core

proc validateForecastRequest*(ctx: TenantContext; body: JsonNode) =
  if ctx.tenantId.len == 0: raise newException(ValueError, "tenant context is required")
  if body.isNil or body{"site_id"}.getStr.len == 0:
    raise newException(ValueError, "site_id is required")
  if body{"window_start"}.getStr.len == 0 or body{"window_end"}.getStr.len == 0:
    raise newException(ValueError, "window_start and window_end are required")

proc forecastBelongsToTenant*(ctx: TenantContext; snapshot: JsonNode): bool =
  snapshot.hasKey("tenant_id") and snapshot{"tenant_id"}.getStr == ctx.tenantId

proc forecastJson(record: ForecastRecord): JsonNode =
  %*{"id": record.id, "tenant_id": record.tenantId, "site_id": record.siteId,
    "forecast_at": record.forecastAt, "window_start": record.windowStart,
    "window_end": record.windowEnd, "p10": record.p10, "p50": record.p50,
    "p90": record.p90, "input_snapshot": record.inputSnapshot,
    "status": record.status, "failure_reason": record.failureReason}

proc planJson(record: CurtailmentPlanRecord): JsonNode =
  %*{"id": record.id, "tenant_id": record.tenantId, "site_id": record.siteId,
    "tariff_id": record.tariffId, "forecast_id": record.forecastId,
    "status": record.status, "confidence_band": record.confidenceBand,
    "input_snapshot": record.inputSnapshot, "plan_actions": record.planActions,
    "rejected_actions": record.rejectedActions, "savings_estimate": record.savingsEstimate,
    "risk_summary": record.riskSummary, "failure_reason": record.failureReason,
    "expires_at": record.expiresAt}

const staleForecastFailureReason* = "stale forecast cannot be used for a new plan without explicit override"

proc planStatusForDecision*(decision: PlannerDecision; stale: bool): (string, string) =
  if stale: ("failed", staleForecastFailureReason)
  elif decision.selectedActions.len > 0: ("ready", "")
  else: ("failed", "no feasible planner action")

proc parseUtc(value: string): DateTime =
  parse(value.strip, "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())

proc parseDbUtc*(value: string): DateTime =
  let text = value.strip
  if text.contains("T") and text.endsWith("Z"):
    return parseUtc(text)
  for pattern in ["yyyy-MM-dd HH:mm:sszzz", "yyyy-MM-dd HH:mm:ss'.'fffzzz"]:
    try:
      return parse(text, pattern, utc())
    except ValueError:
      discard
  raise newException(ValueError, "timestamp must be UTC ISO or PostgreSQL timestamptz text")

proc formatUtc(value: DateTime): string =
  value.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc ensureForecastMatchesPlanSite*(siteId: string; forecastSnapshot: JsonNode) =
  if forecastSnapshot.hasKey("site_id") and forecastSnapshot{"site_id"}.getStr != siteId:
    raise newException(ValueError, "forecast site_id does not match plan site_id")

const MaxAccumulateDepth = 16

proc accumulatePeak(node: JsonNode; peak: var float; depth = 0) =
  if node.isNil or depth > MaxAccumulateDepth: return
  case node.kind
  of JArray:
    for child in node: accumulatePeak(child, peak, depth + 1)
  of JObject:
    for key in ["peak_kw", "kw", "forecast_band_kw", "p90_kw", "p50_kw", "p10_kw"]:
      if node.hasKey(key) and node{key}.kind in {JFloat, JInt}:
        let kw = node{key}.getFloat
        if kw.classify notin {fcNaN, fcInf, fcNegInf} and kw > peak: peak = kw
    if node.hasKey("points"): accumulatePeak(node{"points"}, peak, depth + 1)
    if node.hasKey("series"): accumulatePeak(node{"series"}, peak, depth + 1)
    if node.hasKey("values"): accumulatePeak(node{"values"}, peak, depth + 1)
  of JFloat, JInt:
    let kw = node.getFloat
    if kw.classify notin {fcNaN, fcInf, fcNegInf} and kw > peak: peak = kw
  else:
    discard

proc selectedBandPeak*(forecastSnapshot: JsonNode; band: ConfidenceBand): float =
  let bandKey = $band
  if forecastSnapshot.isNil or forecastSnapshot.kind != JObject or not forecastSnapshot.hasKey(bandKey): return 0
  accumulatePeak(forecastSnapshot{bandKey}, result)

proc fallbackForecastBandKw*(assets: seq[PlannerAsset]): float =
  ## If a sparse/shifted history window yields zero-valued forecast bands, keep
  ## operator-facing driver evidence meaningful by falling back to tenant asset
  ## telemetry used by the feasibility checks rather than displaying 0 kW.
  for asset in assets:
    for key in ["forecast_kw", "meter_kw"]:
      if asset.constraints.kind == JObject and asset.constraints.hasKey(key):
        let kw = asset.constraints{key}.getFloat
        if kw > result: result = kw
    if asset.capacityKw > result: result = asset.capacityKw

proc createForecast*(pool: DbPool; ctx: TenantContext; cfg: AppConfig; body: JsonNode): JsonNode =
  validateForecastRequest(ctx, body)
  let siteId = body{"site_id"}.getStr
  let windowStart = body{"window_start"}.getStr
  let windowEnd = body{"window_end"}.getStr
  let forecastStart = parseUtc(windowStart)
  let forecastEnd = parseUtc(windowEnd)
  if forecastEnd <= forecastStart:
    raise newException(ValueError, "window_end must be after window_start")
  let intervalMins = max(1, cfg.planner.intervalMins)
  let expectedSteps = ((forecastEnd - forecastStart).inMinutes + intervalMins - 1) div intervalMins
  if expectedSteps > MaxForecastIntervals:
    raise newException(ValueError, "forecast horizon exceeds maximum allowed intervals")
  let historyDays = min(max(1, cfg.planner.forecastPreferredHistoryDays), 366)
  let historyStart = forecastStart - initDuration(days = historyDays)
  let window = loadQualifiedIntervalWindow(pool, ctx, siteId, historyStart, forecastStart)
  let bands = buildForecast(ctx, window, forecastStart, forecastEnd, intervalMins)
  let status = if confidenceBandCorrect(bands): bands.status else: "failed"
  let failureReason = if status == "ready": "" else: bands.failureReason
  let record = persistForecast(pool, ctx, siteId, windowStart, windowEnd,
    bands.p10, bands.p50, bands.p90, bands.inputSnapshot, status, failureReason)
  forecastJson(record)

proc getForecast*(pool: DbPool; ctx: TenantContext; forecastId: string): JsonNode =
  let record = getForecastById(pool, ctx, forecastId)
  if record.isNone: raise newException(ValueError, "forecast not found")
  forecastJson(record.get)

proc bandFromBody(body: JsonNode): ConfidenceBand =
  let token = body{"confidence_band"}.getStr
  case token
  of "", "p50": cbP50
  of "p10": cbP10
  of "p90": cbP90
  else: raise newException(ValueError, "confidence_band must be one of p10, p50, p90")

proc toPlannerTariff(record: PlanTariffRecord): PlannerTariff =
  PlannerTariff(id: record.id, tariffType: record.tariffType, currency: record.currency, rules: record.rules)

proc toPlannerAsset(record: PlanAssetRecord): PlannerAsset =
  PlannerAsset(id: record.id, assetType: record.assetType, capacityKw: record.capacityKw,
    capacityKwh: record.capacityKwh, constraints: record.constraints)

proc createPlan*(pool: DbPool; ctx: TenantContext; cfg: AppConfig; body: JsonNode): JsonNode =
  if body.isNil or body{"site_id"}.getStr.len == 0:
    raise newException(ValueError, "site_id is required")
  let siteId = body{"site_id"}.getStr
  let tariff = if body{"tariff_id"}.getStr.len > 0: getTariffForPlan(pool, ctx, body{"tariff_id"}.getStr) else: findActiveTariffForPlan(pool, ctx, siteId)
  if tariff.isNone: raise newException(ValueError, "active tariff not found")
  if tariff.get.siteId != siteId: raise newException(ValueError, "tariff site_id does not match plan site_id")
  let snapshot = captureTenantSiteSnapshot(pool, ctx, siteId)
  var forecastSnapshot = newJObject()
  var stale = false
  if body{"forecast_id"}.getStr.len > 0:
    let forecast = getForecastById(pool, ctx, body{"forecast_id"}.getStr)
    if forecast.isNone: raise newException(ValueError, "forecast not found")
    forecastSnapshot = forecastJson(forecast.get)
    if forecast.get.siteId != siteId: raise newException(ValueError, "forecast site_id does not match plan site_id")
    ensureForecastMatchesPlanSite(siteId, forecastSnapshot)
    if forecast.get.status != "ready": stale = true
    if forecast.get.forecastAt.len > 0 and tariff.get.updatedAt.len > 0:
      stale = stale or isForecastStale(parseDbUtc(forecast.get.forecastAt), parseDbUtc(tariff.get.updatedAt), now().utc)
  snapshot["forecast"] = forecastSnapshot
  snapshot["tariff"] = %*{"id": tariff.get.id, "tariff_type": tariff.get.tariffType, "rules": tariff.get.rules}
  let band = bandFromBody(body)
  var assets: seq[PlannerAsset] = @[]
  for asset in listAssetsForPlan(pool, ctx, siteId): assets.add(asset.toPlannerAsset)
  let forecastBandKw = max(selectedBandPeak(forecastSnapshot, band), fallbackForecastBandKw(assets))
  let input = PlannerInput(tenantId: ctx.tenantId, siteId: siteId, tariffId: tariff.get.id,
    confidenceBand: band, forecastBandKw: forecastBandKw, inputSnapshot: snapshot)
  let decision = generateCurtailmentPlan(ctx, input, tariff.get.toPlannerTariff, assets, stale)
  let planStatus = planStatusForDecision(decision, stale)
  let record = persistCurtailmentPlan(pool, ctx, siteId, tariff.get.id, body{"forecast_id"}.getStr,
    $band, planStatus[0], snapshot, decision.selectedActions, decision.rejectedActions,
    decision.savingsEstimate, decision.riskSummary, planStatus[1])
  planJson(record)

proc listPlans*(pool: DbPool; ctx: TenantContext; siteId = ""; status = ""): JsonNode =
  result = newJArray()
  for record in listCurtailmentPlans(pool, ctx, siteId, status): result.add(planJson(record))

proc getPlan*(pool: DbPool; ctx: TenantContext; planId: string): JsonNode =
  let record = getCurtailmentPlanById(pool, ctx, planId)
  if record.isNone: raise newException(ValueError, "plan not found")
  planJson(record.get)
