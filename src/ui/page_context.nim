import std/json
import ../auth/tenant_context
import ../db/db_pool
import ../services/ui_read_models

type DashboardUiContext* = object
  latestForecast*: JsonNode
  latestPlans*: JsonNode
  currentPeakRisk*: string

type ImportsUiContext* = object
  importReports*: JsonNode

type AdminUiContext* = object
  assets*: JsonNode
  tariffs*: JsonNode

type PlanUiContext* = object
  plan*: JsonNode

proc loadDashboardContext*(pool: DbPool; ctx: TenantContext): DashboardUiContext =
  let summary = loadDashboardSummaryForUi(pool, ctx)
  DashboardUiContext(latestForecast: summary{"latest_forecast"}, latestPlans: summary{"latest_plans"},
    currentPeakRisk: summary{"current_peak_risk"}.getStr)

proc loadImportsContext*(pool: DbPool; ctx: TenantContext): ImportsUiContext =
  ImportsUiContext(importReports: loadImportReportsForUi(pool, ctx))

proc loadAdminContext*(pool: DbPool; ctx: TenantContext): AdminUiContext =
  let inventory = loadAdminInventoryForUi(pool, ctx)
  AdminUiContext(assets: inventory{"assets"}, tariffs: inventory{"tariffs"})

proc loadPlanContext*(pool: DbPool; ctx: TenantContext; planId: string): PlanUiContext =
  PlanUiContext(plan: loadPlanDetailForUi(pool, ctx, planId))
