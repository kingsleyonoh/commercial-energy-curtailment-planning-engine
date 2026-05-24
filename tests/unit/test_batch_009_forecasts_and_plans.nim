import std/[json, strutils, unittest]
import ../../src/auth/tenant_context
import ../../src/planner/[action_matrix, planner_core]
import ../../src/services/planning_service
import ../../src/api/routes

suite "batch 009 forecast and planner API contracts":
  test "test_create_forecast_requires_site_and_window":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    expect ValueError:
      validateForecastRequest(ctx, %*{"site_id": "site-a", "window_start": "2026-03-29T00:00:00Z"})

  test "test_forecast_detail_is_tenant_scoped":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let snapshot = %*{"tenant_id": "tenant-a", "site_id": "site-a"}
    check forecastBelongsToTenant(ctx, snapshot)
    check forecastBelongsToTenant(ctx, %*{"tenant_id": "tenant-b", "site_id": "site-a"}) == false

  test "test_plan_rejects_flat_rate_curtail_with_reason":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP50, forecastBandKw: 0, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "flat_rate", currency: "GBP", rules: %*{})
    let decision = generateCurtailmentPlan(ctx, input, tariff, @[], false)
    check ($decision.rejectedActions).contains("tariff_matrix_rejected")
    check ($decision.rejectedActions).contains(flat_rate_curtail_reason)

  test "test_plan_blocks_battery_discharge_below_soc_limit":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP90, forecastBandKw: 40, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "demand_charge", currency: "GBP", rules: %*{})
    let battery = PlannerAsset(id: "battery-a", assetType: "battery", capacityKw: 50, capacityKwh: 100,
      constraints: %*{"meter_kw": 40, "forecast_kw": 40, "battery_soc": 10, "min_soc": 20, "max_cycles": 1, "cycles_used": 0})
    let decision = generateCurtailmentPlan(ctx, input, tariff, @[battery], false)
    check ($decision.rejectedActions).contains("battery_soc_limit")
    check ($decision.selectedActions).contains("do_nothing")

  test "test_plan_selects_feasible_action_with_savings_and_risk":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP90, forecastBandKw: 50, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "critical_peak", currency: "GBP", rules: %*{"peak_rate": 2.5})
    let battery = PlannerAsset(id: "battery-a", assetType: "battery", capacityKw: 50, capacityKwh: 100,
      constraints: %*{"meter_kw": 50, "forecast_kw": 50, "battery_soc": 80, "min_soc": 20, "max_cycles": 2, "cycles_used": 0})
    let decision = generateCurtailmentPlan(ctx, input, tariff, @[battery], false)
    check ($decision.selectedActions).contains("discharge_battery")
    check ($decision.riskSummary).contains("binding_constraints")
    check ($decision.savingsEstimate).contains("expected_savings")
    check ($decision.riskSummary).contains("battery_cycle_impact")

  test "test_plan_uses_selected_forecast_band_for_savings":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "critical_peak", currency: "GBP", rules: %*{"peak_rate": 2.0})
    let battery = PlannerAsset(id: "battery-a", assetType: "battery", capacityKw: 200, capacityKwh: 400,
      constraints: %*{"meter_kw": 120, "forecast_kw": 120, "battery_soc": 80, "min_soc": 20, "max_cycles": 2, "cycles_used": 0})
    let p50Input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP50, forecastBandKw: 60, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let p90Input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP90, forecastBandKw: 120, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let p50Decision = generateCurtailmentPlan(ctx, p50Input, tariff, @[battery], false)
    let p90Decision = generateCurtailmentPlan(ctx, p90Input, tariff, @[battery], false)
    check p90Decision.savingsEstimate{"expected_savings"}.getFloat > p50Decision.savingsEstimate{"expected_savings"}.getFloat
    check p90Decision.savingsEstimate{"forecast_band_kw"}.getFloat == 120

  test "test_plan_selects_shift_load_from_matrix_candidate":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP90, forecastBandKw: 80, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "time_of_use", currency: "GBP", rules: %*{"peak_rate": 2.0})
    let load = PlannerAsset(id: "load-a", assetType: "flexible_process", capacityKw: 100, capacityKwh: 0,
      constraints: %*{"meter_kw": 80, "forecast_kw": 80, "comfort_limit": 1})
    let decision = generateCurtailmentPlan(ctx, input, tariff, @[load], false)
    check ($decision.selectedActions).contains("shift_load")

  test "test_plan_selects_charge_battery_from_matrix_candidate":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP50, forecastBandKw: 40, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "demand_charge", currency: "GBP", rules: %*{"peak_rate": 2.0})
    let battery = PlannerAsset(id: "battery-a", assetType: "battery", capacityKw: 50, capacityKwh: 100,
      constraints: %*{"meter_kw": 40, "forecast_kw": 40, "battery_soc": 40, "max_cycles": 2, "cycles_used": 0})
    let decision = generateCurtailmentPlan(ctx, input, tariff, @[battery], false)
    check ($decision.selectedActions).contains("charge_battery")

  test "test_plan_rejects_asset_missing_required_telemetry_before_scoring":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP90, forecastBandKw: 80, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "critical_peak", currency: "GBP", rules: %*{"peak_rate": 2.0})
    let load = PlannerAsset(id: "load-a", assetType: "building_load", capacityKw: 100, capacityKwh: 0,
      constraints: %*{"meter_kw": 80, "forecast_kw": 80})
    let decision = generateCurtailmentPlan(ctx, input, tariff, @[load], false)
    check ($decision.rejectedActions).contains("ASSET_TELEMETRY_INVALID")
    check ($decision.rejectedActions).contains("comfort_limit")
    check ($decision.selectedActions).contains("do_nothing")

  test "test_stale_forecast_core_does_not_select_do_nothing":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP90, forecastBandKw: 80, inputSnapshot: %*{"forecast": {"status": "ready"}})
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "critical_peak", currency: "GBP", rules: %*{"peak_rate": 2.0})
    let battery = PlannerAsset(id: "battery-a", assetType: "battery", capacityKw: 50, capacityKwh: 100,
      constraints: %*{"meter_kw": 80, "forecast_kw": 80, "battery_soc": 80, "min_soc": 20, "max_cycles": 2, "cycles_used": 0})
    let decision = generateCurtailmentPlan(ctx, input, tariff, @[battery], true)
    check ($decision.rejectedActions).contains("stale_forecast")
    check decision.selectedActions.len == 0

  test "test_plan_with_stale_forecast_is_failed_not_ready":
    let decision = PlannerDecision(selectedActions: %*[{"action_type": "do_nothing"}],
      rejectedActions: %*[{"code": "stale_forecast"}], savingsEstimate: %*{}, riskSummary: %*{})
    let status = planStatusForDecision(decision, true)
    check status[0] == "failed"
    check status[1] == staleForecastFailureReason

  test "test_plan_rejects_forecast_site_mismatch":
    expect ValueError:
      ensureForecastMatchesPlanSite("site-a", %*{"site_id": "site-b"})

  test "test_plan_api_routes_are_registered":
    let routes = registeredRouteInventory().join("\n")
    check routes.contains("POST /api/forecasts")
    check routes.contains("GET /api/forecasts/:id")
    check routes.contains("POST /api/plans")
    check routes.contains("GET /api/plans")
    check routes.contains("GET /api/plans/:id")
