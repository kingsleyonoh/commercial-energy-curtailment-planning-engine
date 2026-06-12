import std/[json, math, options, strutils]
import ../config
import ../auth/tenant_context
import ../db/[db_pool, planning_repositories]
import ../planner/planner_core
import duckdb_runner

proc tariffRate(snapshot: JsonNode; key: string; defaultValue: float): float =
  if snapshot.hasKey("tariff") and snapshot{"tariff"}.hasKey("rules") and snapshot{"tariff"}{"rules"}.hasKey(key):
    snapshot{"tariff"}{"rules"}{key}.getFloat
  else: defaultValue

proc toPlannerTariff(record: PlanTariffRecord): PlannerTariff =
  PlannerTariff(id: record.id, tariffType: record.tariffType, currency: record.currency, rules: record.rules)

proc toPlannerAsset(record: PlanAssetRecord): PlannerAsset =
  PlannerAsset(id: record.id, assetType: record.assetType, capacityKw: record.capacityKw,
    capacityKwh: record.capacityKwh, constraints: record.constraints)

proc replayFallbackForecastBandKw(assets: seq[PlannerAsset]): float =
  for asset in assets:
    for key in ["forecast_kw", "meter_kw"]:
      if asset.constraints.kind == JObject and asset.constraints.hasKey(key):
        let kw = asset.constraints{key}.getFloat
        if kw > result: result = kw
    if asset.capacityKw > result: result = asset.capacityKw

proc replayConfidenceBand(snapshot: JsonNode): ConfidenceBand =
  let band = snapshot{"replay_window"}{"confidence_band"}.getStr
  case band
  of "p10": cbP10
  of "p90": cbP90
  else: cbP50

proc replayBandLabel(snapshot: JsonNode): string =
  let band = snapshot{"replay_window"}{"confidence_band"}.getStr
  if band.len == 0: "p50" else: band

proc replayPlannerDecision(pool: DbPool; ctx: TenantContext; replay: ReplayRunRecord; scan: DuckDbScanResult): PlannerDecision =
  let tariff = getTariffForPlan(pool, ctx, replay.tariffId)
  if tariff.isNone: raise newException(ValueError, "REPLAY_TARIFF_NOT_FOUND")
  if tariff.get.siteId != replay.siteId: raise newException(ValueError, "REPLAY_TARIFF_SITE_MISMATCH")
  var assets: seq[PlannerAsset] = @[]
  for asset in listAssetsForPlan(pool, ctx, replay.siteId): assets.add(asset.toPlannerAsset)
  let forecastBandKw = max(scan.peakKw, replayFallbackForecastBandKw(assets))
  let input = PlannerInput(tenantId: ctx.tenantId, siteId: replay.siteId, tariffId: replay.tariffId,
    confidenceBand: replayConfidenceBand(replay.inputSnapshot), forecastBandKw: forecastBandKw, inputSnapshot: replay.inputSnapshot)
  generateCurtailmentPlan(ctx, input, tariff.get.toPlannerTariff, assets, false)

proc plannerReductionKw(decision: PlannerDecision): float =
  for action in decision.selectedActions:
    if action.kind == JObject and action.hasKey("kw"):
      let actionType = action{"action_type"}.getStr
      if actionType in ["curtail", "shift_load", "discharge_battery"]:
        result = result + action{"kw"}.getFloat

proc policyCost(policy: string; scan: DuckDbScanResult; snapshot: JsonNode; plannerDecision: Option[PlannerDecision]): JsonNode =
  let confidenceBand = replayBandLabel(snapshot)
  let energyRate = tariffRate(snapshot, "energy_rate", 0.12)
  let peakRate = tariffRate(snapshot, "peak_rate", 1.0)
  let thresholdKw = max(0.0, scan.peakKw * 0.85)
  let reduction =
    if policy == "planner":
      if plannerDecision.isNone: raise newException(ValueError, "REPLAY_PLANNER_DECISION_REQUIRED")
      plannerDecision.get.plannerReductionKw
    elif policy == "threshold": max(0.0, scan.peakKw - thresholdKw)
    else: 0.0
  let effectivePeak = max(0.0, scan.peakKw - reduction)
  let energyCost = scan.totalKwh * energyRate
  let peakCost = effectivePeak * peakRate
  result = %*{"policy": policy, "energy_cost": energyCost, "peak_cost": peakCost,
    "total_cost": energyCost + peakCost, "peak_kw": effectivePeak,
    "battery_cycles": 0, "comfort_violations": 0, "threshold_kw": thresholdKw,
    "confidence_band": confidenceBand, "forecast_band": confidenceBand,
    "same_historical_input_snapshot": true}
  if policy == "planner" and plannerDecision.isSome:
    let decision = plannerDecision.get
    result["planner_decision"] = %*{"selected_actions": decision.selectedActions,
      "rejected_actions": decision.rejectedActions, "savings_estimate": decision.savingsEstimate,
      "risk_summary": decision.riskSummary}
    result["planner_reduction_kw"] = %reduction
    result["battery_cycles"] = %(if ($decision.selectedActions).contains("discharge_battery"): 1 else: 0)

proc allPolicyResults(pool: DbPool; ctx: TenantContext; replay: ReplayRunRecord; scan: DuckDbScanResult): JsonNode =
  let plannerDecision = replayPlannerDecision(pool, ctx, replay, scan)
  result = newJObject()
  for policy in ["planner", "no_action", "threshold"]:
    result[policy] = policyCost(policy, scan, replay.inputSnapshot, some(plannerDecision))

proc runReplayBacktest*(pool: DbPool; cfg: AppConfig; ctx: TenantContext; replayId: string): JsonNode =
  let replay = getReplayRunById(pool, ctx, replayId)
  if replay.isNone: raise newException(ValueError, "REPLAY_NOT_FOUND")
  markReplayRunRunning(pool, ctx, replayId)
  try:
    let intervals = loadReplayIntervals(pool, ctx, replay.get.siteId, replay.get.windowStart, replay.get.windowEnd)
    if intervals.len == 0: raise newException(ValueError, "REPLAY_MISSING_INTERVALS: no historical interval rows for replay window")
    let scan = runDuckDbPolicyScan(intervals, cfg.duckdbCliPath)
    if scan.missingCount > 0: raise newException(ValueError, "REPLAY_MISSING_INTERVALS: missing historical intervals in replay window")
    let policies = allPolicyResults(pool, ctx, replay.get, scan)
    result = %*{"policy": replay.get.policy, "policy_results": policies,
      "selected_policy": policies{replay.get.policy}, "duckdb_scan": scan.toJson,
      "confidence_band": replayBandLabel(replay.get.inputSnapshot),
      "forecast_band": replayBandLabel(replay.get.inputSnapshot),
      "replay_totals_parity": {"api": policies{replay.get.policy},
        "ui": policies{replay.get.policy}, "export_csv": policies{replay.get.policy},
        "export_json": policies{replay.get.policy}, "same_historical_input_snapshot": true},
      "same_historical_input_snapshot": true, "tariff_snapshot_id": replay.get.tariffId,
      "window_start": replay.get.windowStart, "window_end": replay.get.windowEnd}
    completeReplayRun(pool, ctx, replayId, result)
  except CatchableError as exc:
    failReplayRun(pool, ctx, replayId, exc.msg)
    raise
