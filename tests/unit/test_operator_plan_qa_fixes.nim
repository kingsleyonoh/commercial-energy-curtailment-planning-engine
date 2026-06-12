import std/[json, strutils, unittest]
import ../../src/auth/tenant_context
import ../../src/planner/planner_core
import ../../src/services/planning_service
import ../../src/ui/[page_context, routes]

suite "operator plan QA fixes":
  test "plan detail renders operator-readable action and constraint tables without raw JSON blobs":
    let ctx = fromJwtClaims("tenant-a", "Tenant A", "user-a", "operator")
    let plan = %*{
      "id": "plan-a", "status": "ready", "confidence_band": "p90",
      "input_snapshot": {"site": {"name": "North Plant"}},
      "plan_actions": [
        {"action_type": "discharge_battery", "asset_id": "battery-a", "asset_name": "Main battery", "window_start": "2026-06-12T19:00:00Z", "window_end": "2026-06-12T19:15:00Z", "kw": 42.5, "kwh": 10.625, "confidence_band": "p90", "forecast_band_kw": 104.5, "expected_savings": 31.88, "comfort_risk": "low", "battery_cycle_impact": "one_cycle_or_less", "forecast_band_driver": {"band": "p90", "kw": 104.5}, "reason": "reduces selected forecast-band peak usage within SOC and cycle constraints"}
      ],
      "rejected_actions": [
        {"action_type": "curtail", "asset_id": "load-a", "code": "comfort_limit", "reason": "curtail would violate comfort limit", "binding_constraint": true}
      ],
      "risk_summary": {"confidence_band": "p90", "forecast_band_kw": 104.5, "binding_constraints": ["comfort_limit"], "comfort_risk": "low", "battery_cycle_impact": "one_cycle_or_less"},
      "savings_estimate": {"currency": "GBP", "confidence_band": "p90", "expected_savings": 31.88, "forecast_band_kw": 104.5}
    }
    let html = renderPlanDetail(ctx, "plan-a", PlanUiContext(plan: plan, feedback: newJArray(), localAlerts: newJArray()))
    check html.contains("<table")
    check html.contains("Main battery")
    check html.contains("North Plant")
    check html.contains("42.5 kW")
    check html.contains("10.625 kWh")
    check html.contains("GBP 31.88")
    check html.contains("comfort_limit")
    check html.contains("curtail would violate comfort limit")
    check html.contains("p90 forecast band drove this action at 104.5 kW")
    check not html.contains("{&quot;action_type&quot;")
    check not html.contains("{\"action_type\"")

  test "selected forecast band peak accepts numeric summary formats used by imports":
    let forecastSnapshot = %*{
      "p90": {"peak_kw": 138.25, "points": [{"kw": 120.0}, {"kw": 121.0}]},
      "p50": {"kw": 111.5},
      "p10": [{"kw": 90.0}]
    }
    check selectedBandPeak(forecastSnapshot, cbP90) == 138.25
    check selectedBandPeak(forecastSnapshot, cbP50) == 111.5
    check selectedBandPeak(forecastSnapshot, cbP10) == 90.0

  test "planner selected actions carry operator-readable numeric drivers and windows":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let input = PlannerInput(tenantId: "tenant-a", siteId: "site-a", tariffId: "tariff-a",
      confidenceBand: cbP90, forecastBandKw: 104.5,
      inputSnapshot: %*{"forecast": {"window_start": "2026-06-12T19:00:00Z", "window_end": "2026-06-12T19:15:00Z"}, "site": {"name": "North Plant"}})
    let tariff = PlannerTariff(id: "tariff-a", tariffType: "critical_peak", currency: "GBP", rules: %*{"peak_rate": 2.0})
    let battery = PlannerAsset(id: "battery-a", assetType: "battery", capacityKw: 50, capacityKwh: 100,
      constraints: %*{"name": "Main battery", "meter_kw": 80, "forecast_kw": 104.5, "battery_soc": 80, "min_soc": 20, "max_cycles": 2, "cycles_used": 0})
    let decision = generateCurtailmentPlan(ctx, input, tariff, @[battery], false)
    let first = decision.selectedActions[0]
    check first{"forecast_band_kw"}.getFloat == 104.5
    check first{"forecast_band_driver"}{"kw"}.getFloat == 104.5
    check first{"window_start"}.getStr == "2026-06-12T19:00:00Z"
    check first{"window_end"}.getStr == "2026-06-12T19:15:00Z"
    check first{"kwh"}.getFloat > 0
    check first{"expected_savings"}.getFloat > 0
    check first{"asset_name"}.getStr == "Main battery"
