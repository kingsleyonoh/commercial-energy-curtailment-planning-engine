import std/[os, strutils]

type
  AppMode* = enum
    amWeb = "web", amWorker = "worker"

  SourceKind* = enum
    skIot = "iot", skApi = "api", skCsv = "csv", skManual = "manual", skFixture = "fixture"

  FeatureFlags* = object
    iotEnabled*: bool
    notificationHubEnabled*: bool
    workflowEngineEnabled*: bool
    selfRegistrationEnabled*: bool
    metricsEnabled*: bool

  IntegrationConfig* = object
    natsUrl*: string
    natsCredsPath*: string
    notificationHubUrl*: string
    notificationHubApiKey*: string
    workflowEngineUrl*: string
    workflowEngineApiKey*: string
    workflowPlanApprovalId*: string
    workflowPeakRiskId*: string

  PlannerDefaults* = object
    intervalMins*: int
    forecastMinHistoryDays*: int
    forecastPreferredHistoryDays*: int
    planExpiryMinutes*: int
    defaultConfidenceBand*: string
    sourcePriority*: seq[SourceKind]

  AppConfig* = object
    appEnv*: string
    appBaseUrl*: string
    appMode*: AppMode
    port*: int
    jwtSecret*: string
    apiKeyPepper*: string
    databaseUrl*: string
    dbPoolSize*: int
    defaultTenantName*: string
    defaultAdminEmail*: string
    defaultAdminPassword*: string
    logLevel*: string
    sentryDsn*: string
    features*: FeatureFlags
    integrations*: IntegrationConfig
    planner*: PlannerDefaults

const SourcePriority* = @[skIot, skApi, skCsv, skManual, skFixture]

proc envStr(name, defaultValue: string): string =
  result = getEnv(name)
  if result.len == 0:
    result = defaultValue

proc envInt(name: string; defaultValue: int): int =
  let value = getEnv(name)
  if value.len == 0:
    return defaultValue
  try:
    parseInt(value)
  except ValueError as exc:
    raise newException(ValueError, "Invalid integer for " & name & ": " & exc.msg)

proc envBool(name: string; defaultValue: bool): bool =
  let value = getEnv(name)
  if value.len == 0:
    return defaultValue
  case value.normalized
  of "true", "1", "yes", "on": true
  of "false", "0", "no", "off": false
  else: raise newException(ValueError, "Invalid boolean for " & name & ": " & value)

proc parseAppMode(value: string): AppMode =
  case value.normalized
  of "web": amWeb
  of "worker": amWorker
  else: raise newException(ValueError, "APP_MODE must be web or worker")

proc loadFeatureFlags(): FeatureFlags =
  FeatureFlags(
    iotEnabled: envBool("IOT_ENABLED", false),
    notificationHubEnabled: envBool("NOTIFICATION_HUB_ENABLED", false),
    workflowEngineEnabled: envBool("WORKFLOW_ENGINE_ENABLED", false),
    selfRegistrationEnabled: envBool("SELF_REGISTRATION_ENABLED", true),
    metricsEnabled: envBool("METRICS_ENABLED", true)
  )

proc loadIntegrationConfig(): IntegrationConfig =
  IntegrationConfig(
    natsUrl: envStr("IOT_NATS_URL", "nats://localhost:4222"),
    natsCredsPath: envStr("IOT_NATS_CREDS", ""),
    notificationHubUrl: envStr("NOTIFICATION_HUB_URL", "http://localhost:3847"),
    notificationHubApiKey: envStr("NOTIFICATION_HUB_API_KEY", ""),
    workflowEngineUrl: envStr("WORKFLOW_ENGINE_URL", "https://workflows.kingsleyonoh.com"),
    workflowEngineApiKey: envStr("WORKFLOW_ENGINE_API_KEY", ""),
    workflowPlanApprovalId: envStr("WORKFLOW_PLAN_APPROVAL_ID", ""),
    workflowPeakRiskId: envStr("WORKFLOW_PEAK_RISK_ID", "")
  )

proc loadPlannerDefaults(): PlannerDefaults =
  PlannerDefaults(
    intervalMins: envInt("DEFAULT_INTERVAL_MINS", 15),
    forecastMinHistoryDays: envInt("FORECAST_MIN_HISTORY_DAYS", 14),
    forecastPreferredHistoryDays: envInt("FORECAST_PREFERRED_HISTORY_DAYS", 90),
    planExpiryMinutes: envInt("PLAN_EXPIRY_MINUTES", 120),
    defaultConfidenceBand: envStr("DEFAULT_CONFIDENCE_BAND", "p90"),
    sourcePriority: SourcePriority
  )

proc loadConfig*(): AppConfig =
  result = AppConfig(
    appEnv: envStr("APP_ENV", "development"),
    appBaseUrl: envStr("APP_BASE_URL", "http://localhost:8080"),
    appMode: parseAppMode(envStr("APP_MODE", "web")),
    port: envInt("PORT", 8080),
    jwtSecret: envStr("JWT_SECRET", "change-me"),
    apiKeyPepper: envStr("API_KEY_PEPPER", "change-me"),
    databaseUrl: envStr("DATABASE_URL", "postgres://placeholder:placeholder@localhost:5432/energy_planner"),
    dbPoolSize: envInt("DB_POOL_SIZE", 10),
    defaultTenantName: envStr("DEFAULT_TENANT_NAME", "Default Facilities Operator"),
    defaultAdminEmail: envStr("DEFAULT_ADMIN_EMAIL", "admin@example.com"),
    defaultAdminPassword: envStr("DEFAULT_ADMIN_PASSWORD", "change-me"),
    logLevel: envStr("LOG_LEVEL", "info"),
    sentryDsn: envStr("SENTRY_DSN", ""),
    features: loadFeatureFlags(),
    integrations: loadIntegrationConfig(),
    planner: loadPlannerDefaults()
  )

proc requireProductionSecrets*(cfg: AppConfig) =
  if cfg.appEnv == "production":
    if cfg.jwtSecret == "change-me":
      raise newException(ValueError, "JWT_SECRET must be set in production")
    if cfg.apiKeyPepper == "change-me":
      raise newException(ValueError, "API_KEY_PEPPER must be set in production")
