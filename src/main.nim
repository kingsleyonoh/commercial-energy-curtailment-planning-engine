import std/[json, options, strformat, strutils]
import config
import db/db_pool
import auth/[api_keys, jwt, tenant_context]
import api/[errors, request_guards, routes]
import jobs/job_runner
import observability/[health, logging, metrics]
import ui/routes as ui_routes
import ui/page_context
import services/ui_admin_commands
import mummy, mummy/routers
const BoundApiRoutes = ["GET /health", "GET /health/db", "GET /health/ready", "GET /metrics", "GET /tenants/me", "POST /api/tenants/register", "POST /api/auth/login", "POST /api/sites", "GET /api/sites", "POST /api/assets", "GET /api/assets", "POST /api/imports/readings", "POST /api/imports/tariffs", "POST /api/imports/assets", "POST /api/imports/forecasts", "POST /api/forecasts", "GET /api/forecasts/:id", "POST /api/plans", "GET /api/plans", "GET /api/plans/:id", "POST /api/plans/:id/decision", "POST /api/replays", "GET /api/replays/:id", "GET /api/replays/:id/export.csv", "GET /api/replays/:id/export.json"]
const BoundUiRoutes = ["GET /", "GET /imports", "GET /assets", "GET /tariffs", "GET /plans/:id",
  "GET /replay", "GET /settings/integrations", "GET /settings",
  "POST /ui/assets/:id/update", "POST /ui/assets/:id/activate", "POST /ui/assets/:id/retire",
  "POST /ui/tariffs/:id/update", "POST /ui/tariffs/:id/activate", "POST /ui/tariffs/:id/retire",
  "POST /ui/integrations/:name/update", "POST /ui/settings/identity",
  "POST /ui/settings/users/invite"]
proc healthResponse*(): JsonNode = %*{"ok": true}
proc responseHeaders(extra: openArray[(string, string)] = []): seq[(string, string)] =
  var hasContentType = false
  for (name, _) in extra:
    if name.toLowerAscii == "content-type": hasContentType = true
  if not hasContentType: result.add(("Content-Type", "application/json; charset=utf-8"))
  for header in extra: result.add(header)
proc toMummyResponse(request: Request; response: ApiResponse) =
  let body = if response.rawBody.len > 0: response.rawBody else: $response.body
  request.respond(response.status, responseHeaders(response.headers), body)
proc requestHeaders(request: Request): seq[(string, string)] =
  for header in request.headers: result.add(header)
proc respondRouted(request: Request; pool: DbPool; cfg: AppConfig; httpMethod, path, rawBody: string) {.gcsafe.} =
  {.cast(gcsafe).}:
    request.toMummyResponse(routeRequest(pool, cfg, httpMethod, path, rawBody, request.requestHeaders()))
proc respondJson(request: Request; status: int; body: JsonNode) {.gcsafe.} =
  {.cast(gcsafe).}:
    request.respond(status, responseHeaders(), $body)
proc respondHtml(request: Request; status: int; body: string) {.gcsafe.} =
  {.cast(gcsafe).}:
    request.respond(status, @[("Content-Type", "text/html; charset=utf-8")], body)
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
proc hexValue(ch: char): int =
  if ch in {'0'..'9'}: ord(ch) - ord('0')
  elif ch in {'a'..'f'}: ord(ch) - ord('a') + 10
  elif ch in {'A'..'F'}: ord(ch) - ord('A') + 10
  else: -1
proc decodeFormComponent(value: string): string =
  var i = 0
  while i < value.len:
    if value[i] == '+':
      result.add(' ')
      inc i
    elif value[i] == '%' and i + 2 < value.len:
      let hi = hexValue(value[i + 1])
      let lo = hexValue(value[i + 2])
      if hi >= 0 and lo >= 0:
        result.add(chr(hi * 16 + lo))
        i += 3
      else:
        result.add(value[i])
        inc i
    else:
      result.add(value[i])
      inc i
proc parseFormBody(rawBody: string): JsonNode =
  result = newJObject()
  for pair in rawBody.split('&'):
    if pair.len == 0: continue
    let eq = pair.find('=')
    if eq < 0: result[decodeFormComponent(pair)] = %""
    else: result[decodeFormComponent(pair[0 ..< eq])] = %decodeFormComponent(pair[eq + 1 .. ^1])
proc formField(form: JsonNode; key: string): string =
  if form.hasKey(key): form{key}.getStr else: ""
proc uiAuthContext(cfg: AppConfig; headers: openArray[(string, string)]): Option[TenantContext]
proc csrfSubject(ctx: TenantContext): string =
  if ctx.userId.isSome: ctx.userId.get else: ctx.source
proc csrfToken*(cfg: AppConfig; ctx: TenantContext): string =
  hmacSha256("csrf:" & ctx.tenantId & ":" & csrfSubject(ctx), cfg)
proc requireUiCsrf(cfg: AppConfig; ctx: TenantContext; headers: openArray[(string, string)]; form: JsonNode): bool =
  let supplied = if form.hasKey("csrf_token"): form{"csrf_token"}.getStr else: headers.headerValue("X-CSRF-Token")
  supplied.len > 0 and constantTimeEquals(supplied, csrfToken(cfg, ctx))
proc respondUiCommand(request: Request; pool: DbPool; cfg: AppConfig; message: string;
    action: proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.}) {.gcsafe.} =
  {.cast(gcsafe).}:
    let headers = request.requestHeaders()
    let ctx = uiAuthContext(cfg, headers)
    if ctx.isNone:
      respondHtml(request, 401, ui_routes.renderAuthRequired())
    elif not ctx.get.hasRole([trAdmin]):
      respondHtml(request, 403, ui_routes.renderCommandError("admin role required"))
    elif bodyExceedsLimit(cfg, request.body):
      respondHtml(request, 413, ui_routes.renderCommandError("request body exceeds MAX_UPLOAD_BYTES"))
    else:
      try:
        let form = parseFormBody(request.body)
        if not requireUiCsrf(cfg, ctx.get, headers, form):
          respondHtml(request, 403, ui_routes.renderCommandError("CSRF token invalid or missing"))
        else:
          respondHtml(request, 200, ui_routes.renderCommandStatus(message, action(ctx.get, form)))
      except CatchableError as exc:
        respondHtml(request, 400, ui_routes.renderCommandError(sanitizeLogText(exc.msg)))
proc uiAuthContext(cfg: AppConfig; headers: openArray[(string, string)]): Option[TenantContext] =
  for (name, value) in headers:
    if name.toLowerAscii == "authorization" and value.startsWith("Bearer "):
      return verifyJwt(cfg, value[7 .. ^1])
  let token = cookieValue(headers, "tenant_jwt")
  if token.len > 0: return verifyJwt(cfg, token)
  none(TenantContext)
proc withUiContext(request: Request; cfg: AppConfig; handler: proc(ctx: TenantContext; csrfToken: string): string {.gcsafe.}) {.gcsafe.} =
  {.cast(gcsafe).}:
    let ctx = uiAuthContext(cfg, request.requestHeaders())
    if ctx.isNone: respondHtml(request, 401, ui_routes.renderAuthRequired())
    else: respondHtml(request, 200, handler(ctx.get, csrfToken(cfg, ctx.get)))
proc bindUiPageRoutes(router: var Router; pool: DbPool; cfg: AppConfig) =
  router.get("/", proc(request: Request) {.gcsafe.} =
    {.cast(gcsafe).}:
      let ctx = uiAuthContext(cfg, request.requestHeaders())
      if ctx.isNone:
        respondHtml(request, 200, ui_routes.renderPublicHome())
      else:
        respondHtml(request, 200, ui_routes.renderDashboard(ctx.get, loadDashboardContext(pool, ctx.get))))
  router.get("/imports", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext; token: string): string {.gcsafe.} = ui_routes.renderImports(ctx, loadImportsContext(pool, ctx), token)))
  router.get("/assets", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext; token: string): string {.gcsafe.} = ui_routes.renderAssets(ctx, loadAdminContext(pool, ctx), token)))
  router.get("/tariffs", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext; token: string): string {.gcsafe.} = ui_routes.renderTariffs(ctx, loadAdminContext(pool, ctx), token)))
  router.get("/plans/@id", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext; token: string): string {.gcsafe.} = ui_routes.renderPlanDetail(ctx, request.pathParams["id"], loadPlanContext(pool, ctx, request.pathParams["id"]), token)))
  router.get("/replay", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext; token: string): string {.gcsafe.} = ui_routes.renderReplay(ctx, loadReplayContext(pool, ctx), token)))
  router.get("/settings/integrations", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext; token: string): string {.gcsafe.} = ui_routes.renderIntegrations(ctx, loadIntegrationContext(pool, cfg, ctx), token)))
  router.get("/settings", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext; token: string): string {.gcsafe.} = ui_routes.renderSettings(ctx, loadSettingsContext(pool, cfg, ctx), token)))
proc bindAssetCommandRoutes(router: var Router; pool: DbPool; cfg: AppConfig) =
  router.post("/ui/assets/@id/update", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "Asset updated", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      updateAssetForUi(pool, ctx, request.pathParams["id"], form.formField("name"), form.formField("status"), form.formField("capacity_kw"), form.formField("capacity_kwh"), form.formField("constraints"))))
  router.post("/ui/assets/@id/activate", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "Asset activated", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      setAssetStatusForUi(pool, ctx, request.pathParams["id"], "active")))
  router.post("/ui/assets/@id/retire", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "Asset retired", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      setAssetStatusForUi(pool, ctx, request.pathParams["id"], "inactive")))
proc bindTariffCommandRoutes(router: var Router; pool: DbPool; cfg: AppConfig) =
  router.post("/ui/tariffs/@id/update", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "Tariff updated", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      updateTariffForUi(pool, ctx, request.pathParams["id"], form.formField("name"), form.formField("tariff_type"), form.formField("currency"), form.formField("status"), form.formField("rules"))))
  router.post("/ui/tariffs/@id/activate", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "Tariff activated", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      setTariffStatusForUi(pool, ctx, request.pathParams["id"], "active")))
  router.post("/ui/tariffs/@id/retire", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "Tariff retired", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      setTariffStatusForUi(pool, ctx, request.pathParams["id"], "retired")))
proc bindSettingsCommandRoutes(router: var Router; pool: DbPool; cfg: AppConfig) =
  router.post("/ui/integrations/@name/update", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "Integration saved", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      setIntegrationForUi(pool, ctx, request.pathParams["name"], form.formField("enabled"), form.formField("config"))))
  router.post("/ui/settings/identity", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "Tenant identity saved", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      updateTenantIdentityForUi(pool, ctx, form.formField("display_name"), form.formField("contact"))))
  router.post("/ui/settings/users/invite", proc(request: Request) {.gcsafe.} =
    respondUiCommand(request, pool, cfg, "User invited", proc(ctx: TenantContext; form: JsonNode): JsonNode {.gcsafe.} =
      inviteUserForUi(pool, ctx, form.formField("email"), form.formField("name"), form.formField("role"))))
proc bindUiRoutes(router: var Router; pool: DbPool; cfg: AppConfig) =
  bindUiPageRoutes(router, pool, cfg)
  bindAssetCommandRoutes(router, pool, cfg)
  bindTariffCommandRoutes(router, pool, cfg)
  bindSettingsCommandRoutes(router, pool, cfg)
proc bindApiRoutes(router: var Router; pool: DbPool; cfg: AppConfig) =
  router.get("/tenants/me", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "GET", "/tenants/me", ""))
  router.post("/api/tenants/register", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/tenants/register", request.body))
  router.post("/api/auth/login", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/auth/login", request.body))
  router.post("/api/sites", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/sites", request.body))
  router.get("/api/sites", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "GET", "/api/sites", ""))
  router.post("/api/assets", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/assets", request.body))
  router.get("/api/assets", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "GET", "/api/assets", ""))
  router.post("/api/imports/readings", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/imports/readings", request.body))
  router.post("/api/imports/tariffs", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/imports/tariffs", request.body))
  router.post("/api/imports/assets", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/imports/assets", request.body))
  router.post("/api/imports/forecasts", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/imports/forecasts", request.body))
  router.post("/api/forecasts", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/forecasts", request.body))
  router.get("/api/forecasts/@id", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "GET", "/api/forecasts/" & request.pathParams["id"], ""))
  router.post("/api/plans", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "POST", "/api/plans", request.body))
  router.get("/api/plans", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "GET", "/api/plans", ""))
  router.get("/api/plans/@id", proc(request: Request) {.gcsafe.} =
    respondRouted(request, pool, cfg, "GET", "/api/plans/" & request.pathParams["id"], ""))
  router.post("/api/plans/@id/decision", proc(request: Request) {.gcsafe.} = respondRouted(request, pool, cfg, "POST", "/api/plans/" & request.pathParams["id"] & "/decision", request.body))
  router.post("/api/replays", proc(request: Request) {.gcsafe.} = respondRouted(request, pool, cfg, "POST", "/api/replays", request.body))
  router.get("/api/replays/@id", proc(request: Request) {.gcsafe.} = respondRouted(request, pool, cfg, "GET", "/api/replays/" & request.pathParams["id"], ""))
  router.get("/api/replays/@id/export.csv", proc(request: Request) {.gcsafe.} = respondRouted(request, pool, cfg, "GET", "/api/replays/" & request.pathParams["id"] & "/export.csv", ""))
  router.get("/api/replays/@id/export.json", proc(request: Request) {.gcsafe.} = respondRouted(request, pool, cfg, "GET", "/api/replays/" & request.pathParams["id"] & "/export.json", ""))
proc runWeb*(cfg: AppConfig) =
  let pool = newDbPool(cfg)
  pool.start()
  var router: Router
  router.get("/health", proc(request: Request) {.gcsafe.} = respondJson(request, 200, healthResponse()))
  router.get("/health/db", proc(request: Request) {.gcsafe.} = respondJson(request, 200, dbHealthStatus(pool)))
  router.get("/health/ready", proc(request: Request) {.gcsafe.} = respondJson(request, 200, readinessStatus(pool, cfg)))
  router.get("/ready", proc(request: Request) {.gcsafe.} = respondJson(request, 200, readinessStatus(pool, cfg)))
  router.get("/metrics", proc(request: Request) {.gcsafe.} =
    request.respond(200, @[("Content-Type", "text/plain; version=0.0.4; charset=utf-8")], renderPrometheusMetrics(pool)))
  bindUiRoutes(router, pool, cfg)
  bindApiRoutes(router, pool, cfg)
  logInfo("web.start", "Commercial Energy Planner listening", %*{"port": cfg.port})
  logInfo("routes.api", "Registered API routes", %*{"count": registeredRouteInventory().len})
  logInfo("routes.ui", "Registered UI routes", %*{"count": BoundUiRoutes.len})
  doAssert BoundApiRoutes.len == registeredRouteInventory().len
  let server = newServer(router.toHandler)
  server.serve(Port(cfg.port), "0.0.0.0")
proc runWorker*(cfg: AppConfig) =
  let pool = newDbPool(cfg)
  pool.start()
  logInfo("worker.start", "Commercial Energy Planner worker starting", %*{"db_pool_size": cfg.dbPoolSize})
  runWorkerLoop(pool, cfg, cfg.workerOnce)
when isMainModule:
  let cfg = loadConfig()
  requireProductionSecrets(cfg)
  case cfg.appMode
  of amWeb: runWeb(cfg)
  of amWorker: runWorker(cfg)
