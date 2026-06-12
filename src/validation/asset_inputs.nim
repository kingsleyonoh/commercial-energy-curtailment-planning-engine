import std/[json, strutils]

type
  AssetTelemetryDecision* = object
    required*: bool
    present*: bool
    reason*: string

proc asset_building_load_requires_meter_kw*(): bool = true
proc asset_building_load_requires_battery_soc*(): bool = false
proc asset_building_load_requires_forecast_kw*(): bool = true
proc asset_building_load_requires_comfort_limit*(): bool = true
proc asset_building_load_requires_max_cycles*(): bool = false

proc asset_battery_requires_meter_kw*(): bool = true
proc asset_battery_requires_battery_soc*(): bool = true
proc asset_battery_requires_forecast_kw*(): bool = true
proc asset_battery_requires_comfort_limit*(): bool = false
proc asset_battery_requires_max_cycles*(): bool = true

proc asset_solar_requires_meter_kw*(): bool = true
proc asset_solar_requires_battery_soc*(): bool = false
proc asset_solar_requires_forecast_kw*(): bool = true
proc asset_solar_requires_comfort_limit*(): bool = false
proc asset_solar_requires_max_cycles*(): bool = false

proc asset_flexible_process_requires_meter_kw*(): bool = true
proc asset_flexible_process_requires_battery_soc*(): bool = false
proc asset_flexible_process_requires_forecast_kw*(): bool = true
proc asset_flexible_process_requires_comfort_limit*(): bool = true
proc asset_flexible_process_requires_max_cycles*(): bool = false

proc assetRequiresInput*(assetType, inputName: string): bool =
  case assetType
  of "building_load":
    case inputName
    of "meter_kw": asset_building_load_requires_meter_kw()
    of "battery_soc": asset_building_load_requires_battery_soc()
    of "forecast_kw": asset_building_load_requires_forecast_kw()
    of "comfort_limit": asset_building_load_requires_comfort_limit()
    of "max_cycles": asset_building_load_requires_max_cycles()
    else: false
  of "battery":
    case inputName
    of "meter_kw": asset_battery_requires_meter_kw()
    of "battery_soc": asset_battery_requires_battery_soc()
    of "forecast_kw": asset_battery_requires_forecast_kw()
    of "comfort_limit": asset_battery_requires_comfort_limit()
    of "max_cycles": asset_battery_requires_max_cycles()
    else: false
  of "solar":
    case inputName
    of "meter_kw": asset_solar_requires_meter_kw()
    of "battery_soc": asset_solar_requires_battery_soc()
    of "forecast_kw": asset_solar_requires_forecast_kw()
    of "comfort_limit": asset_solar_requires_comfort_limit()
    of "max_cycles": asset_solar_requires_max_cycles()
    else: false
  of "flexible_process":
    case inputName
    of "meter_kw": asset_flexible_process_requires_meter_kw()
    of "battery_soc": asset_flexible_process_requires_battery_soc()
    of "forecast_kw": asset_flexible_process_requires_forecast_kw()
    of "comfort_limit": asset_flexible_process_requires_comfort_limit()
    of "max_cycles": asset_flexible_process_requires_max_cycles()
    else: false
  else: false

proc hasTelemetry(payload: JsonNode; inputName: string): bool =
  not payload.isNil and payload.kind == JObject and payload.hasKey(inputName) and $payload[inputName] != "null"

proc validateAssetTelemetry*(assetType: string; telemetry: JsonNode): seq[AssetTelemetryDecision] =
  for inputName in ["meter_kw", "battery_soc", "forecast_kw", "comfort_limit", "max_cycles"]:
    let required = assetRequiresInput(assetType, inputName)
    let present = hasTelemetry(telemetry, inputName)
    let reason = if required and not present: assetType & " requires " & inputName else: inputName & " matrix satisfied"
    result.add(AssetTelemetryDecision(required: required, present: present, reason: reason))

proc missingRequiredTelemetry*(assetType: string; telemetry: JsonNode): seq[string] =
  for decision in validateAssetTelemetry(assetType, telemetry):
    if decision.required and not decision.present:
      result.add(decision.reason)

proc matrixSymbol*(assetType, inputName: string): string =
  if assetRequiresInput(assetType, inputName): "✓" else: "✗"
