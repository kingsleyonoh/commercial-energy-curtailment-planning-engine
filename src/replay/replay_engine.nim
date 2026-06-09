import std/[json, math, options]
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

proc replayPlannerDecision(pool: DbPool; ctx: TenantContext; replay: ReplayRunRecord; scan: DuckDbScanResult): PlannerDecision =
  let tariff = getTariffForPlan(pool, ctx, replay.tariffId)
  if tariff.isNone: raise newException(ValueError, "REPLAY_TARIFF_NOT_FOUND")
  if tariff.get.siteId != replay.siteId: raise newException(ValueError, "REPLAY_TARIFF_SITE_MISMATCH")
  var assets: seq[PlannerAsset] = @[]
  for asset in listAssetsForPlan(pool, ctx, replay.siteId): assets.add(asset.toPlannerAsset)
  let input = PlannerInput(tenantId: ctx.tenantId, siteId: replay.siteId, tariffId: replay.tariffId,
    confidenceBand: cbP50, forecastBandKw: scan.peakKw, inputSnapshot: replay.inputSnapshot)
  generateCurtailmentPlan(ctx, input, tariff.get.toPlannerTariff, assets, false)

proc plannerReductionKw(decision: PlannerDecision): float =
  for action in decision.selectedActions:
    if action.kind == JObject and action.hasKey("kw"):
      let actionType = action{"action_type"}.getStr
      if actionType in ["curtail", "shift_load", "discharge_battery"]:
        result = result + action{"kw"}.getFloat

proc policyCost(policy: string; scan: DuckDbScanResult; snapshot: JsonNode; plannerDecision: Option[PlannerDecision]): JsonNode =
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
    if intervals.len == 0: raise newException(ValueError, "REPLAY_MISSING_HISTORICAL_INTERVALS")
    let scan = runDuckDbPolicyScan(intervals, cfg.duckdbCliPath)
    if scan.missingCount > 0: raise newException(ValueError, "REPLAY_MISSING_HISTORICAL_INTERVALS")
    let policies = allPolicyResults(pool, ctx, replay.get, scan)
    result = %*{"policy": replay.get.policy, "policy_results": policies,
      "selected_policy": policies{replay.get.policy}, "duckdb_scan": scan.toJson,
      "same_historical_input_snapshot": true, "tariff_snapshot_id": replay.get.tariffId,
      "window_start": replay.get.windowStart, "window_end": replay.get.windowEnd}
    completeReplayRun(pool, ctx, replayId, result)
  except CatchableError as exc:
    failReplayRun(pool, ctx, replayId, exc.msg)
    raise
