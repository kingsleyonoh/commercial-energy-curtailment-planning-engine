import std/[json, options, strformat, strutils]
import config
import db/db_pool
import auth/[jwt, tenant_context]
import api/errors
import api/routes
import jobs/job_runner
import ui/routes as ui_routes
import ui/page_context
import mummy, mummy/routers

const BoundApiRoutes = [
  "GET /tenants/me", "POST /api/tenants/register", "POST /api/auth/login",
  "POST /api/sites", "GET /api/sites", "POST /api/assets", "GET /api/assets",
  "POST /api/imports/readings", "POST /api/imports/tariffs",
  "POST /api/imports/assets", "POST /api/imports/forecasts",
  "POST /api/forecasts", "GET /api/forecasts/:id",
  "POST /api/plans", "GET /api/plans", "GET /api/plans/:id"]

const BoundUiRoutes = ["GET /", "GET /imports", "GET /assets", "GET /tariffs", "GET /plans/:id"]

proc healthResponse*(): JsonNode = %*{"ok": true}

proc readinessResponse*(cfg: AppConfig): JsonNode =
  %*{"ok": true, "mode": $cfg.appMode, "integrations": {
    "iot_enabled": cfg.features.iotEnabled,
    "notification_hub_enabled": cfg.features.notificationHubEnabled,
    "workflow_engine_enabled": cfg.features.workflowEngineEnabled
  }}

proc responseHeaders(extra: openArray[(string, string)] = []): seq[(string, string)] =
  result = @[("Content-Type", "application/json; charset=utf-8")]
  for header in extra: result.add(header)

proc toMummyResponse(request: Request; response: ApiResponse) =
  request.respond(response.status, responseHeaders(response.headers), $response.body)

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

proc cookieValue(headers: openArray[(string, string)]; key: string): string =
  for (name, value) in headers:
    if name.toLowerAscii == "cookie":
      for pair in value.split(';'):
        let clean = pair.strip
        if clean.startsWith(key & "="): return clean[(key.len + 1) .. ^1]
  ""

proc uiAuthContext(cfg: AppConfig; headers: openArray[(string, string)]): Option[TenantContext] =
  for (name, value) in headers:
    if name.toLowerAscii == "authorization" and value.startsWith("Bearer "):
      return verifyJwt(cfg, value[7 .. ^1])
  let token = cookieValue(headers, "tenant_jwt")
  if token.len > 0: return verifyJwt(cfg, token)
  none(TenantContext)

proc withUiContext(request: Request; cfg: AppConfig; handler: proc(ctx: TenantContext): string {.gcsafe.}) {.gcsafe.} =
  {.cast(gcsafe).}:
    let ctx = uiAuthContext(cfg, request.requestHeaders())
    if ctx.isNone: respondHtml(request, 401, ui_routes.renderAuthRequired())
    else: respondHtml(request, 200, handler(ctx.get))

proc bindUiRoutes(router: var Router; pool: DbPool; cfg: AppConfig) =
  router.get("/", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext): string {.gcsafe.} = ui_routes.renderDashboard(ctx, loadDashboardContext(pool, ctx))))
  router.get("/imports", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext): string {.gcsafe.} = ui_routes.renderImports(ctx, loadImportsContext(pool, ctx))))
  router.get("/assets", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext): string {.gcsafe.} = ui_routes.renderAssets(ctx, loadAdminContext(pool, ctx))))
  router.get("/tariffs", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext): string {.gcsafe.} = ui_routes.renderTariffs(ctx, loadAdminContext(pool, ctx))))
  router.get("/plans/@id", proc(request: Request) {.gcsafe.} =
    withUiContext(request, cfg, proc(ctx: TenantContext): string {.gcsafe.} = ui_routes.renderPlanDetail(ctx, request.pathParams["id"], loadPlanContext(pool, ctx, request.pathParams["id"]))))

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

proc runWeb*(cfg: AppConfig) =
  let pool = newDbPool(cfg)
  pool.start()
  var router: Router
  router.get("/health", proc(request: Request) {.gcsafe.} = respondJson(request, 200, healthResponse()))
  router.get("/ready", proc(request: Request) {.gcsafe.} = respondJson(request, 200, readinessResponse(cfg)))
  bindUiRoutes(router, pool, cfg)
  bindApiRoutes(router, pool, cfg)
  echo fmt"Commercial Energy Planner listening on port {cfg.port}"
  echo fmt"Registered API routes: {registeredRouteInventory().len}"
  echo fmt"Registered UI routes: {BoundUiRoutes.len}"
  doAssert BoundApiRoutes.len == registeredRouteInventory().len
  let server = newServer(router.toHandler)
  server.serve(Port(cfg.port), "0.0.0.0")

proc runWorker*(cfg: AppConfig) =
  let pool = newDbPool(cfg)
  pool.start()
  echo fmt"Commercial Energy Planner worker starting with DB pool size {cfg.dbPoolSize}"
  runWorkerLoop(pool, cfg)

when isMainModule:
  let cfg = loadConfig()
  requireProductionSecrets(cfg)
  case cfg.appMode
  of amWeb: runWeb(cfg)
  of amWorker: runWorker(cfg)
