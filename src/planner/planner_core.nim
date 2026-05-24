import std/[json, strutils]
import ../auth/tenant_context
import ../validation/asset_inputs
import action_matrix

type
  ConfidenceBand* = enum
    cbP10 = "p10", cbP50 = "p50", cbP90 = "p90"

  PlannerInput* = object
    tenantId*: string
    siteId*: string
    tariffId*: string
    confidenceBand*: ConfidenceBand
    forecastBandKw*: float
    inputSnapshot*: JsonNode

  PlannerAsset* = object
    id*: string
    assetType*: string
    capacityKw*: float
    capacityKwh*: float
    constraints*: JsonNode

  PlannerTariff* = object
    id*: string
    tariffType*: string
    currency*: string
    rules*: JsonNode

  PlannerDecision* = object
    selectedActions*: JsonNode
    rejectedActions*: JsonNode
    savingsEstimate*: JsonNode
    riskSummary*: JsonNode

proc validateInput*(ctx: TenantContext; input: PlannerInput) =
  if input.tenantId != ctx.tenantId:
    raise newException(ValueError, "planner input tenant must match tenant context")
  if input.siteId.len == 0 or input.tariffId.len == 0:
    raise newException(ValueError, "site_id and tariff_id are required")
  if input.inputSnapshot.isNil:
    raise newException(ValueError, "input snapshot is required for replayable planning")
  if input.forecastBandKw < 0:
    raise newException(ValueError, "forecast band kW cannot be negative")

proc bandName(band: ConfidenceBand): string = $band

proc reject(rejections: JsonNode; actionType, code, reason: string; binding = true) =
  rejections.add(%*{"action_type": actionType, "code": code, "reason": reason, "binding_constraint": binding})

proc rejectMissingAssetTelemetry(asset: PlannerAsset; rejections: JsonNode): bool =
  let missing = missingRequiredTelemetry(asset.assetType, asset.constraints)
  for reason in missing:
    rejections.reject("all", "ASSET_TELEMETRY_INVALID", reason)
  missing.len > 0

proc batteryFeasible(asset: PlannerAsset; rejections: JsonNode): bool =
  let soc = asset.constraints{"battery_soc"}.getFloat
  let minSoc = if asset.constraints.hasKey("min_soc"): asset.constraints{"min_soc"}.getFloat else: 20
  let maxCycles = if asset.constraints.hasKey("max_cycles"): asset.constraints{"max_cycles"}.getFloat else: 1
  let cyclesUsed = if asset.constraints.hasKey("cycles_used"): asset.constraints{"cycles_used"}.getFloat else: 0
  result = true
  if soc <= minSoc:
    rejections.reject("discharge_battery", "battery_soc_limit", "battery discharge would exceed minimum SOC")
    result = false
  if cyclesUsed >= maxCycles:
    rejections.reject("discharge_battery", "battery_cycle_limit", "battery cycle limit already reached")
    result = false

proc batteryChargeFeasible(asset: PlannerAsset; rejections: JsonNode): bool =
  let soc = asset.constraints{"battery_soc"}.getFloat
  let maxSoc = if asset.constraints.hasKey("max_soc"): asset.constraints{"max_soc"}.getFloat else: 95
  if soc >= maxSoc:
    rejections.reject("charge_battery", "battery_soc_limit", "battery charge would exceed maximum SOC")
    return false
  true

proc comfortFeasible(asset: PlannerAsset; rejections: JsonNode; actionType = "curtail"): bool =
  if asset.constraints.hasKey("comfort_limit") and asset.constraints{"comfort_limit"}.getFloat <= 0:
    rejections.reject(actionType, "comfort_limit", actionType & " would violate comfort limit")
    return false
  true

proc actionAllowed(tariffType: string; action: PlanActionType): (bool, string) =
  let decision = tariffAllowsAction(tariffType, action)
  (decision.allowed, decision.reason)

proc tariffRate(tariff: PlannerTariff): float =
  if tariff.rules.hasKey("peak_rate"): tariff.rules{"peak_rate"}.getFloat else: 1.0

proc addStaleAndTariffRejections(tariff: PlannerTariff; staleForecast: bool; rejected, binding: JsonNode): bool =
  if staleForecast:
    rejected.reject("all", "stale_forecast", "stale forecast cannot be used for a new plan without explicit override")
    binding.add(%"stale_forecast")
  var curtailAllowed = true
  for action in [patCurtail, patShiftLoad, patChargeBattery, patDischargeBattery, patDoNothing]:
    let allowed = actionAllowed(tariff.tariffType, action)
    if action == patCurtail: curtailAllowed = allowed[0]
    if not allowed[0]:
      rejected.reject($action, "tariff_matrix_rejected", allowed[1])
      binding.add(%"tariff_matrix_rejected")
  curtailAllowed

proc addBatteryAction(asset: PlannerAsset; input: PlannerInput; tariff: PlannerTariff; staleForecast: bool; selected, rejected: JsonNode; savings: var float) =
  if actionAllowed(tariff.tariffType, patDischargeBattery)[0] and asset.batteryFeasible(rejected) and not staleForecast:
    let assetLimitKw = if asset.capacityKw > 0: asset.capacityKw else: 10
    let bandDemandKw = if input.forecastBandKw > 0: input.forecastBandKw else: assetLimitKw
    let kw = min(assetLimitKw, max(0.0, bandDemandKw))
    selected.add(%*{"action_type": "discharge_battery", "asset_id": asset.id,
      "kw": kw, "confidence_band": input.confidenceBand.bandName,
      "forecast_band_kw": input.forecastBandKw,
      "reason": "reduces selected forecast-band peak usage within SOC and cycle constraints"})
    savings = savings + kw * tariff.tariffRate

proc addChargeBatteryAction(asset: PlannerAsset; input: PlannerInput; tariff: PlannerTariff; staleForecast: bool; selected, rejected: JsonNode; savings: var float) =
  if actionAllowed(tariff.tariffType, patChargeBattery)[0] and asset.batteryChargeFeasible(rejected) and not staleForecast:
    let assetLimitKw = if asset.capacityKw > 0: asset.capacityKw else: 10
    let bandDemandKw = if input.forecastBandKw > 0: input.forecastBandKw else: assetLimitKw
    let kw = min(assetLimitKw, max(0.0, bandDemandKw * 0.25))
    selected.add(%*{"action_type": "charge_battery", "asset_id": asset.id,
      "kw": kw, "confidence_band": input.confidenceBand.bandName,
      "forecast_band_kw": input.forecastBandKw,
      "reason": "charges available battery capacity for later peak reduction within SOC limits"})
    savings = savings + kw * tariff.tariffRate * 0.25

proc addCurtailAction(asset: PlannerAsset; input: PlannerInput; tariff: PlannerTariff; curtailAllowed, staleForecast: bool; selected, rejected: JsonNode; savings: var float) =
  if curtailAllowed and asset.comfortFeasible(rejected, "curtail") and not staleForecast:
    let loadBasisKw = if input.forecastBandKw > 0: input.forecastBandKw elif asset.capacityKw > 0: asset.capacityKw else: 50
    let assetLimitKw = if asset.capacityKw > 0: asset.capacityKw * 0.10 else: loadBasisKw * 0.10
    let kw = min(assetLimitKw, max(0.0, loadBasisKw * 0.10))
    selected.add(%*{"action_type": "curtail", "asset_id": asset.id,
      "kw": kw, "confidence_band": input.confidenceBand.bandName,
      "forecast_band_kw": input.forecastBandKw,
      "reason": "curtailment is within comfort constraint for the selected forecast band"})
    savings = savings + kw * tariff.tariffRate

proc addShiftLoadAction(asset: PlannerAsset; input: PlannerInput; tariff: PlannerTariff; staleForecast: bool; selected, rejected: JsonNode; savings: var float) =
  if actionAllowed(tariff.tariffType, patShiftLoad)[0] and asset.comfortFeasible(rejected, "shift_load") and not staleForecast:
    let loadBasisKw = if input.forecastBandKw > 0: input.forecastBandKw elif asset.capacityKw > 0: asset.capacityKw else: 50
    let assetLimitKw = if asset.capacityKw > 0: asset.capacityKw * 0.05 else: loadBasisKw * 0.05
    let kw = min(assetLimitKw, max(0.0, loadBasisKw * 0.05))
    selected.add(%*{"action_type": "shift_load", "asset_id": asset.id,
      "kw": kw, "confidence_band": input.confidenceBand.bandName,
      "forecast_band_kw": input.forecastBandKw,
      "reason": "shifts flexible demand away from selected forecast-band peak"})
    savings = savings + kw * tariff.tariffRate * 0.50

proc addBindingRejections(rejected, binding: JsonNode) =
  for item in rejected:
    if item{"binding_constraint"}.getBool: binding.add(%item{"code"}.getStr)

proc makeDecision(input: PlannerInput; tariff: PlannerTariff; selected, rejected, binding: JsonNode; selectedSavings: float): PlannerDecision =
  PlannerDecision(selectedActions: selected, rejectedActions: rejected,
    savingsEstimate: %*{"expected_savings": selectedSavings, "currency": tariff.currency,
      "confidence_band": input.confidenceBand.bandName, "forecast_band_kw": input.forecastBandKw},
    riskSummary: %*{"confidence_band": input.confidenceBand.bandName,
      "forecast_band_kw": input.forecastBandKw,
      "binding_constraints": binding, "comfort_risk": if selectedSavings > 0: "low" else: "none",
      "battery_cycle_impact": if ($selected).contains("discharge_battery"): "one_cycle_or_less" else: "none"})

proc generateCurtailmentPlan*(ctx: TenantContext; input: PlannerInput; tariff: PlannerTariff; assets: seq[PlannerAsset]; staleForecast: bool): PlannerDecision =
  ## physical feasibility before economics: tariff/action, comfort, battery SOC,
  ## and cycle constraints reject invalid actions before expected savings are scored.
  validateInput(ctx, input)
  var selected = newJArray()
  var rejected = newJArray()
  var binding = newJArray()
  let curtailAllowed = addStaleAndTariffRejections(tariff, staleForecast, rejected, binding)
  var selectedSavings = 0.0
  for asset in assets:
    if asset.rejectMissingAssetTelemetry(rejected):
      continue
    if asset.assetType == "battery":
      addBatteryAction(asset, input, tariff, staleForecast, selected, rejected, selectedSavings)
      addChargeBatteryAction(asset, input, tariff, staleForecast, selected, rejected, selectedSavings)
    elif asset.assetType in ["building_load", "flexible_process"]:
      addCurtailAction(asset, input, tariff, curtailAllowed, staleForecast, selected, rejected, selectedSavings)
      addShiftLoadAction(asset, input, tariff, staleForecast, selected, rejected, selectedSavings)
  if selected.len == 0 and not staleForecast:
    selected.add(%*{"action_type": "do_nothing", "reason": "no feasible savings-positive action after physical constraints"})
  addBindingRejections(rejected, binding)
  makeDecision(input, tariff, selected, rejected, binding, selectedSavings)

proc buildNoActionDecision*(ctx: TenantContext; input: PlannerInput): PlannerDecision =
  validateInput(ctx, input)
  PlannerDecision(
    selectedActions: %*[{"action_type": "do_nothing", "reason": "foundation fallback only"}],
    rejectedActions: newJArray(),
    savingsEstimate: %*{"expected_savings": 0, "forecast_band_kw": input.forecastBandKw},
    riskSummary: %*{"confidence_band": $input.confidenceBand, "forecast_band_kw": input.forecastBandKw, "foundation_mode": true}
  )
