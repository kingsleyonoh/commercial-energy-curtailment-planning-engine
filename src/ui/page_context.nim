import std/json
import ../auth/tenant_context
import ../config
import ../db/db_pool
import ../services/ui_read_models

type DashboardUiContext* = object
  latestForecast*: JsonNode
  latestPlans*: JsonNode
  localAlerts*: JsonNode
  currentPeakRisk*: string

type ImportsUiContext* = object
  importReports*: JsonNode

type AdminUiContext* = object
  assets*: JsonNode
  tariffs*: JsonNode

type PlanUiContext* = object
  plan*: JsonNode
  feedback*: JsonNode
  localAlerts*: JsonNode

type ReplayUiContext* = object
  replayRuns*: JsonNode

type IntegrationUiContext* = object
  integrations*: JsonNode

type SettingsUiContext* = object
  tenantProfile*: JsonNode
  users*: JsonNode

proc loadDashboardContext*(pool: DbPool; ctx: TenantContext): DashboardUiContext =
  let summary = loadDashboardSummaryForUi(pool, ctx)
  DashboardUiContext(latestForecast: summary{"latest_forecast"}, latestPlans: summary{"latest_plans"},
    localAlerts: summary{"local_alerts"}, currentPeakRisk: summary{"current_peak_risk"}.getStr)

proc loadImportsContext*(pool: DbPool; ctx: TenantContext): ImportsUiContext =
  ImportsUiContext(importReports: loadImportReportsForUi(pool, ctx))

proc loadAdminContext*(pool: DbPool; ctx: TenantContext): AdminUiContext =
  let inventory = loadAdminInventoryForUi(pool, ctx)
  AdminUiContext(assets: inventory{"assets"}, tariffs: inventory{"tariffs"})

proc loadPlanContext*(pool: DbPool; ctx: TenantContext; planId: string): PlanUiContext =
  PlanUiContext(plan: loadPlanDetailForUi(pool, ctx, planId),
    feedback: loadFeedbackForPlan(pool, ctx, planId), localAlerts: loadLocalAlertsForUi(pool, ctx))

proc loadReplayContext*(pool: DbPool; ctx: TenantContext): ReplayUiContext =
  ReplayUiContext(replayRuns: loadReplayRunsForUi(pool, ctx))

proc loadIntegrationContext*(pool: DbPool; cfg: AppConfig; ctx: TenantContext): IntegrationUiContext =
  IntegrationUiContext(integrations: loadIntegrationSettingsForUi(pool, cfg, ctx))

proc loadSettingsContext*(pool: DbPool; cfg: AppConfig; ctx: TenantContext): SettingsUiContext =
  let settings = loadTenantSettingsForUi(pool, cfg, ctx)
  SettingsUiContext(tenantProfile: settings{"tenant"}, users: settings{"users"})
