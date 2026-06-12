import std/json
import ../auth/tenant_context
import ../config
import ../db/db_pool
import ../services/ui_read_models

type DashboardUiContext* = object
  latestForecast*: JsonNode
  latestPlans*: JsonNode
  localAlerts*: JsonNode
  siteOptions*: JsonNode
  forecastOptions*: JsonNode
  currentPeakRisk*: string

type ImportsUiContext* = object
  importReports*: JsonNode
  siteOptions*: JsonNode

type AdminUiContext* = object
  assets*: JsonNode
  tariffs*: JsonNode
  siteOptions*: JsonNode

type PlanUiContext* = object
  plan*: JsonNode
  feedback*: JsonNode
  localAlerts*: JsonNode

type ReplayUiContext* = object
  replayRuns*: JsonNode
  siteOptions*: JsonNode
  tariffOptions*: JsonNode

type IntegrationUiContext* = object
  integrations*: JsonNode

type SettingsUiContext* = object
  tenantProfile*: JsonNode
  users*: JsonNode

proc loadDashboardContext*(pool: DbPool; ctx: TenantContext): DashboardUiContext =
  let summary = loadDashboardSummaryForUi(pool, ctx)
  DashboardUiContext(latestForecast: summary{"latest_forecast"}, latestPlans: summary{"latest_plans"},
    localAlerts: summary{"local_alerts"}, siteOptions: summary{"site_options"},
    forecastOptions: summary{"forecast_options"}, currentPeakRisk: summary{"current_peak_risk"}.getStr)

proc loadImportsContext*(pool: DbPool; ctx: TenantContext): ImportsUiContext =
  let summary = loadImportReportsForUi(pool, ctx)
  ImportsUiContext(importReports: summary{"import_reports"}, siteOptions: summary{"site_options"})

proc loadAdminContext*(pool: DbPool; ctx: TenantContext): AdminUiContext =
  let inventory = loadAdminInventoryForUi(pool, ctx)
  AdminUiContext(assets: inventory{"assets"}, tariffs: inventory{"tariffs"}, siteOptions: inventory{"site_options"})

proc loadPlanContext*(pool: DbPool; ctx: TenantContext; planId: string): PlanUiContext =
  PlanUiContext(plan: loadPlanDetailForUi(pool, ctx, planId),
    feedback: loadFeedbackForPlan(pool, ctx, planId), localAlerts: loadLocalAlertsForUi(pool, ctx))

proc loadReplayContext*(pool: DbPool; ctx: TenantContext): ReplayUiContext =
  let summary = loadReplayRunsForUi(pool, ctx)
  ReplayUiContext(replayRuns: summary{"replay_runs"}, siteOptions: summary{"site_options"},
    tariffOptions: summary{"tariff_options"})

proc loadIntegrationContext*(pool: DbPool; cfg: AppConfig; ctx: TenantContext): IntegrationUiContext =
  IntegrationUiContext(integrations: loadIntegrationSettingsForUi(pool, cfg, ctx))

proc loadSettingsContext*(pool: DbPool; cfg: AppConfig; ctx: TenantContext): SettingsUiContext =
  let settings = loadTenantSettingsForUi(pool, cfg, ctx)
  SettingsUiContext(tenantProfile: settings{"tenant"}, users: settings{"users"})
