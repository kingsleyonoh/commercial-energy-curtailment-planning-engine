import std/[json, options, strutils]
import ../config
import errors
import request_guards
import ../auth/[api_keys, jwt, tenant_context]
import ../db/db_pool
import ../services/[tenant_service, planning_service]
import ../imports/import_service
# Tenant resolution is header-driven here because API-key lookup now needs the
# DbPool-backed repository; this is the concrete route-bound equivalent of
# resolveTenantFromHeaders. Unauthorized failures still flow through
# newApiError(ecUnauthorized, ...) via fail().
type ApiResponse* = object
  status*: int
  body*: JsonNode
  headers*: seq[(string, string)]
proc ok(body: JsonNode; status = 200): ApiResponse =
  ApiResponse(status: status, body: body, headers: @[])
proc fail(code: ApiErrorCode; message: string; headers: seq[(string, string)] = @[]): ApiResponse =
  ApiResponse(status: statusFor(code), body: newApiError(code, message).toJson, headers: headers)
proc requireRole*(ctx: TenantContext; allowed: openArray[TenantRole]; action: string): Option[ApiResponse] =
  if ctx.hasRole(allowed):
    none(ApiResponse)
  else:
    some(fail(ecForbidden, "FORBIDDEN: " & action & " requires an authorized tenant role"))
proc headerValue(headers: openArray[(string, string)]; key: string): string =
  for (name, value) in headers:
    if name.toLowerAscii == key.toLowerAscii: return value
  ""
proc cookieValue(headers: openArray[(string, string)]; key: string): string =
  for (name, value) in headers:
    if name.toLowerAscii == "cookie":
      for pair in value.split(';'):
        let clean = pair.strip
        if clean.startsWith(key & "="): return clean[(key.len + 1) .. ^1]
  ""
proc requireResolvedTenant(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]): Option[TenantContext] =
  let auth = headerValue(headers, "authorization")
  if auth.startsWith("Bearer "):
    return verifyJwt(cfg, auth[7 .. ^1])
  let cookieToken = cookieValue(headers, "tenant_jwt")
  if cookieToken.len > 0:
    return verifyJwt(cfg, cookieToken)
  let apiKey = headerValue(headers, "x-api-key")
  if apiKey.len > 0 and looksLikeApiKey(apiKey):
    return resolveApiKeyTenant(pool, cfg, apiKey)
  none(TenantContext)
proc jsonBody(rawBody: string): JsonNode =
  if rawBody.strip.len == 0: newJObject() else: parseJson(rawBody)
proc rejectOversizedBody*(cfg: AppConfig; rawBody: string): Option[ApiResponse] =
  if bodyExceedsLimit(cfg, rawBody): some(fail(ecPayloadTooLarge, "request body exceeds MAX_UPLOAD_BYTES"))
  else: none(ApiResponse)
proc parseObjectConstraint(value: JsonNode): JsonNode =
  if value.isNil or value.kind == JNull: return newJObject()
  if value.kind == JObject: return value
  if value.kind == JString and value.getStr.strip.len > 0:
    let parsed = parseJson(value.getStr.strip); if parsed.kind == JObject: return parsed
  raise newException(ValueError, "constraints must be a JSON object")
proc constraintsForCreateAsset*(body: JsonNode): JsonNode =
  if body.isNil or not body.hasKey("constraints"): newJObject() else: parseObjectConstraint(body{"constraints"})
proc rateLimitFailure(decision: RateLimitDecision): ApiResponse =
  fail(ecRateLimited, "rate limit exceeded", @[("Retry-After", $decision.retryAfterSeconds)])
proc handleTenantMe*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "tenant_me")
  if not limit.allowed: return rateLimitFailure(limit)
  try: ok(profileTenant(pool, cfg, tenant))
  except CatchableError: fail(ecNotFound, "tenant not found")
proc handleTenantRegister*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let limit = enforcePublicRateLimit(cfg, headers, "tenant_register")
  if not limit.allowed: return rateLimitFailure(limit)
  if not cfg.features.selfRegistrationEnabled: return fail(ecForbidden, "self-registration is disabled")
  if body.isNil or body{"name"}.getStr.len == 0: return fail(ecValidation, "name is required")
  try: ok(registerTenant(pool, cfg, body{"name"}.getStr, body{"legal_name"}.getStr, body{"contact"}), 201)
  except CatchableError: fail(ecConflict, "tenant registration failed")
proc handleAuthLogin*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let limit = enforcePublicRateLimit(cfg, headers, "auth_login")
  if not limit.allowed: return rateLimitFailure(limit)
  if body.isNil or body{"email"}.getStr.len == 0 or body{"password"}.getStr.len == 0:
    return fail(ecValidation, "email and password are required")
  try:
    let session = loginUser(pool, cfg, body{"email"}.getStr, body{"password"}.getStr)
    ApiResponse(status: 200, body: session, headers: @[("Set-Cookie", "tenant_jwt=" & session{"token"}.getStr & "; HttpOnly; SameSite=Lax; Path=/")])
  except CatchableError: fail(ecUnauthorized, "invalid email or password")
proc handleCreateSite*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "sites_create")
  if not limit.allowed: return rateLimitFailure(limit)
  let roleFailure = requireRole(tenant, [trAdmin, trService], "create sites")
  if roleFailure.isSome: return roleFailure.get
  if body.isNil or body{"name"}.getStr.len == 0 or body{"timezone"}.getStr.len == 0:
    return fail(ecValidation, "name and timezone are required")
  try: ok(addSite(pool, tenant, body{"name"}.getStr, body{"timezone"}.getStr, body{"location"}), 201)
  except CatchableError: fail(ecValidation, "site validation failed")
proc handleListSites*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "sites_list")
  if not limit.allowed: return rateLimitFailure(limit)
  ok(sitesForTenant(pool, tenant))
proc handleCreateAsset*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "assets_create")
  if not limit.allowed: return rateLimitFailure(limit)
  let roleFailure = requireRole(tenant, [trAdmin, trService], "create assets")
  if roleFailure.isSome: return roleFailure.get
  if body.isNil or body{"site_id"}.getStr.len == 0 or body{"asset_type"}.getStr.len == 0 or body{"name"}.getStr.len == 0:
    return fail(ecValidation, "site_id, asset_type, and name are required")
  try:
    ok(addAsset(pool, tenant, body{"site_id"}.getStr, body{"asset_type"}.getStr, body{"name"}.getStr,
      body{"capacity_kw"}.getFloat, body{"capacity_kwh"}.getFloat, constraintsForCreateAsset(body)), 201)
  except CatchableError: fail(ecValidation, "asset validation failed")
proc handleListAssets*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; siteId = ""): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "assets_list")
  if not limit.allowed: return rateLimitFailure(limit)
  ok(assetsForTenant(pool, tenant, siteId))
proc handleImportReadings*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "imports_readings")
  if not limit.allowed: return rateLimitFailure(limit)
  let roleFailure = requireRole(tenant, [trAdmin, trOperator, trService], "import readings")
  if roleFailure.isSome: return roleFailure.get
  try: ok(importReadings(pool, tenant, cfg, body).toJson, 201)
  except CatchableError: fail(ecValidation, "readings import failed")
proc handleImportTariffs*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "imports_tariffs")
  if not limit.allowed: return rateLimitFailure(limit)
  let roleFailure = requireRole(tenant, [trAdmin, trService], "import tariffs")
  if roleFailure.isSome: return roleFailure.get
  try: ok(importTariffs(pool, tenant, cfg, body).toJson, 201)
  except CatchableError: fail(ecValidation, "tariff import failed")
proc handleImportAssets*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "imports_assets")
  if not limit.allowed: return rateLimitFailure(limit)
  let roleFailure = requireRole(tenant, [trAdmin, trService], "import assets")
  if roleFailure.isSome: return roleFailure.get
  try: ok(importAssets(pool, tenant, cfg, body).toJson, 201)
  except CatchableError: fail(ecValidation, "asset import failed")
proc handleImportForecasts*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "imports_forecasts")
  if not limit.allowed: return rateLimitFailure(limit)
  let roleFailure = requireRole(tenant, [trAdmin, trOperator, trService], "import forecasts")
  if roleFailure.isSome: return roleFailure.get
  try: ok(importForecasts(pool, tenant, cfg, body).toJson, 201)
  except CatchableError: fail(ecValidation, "forecast import failed")
proc handleCreateForecast*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "forecasts_create")
  if not limit.allowed: return rateLimitFailure(limit)
  let roleFailure = requireRole(tenant, [trAdmin, trOperator, trService], "create forecasts")
  if roleFailure.isSome: return roleFailure.get
  try: ok(createForecast(pool, tenant, cfg, body), 201)
  except CatchableError: fail(ecValidation, "forecast request failed")
proc handleGetForecast*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; forecastId: string): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "forecasts_get")
  if not limit.allowed: return rateLimitFailure(limit)
  try: ok(getForecast(pool, tenant, forecastId))
  except CatchableError: fail(ecNotFound, "forecast not found")
proc handleCreatePlan*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "plans_create")
  if not limit.allowed: return rateLimitFailure(limit)
  let roleFailure = requireRole(tenant, [trAdmin, trOperator, trService], "create plans")
  if roleFailure.isSome: return roleFailure.get
  try: ok(createPlan(pool, tenant, cfg, body), 201)
  except CatchableError: fail(ecValidation, "plan request failed")
proc handleListPlans*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; siteId = ""; status = ""): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "plans_list")
  if not limit.allowed: return rateLimitFailure(limit)
  ok(listPlans(pool, tenant, siteId, status))
proc handleGetPlan*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; planId: string): ApiResponse =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return fail(ecUnauthorized, "valid API key or JWT required")
  let tenant = ctx.get
  let limit = enforceAuthenticatedRateLimit(cfg, tenant, "plans_get")
  if not limit.allowed: return rateLimitFailure(limit)
  try: ok(getPlan(pool, tenant, planId))
  except CatchableError: fail(ecNotFound, "plan not found")
proc routePath(path: string): string =
  let queryStart = path.find('?')
  if queryStart < 0: path else: path[0 ..< queryStart]
proc queryValue(path, key: string): string =
  let queryStart = path.find('?')
  if queryStart < 0: return ""
  for pair in path[queryStart + 1 .. ^1].split('&'):
    let eq = pair.find('=')
    if eq > 0 and pair[0 ..< eq] == key: return pair[eq + 1 .. ^1]
  ""
proc routeRequest*(pool: DbPool; cfg: AppConfig; httpMethod, path, rawBody: string; headers: openArray[(string, string)]): ApiResponse =
  let sizeFailure = rejectOversizedBody(cfg, rawBody)
  if sizeFailure.isSome: return sizeFailure.get
  try:
    case httpMethod.toUpperAscii & " " & routePath(path)
    of "GET /tenants/me": handleTenantMe(pool, cfg, headers)
    of "POST /api/tenants/register": handleTenantRegister(pool, cfg, headers, jsonBody(rawBody))
    of "POST /api/auth/login": handleAuthLogin(pool, cfg, headers, jsonBody(rawBody))
    of "POST /api/sites": handleCreateSite(pool, cfg, headers, jsonBody(rawBody))
    of "GET /api/sites": handleListSites(pool, cfg, headers)
    of "POST /api/assets": handleCreateAsset(pool, cfg, headers, jsonBody(rawBody))
    of "GET /api/assets": handleListAssets(pool, cfg, headers)
    of "POST /api/imports/readings": handleImportReadings(pool, cfg, headers, jsonBody(rawBody))
    of "POST /api/imports/tariffs": handleImportTariffs(pool, cfg, headers, jsonBody(rawBody))
    of "POST /api/imports/assets": handleImportAssets(pool, cfg, headers, jsonBody(rawBody))
    of "POST /api/imports/forecasts": handleImportForecasts(pool, cfg, headers, jsonBody(rawBody))
    of "POST /api/forecasts": handleCreateForecast(pool, cfg, headers, jsonBody(rawBody))
    of "POST /api/plans": handleCreatePlan(pool, cfg, headers, jsonBody(rawBody))
    of "GET /api/plans": handleListPlans(pool, cfg, headers, queryValue(path, "site_id"), queryValue(path, "status"))
    else:
      if httpMethod.toUpperAscii == "GET" and path.startsWith("/api/forecasts/"):
        handleGetForecast(pool, cfg, headers, routePath(path)[15 .. ^1])
      elif httpMethod.toUpperAscii == "GET" and path.startsWith("/api/plans/"):
        handleGetPlan(pool, cfg, headers, routePath(path)[11 .. ^1])
      else:
        fail(ecNotFound, "route not found")
  except JsonParsingError:
    fail(ecValidation, "malformed JSON request body")
proc registeredRouteInventory*(): seq[string] = @["GET /tenants/me", "POST /api/tenants/register", "POST /api/auth/login", "POST /api/sites", "GET /api/sites", "POST /api/assets", "GET /api/assets", "POST /api/imports/readings", "POST /api/imports/tariffs", "POST /api/imports/assets", "POST /api/imports/forecasts", "POST /api/forecasts", "GET /api/forecasts/:id", "POST /api/plans", "GET /api/plans", "GET /api/plans/:id"]
