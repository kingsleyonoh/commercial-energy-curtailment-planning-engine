import std/[json, strutils, times, unittest]
import ../../src/auth/tenant_context
import ../../src/planner/[action_matrix, planner_core]
import ../../src/validation/asset_inputs
import ../../src/timeseries/time_series_loader
import ../../src/forecast/forecast_builder

suite "batch 008 coverage matrices and forecast correctness":
  test "test_flat_rate_curtail_matrix":
    let decision = tariff_flat_rate_allows_curtail()
    check decision.allowed == false
    check decision.reason == flat_rate_curtail_reason

  test "test_flat_rate_shift_load_matrix": check tariff_flat_rate_allows_shift_load().allowed
  test "test_flat_rate_charge_battery_matrix": check tariff_flat_rate_allows_charge_battery().allowed
  test "test_flat_rate_discharge_battery_matrix": check tariff_flat_rate_allows_discharge_battery().allowed
  test "test_flat_rate_do_nothing_matrix": check tariff_flat_rate_allows_do_nothing().allowed
  test "test_time_of_use_curtail_matrix": check tariff_time_of_use_allows_curtail().allowed
  test "test_time_of_use_shift_load_matrix": check tariff_time_of_use_allows_shift_load().allowed
  test "test_time_of_use_charge_battery_matrix": check tariff_time_of_use_allows_charge_battery().allowed
  test "test_time_of_use_discharge_battery_matrix": check tariff_time_of_use_allows_discharge_battery().allowed
  test "test_time_of_use_do_nothing_matrix": check tariff_time_of_use_allows_do_nothing().allowed
  test "test_demand_charge_curtail_matrix": check tariff_demand_charge_allows_curtail().allowed
  test "test_demand_charge_shift_load_matrix": check tariff_demand_charge_allows_shift_load().allowed
  test "test_demand_charge_charge_battery_matrix": check tariff_demand_charge_allows_charge_battery().allowed
  test "test_demand_charge_discharge_battery_matrix": check tariff_demand_charge_allows_discharge_battery().allowed
  test "test_demand_charge_do_nothing_matrix": check tariff_demand_charge_allows_do_nothing().allowed
  test "test_critical_peak_curtail_matrix": check tariff_critical_peak_allows_curtail().allowed
  test "test_critical_peak_shift_load_matrix": check tariff_critical_peak_allows_shift_load().allowed
  test "test_critical_peak_charge_battery_matrix": check tariff_critical_peak_allows_charge_battery().allowed
  test "test_critical_peak_discharge_battery_matrix": check tariff_critical_peak_allows_discharge_battery().allowed
  test "test_critical_peak_do_nothing_matrix": check tariff_critical_peak_allows_do_nothing().allowed

  test "test_asset_building_load_meter_kw_matrix":
    check asset_building_load_requires_meter_kw()
    check missingRequiredTelemetry("building_load", %*{"forecast_kw": 1, "comfort_limit": 1}).join(";").contains("meter_kw")

  test "test_asset_building_load_battery_soc_matrix":
    check asset_building_load_requires_battery_soc() == false
    check missingRequiredTelemetry("building_load", %*{"meter_kw": 1, "forecast_kw": 1, "comfort_limit": 1}).join(";").contains("battery_soc") == false

  test "test_asset_building_load_forecast_kw_matrix":
    check asset_building_load_requires_forecast_kw()
    check missingRequiredTelemetry("building_load", %*{"meter_kw": 1, "comfort_limit": 1}).join(";").contains("forecast_kw")

  test "test_asset_building_load_comfort_limit_matrix":
    check asset_building_load_requires_comfort_limit()
    check missingRequiredTelemetry("building_load", %*{"meter_kw": 1, "forecast_kw": 1}).join(";").contains("comfort_limit")

  test "test_asset_building_load_max_cycles_matrix":
    check asset_building_load_requires_max_cycles() == false
    check missingRequiredTelemetry("building_load", %*{"meter_kw": 1, "forecast_kw": 1, "comfort_limit": 1}).join(";").contains("max_cycles") == false

  test "test_asset_battery_meter_kw_matrix":
    check asset_battery_requires_meter_kw()
    check missingRequiredTelemetry("battery", %*{"battery_soc": 1, "forecast_kw": 1, "max_cycles": 1}).join(";").contains("meter_kw")

  test "test_asset_battery_battery_soc_matrix":
    check asset_battery_requires_battery_soc()
    check missingRequiredTelemetry("battery", %*{"meter_kw": 1, "forecast_kw": 1, "max_cycles": 1}).join(";").contains("battery_soc")

  test "test_asset_battery_forecast_kw_matrix":
    check asset_battery_requires_forecast_kw()
    check missingRequiredTelemetry("battery", %*{"meter_kw": 1, "battery_soc": 1, "max_cycles": 1}).join(";").contains("forecast_kw")

  test "test_asset_battery_comfort_limit_matrix":
    check asset_battery_requires_comfort_limit() == false
    check missingRequiredTelemetry("battery", %*{"meter_kw": 1, "battery_soc": 1, "forecast_kw": 1, "max_cycles": 1}).join(";").contains("comfort_limit") == false

  test "test_asset_battery_max_cycles_matrix":
    check asset_battery_requires_max_cycles()
    check missingRequiredTelemetry("battery", %*{"meter_kw": 1, "battery_soc": 1, "forecast_kw": 1}).join(";").contains("max_cycles")

  test "test_asset_solar_meter_kw_matrix":
    check asset_solar_requires_meter_kw()
    check missingRequiredTelemetry("solar", %*{"forecast_kw": 1}).join(";").contains("meter_kw")

  test "test_asset_solar_battery_soc_matrix":
    check asset_solar_requires_battery_soc() == false
    check missingRequiredTelemetry("solar", %*{"meter_kw": 1, "forecast_kw": 1}).join(";").contains("battery_soc") == false

  test "test_asset_solar_forecast_kw_matrix":
    check asset_solar_requires_forecast_kw()
    check missingRequiredTelemetry("solar", %*{"meter_kw": 1}).join(";").contains("forecast_kw")

  test "test_asset_solar_comfort_limit_matrix":
    check asset_solar_requires_comfort_limit() == false
    check missingRequiredTelemetry("solar", %*{"meter_kw": 1, "forecast_kw": 1}).join(";").contains("comfort_limit") == false

  test "test_asset_solar_max_cycles_matrix":
    check asset_solar_requires_max_cycles() == false
    check missingRequiredTelemetry("solar", %*{"meter_kw": 1, "forecast_kw": 1}).join(";").contains("max_cycles") == false

  test "test_asset_flexible_process_meter_kw_matrix":
    check asset_flexible_process_requires_meter_kw()
    check missingRequiredTelemetry("flexible_process", %*{"forecast_kw": 1, "comfort_limit": 1}).join(";").contains("meter_kw")

  test "test_asset_flexible_process_battery_soc_matrix":
    check asset_flexible_process_requires_battery_soc() == false
    check missingRequiredTelemetry("flexible_process", %*{"meter_kw": 1, "forecast_kw": 1, "comfort_limit": 1}).join(";").contains("battery_soc") == false

  test "test_asset_flexible_process_forecast_kw_matrix":
    check asset_flexible_process_requires_forecast_kw()
    check missingRequiredTelemetry("flexible_process", %*{"meter_kw": 1, "comfort_limit": 1}).join(";").contains("forecast_kw")

  test "test_asset_flexible_process_comfort_limit_matrix":
    check asset_flexible_process_requires_comfort_limit()
    check missingRequiredTelemetry("flexible_process", %*{"meter_kw": 1, "forecast_kw": 1}).join(";").contains("comfort_limit")

  test "test_asset_flexible_process_max_cycles_matrix":
    check asset_flexible_process_requires_max_cycles() == false
    check missingRequiredTelemetry("flexible_process", %*{"meter_kw": 1, "forecast_kw": 1, "comfort_limit": 1}).join(";").contains("max_cycles") == false

  test "test_forecast_confidence_band_ordering":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let start = parse("2026-03-29T00:00:00Z", "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())
    let window = QualifiedIntervalWindow(tenantId: "tenant-a", siteId: "site-a",
      windowStart: start, windowEnd: start + initDuration(hours = 1),
      readings: @[IntervalReading(tenantId: "tenant-a", siteId: "site-a", source: "fixture",
        observedAt: start, intervalMins: 15, kw: 100, kwh: 25, quality: rqActual)])
    let forecast = buildForecast(ctx, window, start, start + initDuration(hours = 1))
    check forecast.status == "ready"
    check confidenceBandCorrect(forecast)

  test "test_stale_forecast_rejected":
    let nowTime = parse("2026-03-30T12:00:00Z", "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())
    let forecastAt = nowTime - initDuration(hours = 25)
    check isForecastStale(forecastAt, forecastAt, nowTime)
