import std/[json]
import ../auth/tenant_context

type
  ConfidenceBand* = enum
    cbP10 = "p10", cbP50 = "p50", cbP90 = "p90"

  PlanActionType* = enum
    patCurtail = "curtail"
    patShiftLoad = "shift_load"
    patChargeBattery = "charge_battery"
    patDischargeBattery = "discharge_battery"
    patDoNothing = "do_nothing"

  PlannerInput* = object
    tenantId*: string
    siteId*: string
    tariffId*: string
    confidenceBand*: ConfidenceBand
    inputSnapshot*: JsonNode

  PlannerDecision* = object
    selectedActions*: JsonNode
    rejectedActions*: JsonNode
    riskSummary*: JsonNode

proc validateInput*(ctx: TenantContext; input: PlannerInput) =
  if input.tenantId != ctx.tenantId:
    raise newException(ValueError, "planner input tenant must match tenant context")
  if input.siteId.len == 0 or input.tariffId.len == 0:
    raise newException(ValueError, "site_id and tariff_id are required")
  if input.inputSnapshot.isNil:
    raise newException(ValueError, "input snapshot is required for replayable planning")

proc buildNoActionDecision*(ctx: TenantContext; input: PlannerInput): PlannerDecision =
  validateInput(ctx, input)
  PlannerDecision(
    selectedActions: %*[{"action_type": "do_nothing", "reason": "foundation fallback only"}],
    rejectedActions: newJArray(),
    riskSummary: %*{"confidence_band": $input.confidenceBand, "foundation_mode": true}
  )
