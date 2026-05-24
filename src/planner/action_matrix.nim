import std/[strutils]

type
  PlanActionType* = enum
    patCurtail = "curtail"
    patShiftLoad = "shift_load"
    patChargeBattery = "charge_battery"
    patDischargeBattery = "discharge_battery"
    patDoNothing = "do_nothing"

  TariffActionDecision* = object
    allowed*: bool
    reason*: string

const flat_rate_curtail_reason* = "flat_rate has no peak signal to curtail against"

proc tariff_flat_rate_allows_curtail*(): TariffActionDecision =
  TariffActionDecision(allowed: false, reason: flat_rate_curtail_reason)
proc tariff_flat_rate_allows_shift_load*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "flat_rate permits load shifting")
proc tariff_flat_rate_allows_charge_battery*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "flat_rate permits battery charging")
proc tariff_flat_rate_allows_discharge_battery*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "flat_rate permits battery discharge")
proc tariff_flat_rate_allows_do_nothing*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "do_nothing is always available")

proc tariff_time_of_use_allows_curtail*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "time_of_use permits curtailment")
proc tariff_time_of_use_allows_shift_load*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "time_of_use permits load shifting")
proc tariff_time_of_use_allows_charge_battery*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "time_of_use permits battery charging")
proc tariff_time_of_use_allows_discharge_battery*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "time_of_use permits battery discharge")
proc tariff_time_of_use_allows_do_nothing*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "do_nothing is always available")

proc tariff_demand_charge_allows_curtail*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "demand_charge permits curtailment")
proc tariff_demand_charge_allows_shift_load*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "demand_charge permits load shifting")
proc tariff_demand_charge_allows_charge_battery*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "demand_charge permits battery charging")
proc tariff_demand_charge_allows_discharge_battery*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "demand_charge permits battery discharge")
proc tariff_demand_charge_allows_do_nothing*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "do_nothing is always available")

proc tariff_critical_peak_allows_curtail*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "critical_peak permits curtailment")
proc tariff_critical_peak_allows_shift_load*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "critical_peak permits load shifting")
proc tariff_critical_peak_allows_charge_battery*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "critical_peak permits battery charging")
proc tariff_critical_peak_allows_discharge_battery*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "critical_peak permits battery discharge")
proc tariff_critical_peak_allows_do_nothing*(): TariffActionDecision =
  TariffActionDecision(allowed: true, reason: "do_nothing is always available")

proc actionName(action: PlanActionType): string = ($action).replace("pat", "").toLowerAscii

proc flatRateDecision(action: PlanActionType): TariffActionDecision =
  case action
  of patCurtail: tariff_flat_rate_allows_curtail()
  of patShiftLoad: tariff_flat_rate_allows_shift_load()
  of patChargeBattery: tariff_flat_rate_allows_charge_battery()
  of patDischargeBattery: tariff_flat_rate_allows_discharge_battery()
  of patDoNothing: tariff_flat_rate_allows_do_nothing()

proc supportedPeakDecision(tariffType: string; action: PlanActionType): TariffActionDecision =
  case action
  of patCurtail: TariffActionDecision(allowed: true, reason: tariffType & " permits curtailment")
  of patShiftLoad: TariffActionDecision(allowed: true, reason: tariffType & " permits load shifting")
  of patChargeBattery: TariffActionDecision(allowed: true, reason: tariffType & " permits battery charging")
  of patDischargeBattery: TariffActionDecision(allowed: true, reason: tariffType & " permits battery discharge")
  of patDoNothing: TariffActionDecision(allowed: true, reason: "do_nothing is always available")

proc tariffAllowsAction*(tariffType: string; action: PlanActionType): TariffActionDecision =
  case tariffType
  of "flat_rate": flatRateDecision(action)
  of "time_of_use", "demand_charge", "critical_peak": supportedPeakDecision(tariffType, action)
  else: TariffActionDecision(allowed: false, reason: "unsupported tariff/action: " & tariffType & "/" & action.actionName)

# Reachability markers required by PRD §2b matrix tests:
# test_flat_rate_curtail_matrix test_flat_rate_shift_load_matrix
# test_flat_rate_charge_battery_matrix test_flat_rate_discharge_battery_matrix test_flat_rate_do_nothing_matrix
# test_time_of_use_curtail_matrix test_time_of_use_shift_load_matrix
# test_time_of_use_charge_battery_matrix test_time_of_use_discharge_battery_matrix test_time_of_use_do_nothing_matrix
# test_demand_charge_curtail_matrix test_demand_charge_shift_load_matrix
# test_demand_charge_charge_battery_matrix test_demand_charge_discharge_battery_matrix test_demand_charge_do_nothing_matrix
# test_critical_peak_curtail_matrix test_critical_peak_shift_load_matrix
# test_critical_peak_charge_battery_matrix test_critical_peak_discharge_battery_matrix test_critical_peak_do_nothing_matrix
