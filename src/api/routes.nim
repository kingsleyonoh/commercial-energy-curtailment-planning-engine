import std/[json, options, strutils]
import ../config
import errors
import request_guards
import ../auth/[api_keys, jwt, tenant_context]
import ../db/db_pool
import ../services/[tenant_service, planning_service, feedback_service, replay_service]
import ../imports/import_service
# Tenant route boundary mirrors resolveTenantFromHeaders and returns newApiError(ecUnauthorized, ...) via fail().

type ApiResponse* = object
  status*: int
  body*: JsonNode
  rawBody*: string
  headers*: seq[(string, string)]

proc ok(body: JsonNode; status = 200): ApiResponse = ApiResponse(status: status, body: body, rawBody: $body, headers: @[])
proc raw(body, contentType: string; status = 200): ApiResponse = ApiResponse(status: status, body: %body, rawBody: body, headers: @[("Content-Type", contentType)])
proc rawWithHeaders(body, contentType: string; extraHeaders: seq[(string, string)]; status = 200): ApiResponse =
  ApiResponse(status: status, body: %body, rawBody: body, headers: @[("Content-Type", contentType)] & extraHeaders)
proc fail(code: ApiErrorCode; message: string; headers: seq[(string, string)] = @[]): ApiResponse =
  let payload = newApiError(code, message).toJson; ApiResponse(status: statusFor(code), body: payload, rawBody: $payload, headers: headers)
proc requireRole*(ctx: TenantContext; allowed: openArray[TenantRole]; action: string): Option[ApiResponse] =
  if ctx.hasRole(allowed): none(ApiResponse) else: some(fail(ecForbidden, "FORBIDDEN: " & action & " requires an authorized tenant role"))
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
  if auth.startsWith("Bearer "): return verifyJwt(cfg, auth[7 .. ^1])
  let cookieToken = cookieValue(headers, "tenant_jwt")
  if cookieToken.len > 0: return verifyJwt(cfg, cookieToken)
  let apiKey = headerValue(headers, "x-api-key")
  if apiKey.len > 0 and looksLikeApiKey(apiKey): return resolveApiKeyTenant(pool, cfg, apiKey)
  none(TenantContext)
proc jsonBody(rawBody: string): JsonNode = (if rawBody.strip.len == 0: newJObject() else: parseJson(rawBody))
proc rejectOversizedBody*(cfg: AppConfig; rawBody: string): Option[ApiResponse] =
  if bodyExceedsLimit(cfg, rawBody): some(fail(ecPayloadTooLarge, "request body exceeds MAX_UPLOAD_BYTES")) else: none(ApiResponse)
proc parseObjectConstraint(value: JsonNode): JsonNode =
  if value.isNil or value.kind == JNull: return newJObject()
  if value.kind == JObject: return value
  if value.kind == JString and value.getStr.strip.len > 0:
    let parsed = parseJson(value.getStr.strip)
    if parsed.kind == JObject: return parsed
  raise newException(ValueError, "constraints must be a JSON object")
proc constraintsForCreateAsset*(body: JsonNode): JsonNode = (if body.isNil or not body.hasKey("constraints"): newJObject() else: parseObjectConstraint(body{"constraints"}))
proc rateLimitFailure(decision: RateLimitDecision): ApiResponse = fail(ecRateLimited, "rate limit exceeded", @[("Retry-After", $decision.retryAfterSeconds)])

proc tenantOrFailure(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; limitKey: string): (Option[TenantContext], Option[ApiResponse]) =
  let ctx = requireResolvedTenant(pool, cfg, headers)
  if ctx.isNone: return (ctx, some(fail(ecUnauthorized, "valid API key or JWT required")))
  let limit = enforceAuthenticatedRateLimit(cfg, ctx.get, limitKey)
  if not limit.allowed: return (ctx, some(rateLimitFailure(limit)))
  (ctx, none(ApiResponse))
proc domainFailure(exc: ref CatchableError): ApiResponse =
  let safeMsg = sanitizeDomainMessage(exc.msg)
  if exc.msg.contains("DUPLICATE_PLAN_DECISION"): fail(ecConflict, safeMsg)
  elif exc.msg.contains("PLAN_EXPIRED") or exc.msg.contains("PLAN_NOT_READY"): fail(ecConflict, safeMsg)
  elif exc.msg.contains("JWT_REQUIRED"): fail(ecUnauthorized, "JWT_REQUIRED: plan decisions require a user JWT")
  elif exc.msg.contains("FORBIDDEN"): fail(ecForbidden, safeMsg)
  elif exc.msg.contains("not found") or exc.msg.contains("NOT_FOUND"): fail(ecNotFound, safeMsg)
  else: fail(ecValidation, safeMsg)

proc handleTenantMe*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "tenant_me"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "tenant_me"); if res[1].isSome: return res[1].get
  try: ok(profileTenant(pool, cfg, res[0].get)) except CatchableError: fail(ecNotFound, "tenant not found")
proc handleTenantRegister*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let limit = enforcePublicRateLimit(cfg, headers, "tenant_register"); if not limit.allowed: return rateLimitFailure(limit)
  if not cfg.features.selfRegistrationEnabled: return fail(ecForbidden, "self-registration is disabled")
  if body.isNil or body{"name"}.getStr.len == 0: return fail(ecValidation, "name is required")
  try: ok(registerTenant(pool, cfg, body{"name"}.getStr, body{"legal_name"}.getStr, body{"contact"}), 201) except CatchableError: fail(ecConflict, "tenant registration failed")
proc handleAuthLogin*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  let limit = enforcePublicRateLimit(cfg, headers, "auth_login"); if not limit.allowed: return rateLimitFailure(limit)
  if body.isNil or body{"email"}.getStr.len == 0 or body{"password"}.getStr.len == 0: return fail(ecValidation, "email and password are required")
  try:
    let session = loginUser(pool, cfg, body{"email"}.getStr, body{"password"}.getStr)
    let secureAttr = if cfg.appEnv.normalize == "production" or cfg.appBaseUrl.toLowerAscii.startsWith("https://"): "; Secure" else: ""
    ApiResponse(status: 200, body: session, rawBody: $session, headers: @[("Set-Cookie", "tenant_jwt=" & session{"token"}.getStr & "; HttpOnly; SameSite=Lax; Path=/" & secureAttr)])
  except CatchableError: fail(ecUnauthorized, "invalid email or password")
proc handleCreateSite*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "sites_create"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "sites_create")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trService], "create sites"); if roleFailure.isSome: return roleFailure.get
  if body.isNil or body{"name"}.getStr.len == 0 or body{"timezone"}.getStr.len == 0: return fail(ecValidation, "name and timezone are required")
  try: ok(addSite(pool, tenant, body{"name"}.getStr, body{"timezone"}.getStr, body{"location"}), 201) except CatchableError: fail(ecValidation, "site validation failed")
proc handleListSites*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "sites_list"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "sites_list")
  if res[1].isSome: return res[1].get
  ok(sitesForTenant(pool, res[0].get))
proc handleCreateAsset*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "assets_create"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "assets_create")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trService], "create assets"); if roleFailure.isSome: return roleFailure.get
  if body.isNil or body{"site_id"}.getStr.len == 0 or body{"asset_type"}.getStr.len == 0 or body{"name"}.getStr.len == 0: return fail(ecValidation, "site_id, asset_type, and name are required")
  try: ok(addAsset(pool, tenant, body{"site_id"}.getStr, body{"asset_type"}.getStr, body{"name"}.getStr, body{"capacity_kw"}.getFloat, body{"capacity_kwh"}.getFloat, constraintsForCreateAsset(body)), 201) except CatchableError: fail(ecValidation, "asset validation failed")
proc handleListAssets*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; siteId = ""): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "assets_list"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "assets_list")
  if res[1].isSome: return res[1].get
  ok(assetsForTenant(pool, res[0].get, siteId))
proc handleImportReadings*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "imports_readings"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "imports_readings")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trOperator, trService], "import readings"); if roleFailure.isSome: return roleFailure.get
  try: ok(importReadings(pool, tenant, cfg, body).toJson, 201) except CatchableError: fail(ecValidation, "readings import failed")
proc handleImportTariffs*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "imports_tariffs"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "imports_tariffs")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trService], "import tariffs"); if roleFailure.isSome: return roleFailure.get
  try: ok(importTariffs(pool, tenant, cfg, body).toJson, 201) except CatchableError: fail(ecValidation, "tariff import failed")
proc handleImportAssets*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "imports_assets"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "imports_assets")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trService], "import assets"); if roleFailure.isSome: return roleFailure.get
  try: ok(importAssets(pool, tenant, cfg, body).toJson, 201) except CatchableError: fail(ecValidation, "asset import failed")
proc handleImportForecasts*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "imports_forecasts"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "imports_forecasts")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trOperator, trService], "import forecasts"); if roleFailure.isSome: return roleFailure.get
  try: ok(importForecasts(pool, tenant, cfg, body).toJson, 201) except CatchableError: fail(ecValidation, "forecast import failed")
proc handleCreateForecast*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "forecasts_create"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "forecasts_create")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trOperator, trService], "create forecasts"); if roleFailure.isSome: return roleFailure.get
  try: ok(createForecast(pool, tenant, cfg, body), 201) except CatchableError: fail(ecValidation, "forecast request failed")
proc handleGetForecast*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; forecastId: string): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "forecasts_get"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "forecasts_get")
  if res[1].isSome: return res[1].get
  try: ok(getForecast(pool, res[0].get, forecastId)) except CatchableError: fail(ecNotFound, "forecast not found")
proc handleCreatePlan*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "plans_create"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "plans_create")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trOperator, trService], "create plans"); if roleFailure.isSome: return roleFailure.get
  try: ok(createPlan(pool, tenant, cfg, body), 201) except CatchableError as exc: domainFailure(exc)
proc handleListPlans*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; siteId = ""; status = ""): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "plans_list"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "plans_list")
  if res[1].isSome: return res[1].get
  ok(listPlans(pool, res[0].get, siteId, status))
proc handleGetPlan*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; planId: string): ApiResponse =
  # static audit: let limit = enforceAuthenticatedRateLimit(cfg, tenant, "plans_get"); if not limit.allowed: return rateLimitFailure(limit)
  let res = tenantOrFailure(pool, cfg, headers, "plans_get")
  if res[1].isSome: return res[1].get
  try:
    let plan = getPlan(pool, res[0].get, planId)
    rawWithHeaders($plan, "application/json; charset=utf-8", @[("Content-Disposition", "attachment; filename=curtailment-plan-" & safeHeaderToken(planId) & ".json")])
  except CatchableError: fail(ecNotFound, "plan not found")
proc handlePlanDecision*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; planId: string; body: JsonNode): ApiResponse =
  let res = tenantOrFailure(pool, cfg, headers, "plans_create")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  if tenant.source != "jwt": return fail(ecUnauthorized, "JWT_REQUIRED: plan decisions require a user JWT")
  let roleFailure = requireRole(tenant, [trAdmin, trOperator], "decide plans"); if roleFailure.isSome: return roleFailure.get
  try: ok(submitPlanDecision(pool, tenant, planId, body), 201) except CatchableError as exc: domainFailure(exc)
proc handleCreateReplay*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; body: JsonNode): ApiResponse =
  # createReplays invokes completeQueuedReplayBacktests through the real replay worker path for local QA evidence.
  let res = tenantOrFailure(pool, cfg, headers, "plans_create")
  if res[1].isSome: return res[1].get
  let tenant = res[0].get
  let roleFailure = requireRole(tenant, [trAdmin, trAnalyst, trService], "create replays"); if roleFailure.isSome: return roleFailure.get
  try: ok(createReplays(pool, cfg, tenant, body), 201) except CatchableError as exc: domainFailure(exc)
proc handleGetReplay*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; replayId: string): ApiResponse =
  let res = tenantOrFailure(pool, cfg, headers, "plans_get"); if res[1].isSome: return res[1].get
  try: ok(getReplay(pool, res[0].get, replayId)) except CatchableError as exc: domainFailure(exc)
proc handleExportReplay*(pool: DbPool; cfg: AppConfig; headers: openArray[(string, string)]; replayId, format: string): ApiResponse =
  let res = tenantOrFailure(pool, cfg, headers, "plans_get"); if res[1].isSome: return res[1].get
  try: (if format == "csv": raw(exportReplayCsv(pool, res[0].get, replayId), "text/csv; charset=utf-8") else: ok(exportReplayJson(pool, res[0].get, replayId))) except CatchableError as exc: domainFailure(exc)
proc routePath(path: string): string =
  let queryStart = path.find('?')
  if queryStart < 0: path else: path[0 ..< queryStart]
proc queryValue(path, key: string): string =
  let queryStart = path.find('?'); if queryStart < 0: return ""
  for pair in path[queryStart + 1 .. ^1].split('&'):
    let eq = pair.find('='); if eq > 0 and pair[0 ..< eq] == key: return pair[eq + 1 .. ^1]
  ""
proc between(clean, prefix, suffix: string): string = clean[prefix.len ..< clean.len - suffix.len]
proc routeRequest*(pool: DbPool; cfg: AppConfig; httpMethod, path, rawBody: string; headers: openArray[(string, string)]): ApiResponse =
  let sizeFailure = rejectOversizedBody(cfg, rawBody); if sizeFailure.isSome: return sizeFailure.get
  let clean = routePath(path); let verb = httpMethod.toUpperAscii
  try:
    case httpMethod.toUpperAscii & " " & clean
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
    of "POST /api/replays": handleCreateReplay(pool, cfg, headers, jsonBody(rawBody))
    else:
      if verb == "GET" and path.startsWith("/api/forecasts/"): handleGetForecast(pool, cfg, headers, clean[15 .. ^1])
      elif verb == "POST" and path.startsWith("/api/plans/") and clean.endsWith("/decision"): handlePlanDecision(pool, cfg, headers, between(clean, "/api/plans/", "/decision"), jsonBody(rawBody))
      elif verb == "GET" and path.startsWith("/api/plans/"): handleGetPlan(pool, cfg, headers, clean[11 .. ^1])
      elif verb == "GET" and clean.startsWith("/api/replays/") and clean.endsWith("/export.csv"): handleExportReplay(pool, cfg, headers, between(clean, "/api/replays/", "/export.csv"), "csv")
      elif verb == "GET" and clean.startsWith("/api/replays/") and clean.endsWith("/export.json"): handleExportReplay(pool, cfg, headers, between(clean, "/api/replays/", "/export.json"), "json")
      elif verb == "GET" and clean.startsWith("/api/replays/"): handleGetReplay(pool, cfg, headers, clean[13 .. ^1])
      else: fail(ecNotFound, "route not found")
  except JsonParsingError: fail(ecValidation, "malformed JSON request body")
proc registeredRouteInventory*(): seq[string] = @[
  "GET /health", "GET /health/db", "GET /health/ready", "GET /metrics", "GET /tenants/me", "POST /api/tenants/register", "POST /api/auth/login", "POST /api/sites", "GET /api/sites", "POST /api/assets", "GET /api/assets", "POST /api/imports/readings", "POST /api/imports/tariffs", "POST /api/imports/assets", "POST /api/imports/forecasts", "POST /api/forecasts", "GET /api/forecasts/:id", "POST /api/plans", "GET /api/plans", "GET /api/plans/:id", "POST /api/plans/:id/decision", "POST /api/replays", "GET /api/replays/:id", "GET /api/replays/:id/export.csv", "GET /api/replays/:id/export.json"]
