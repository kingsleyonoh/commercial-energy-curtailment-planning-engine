import std/[json, strformat, strutils]
import config
import db/db_pool
import api/errors
import api/routes
import mummy, mummy/routers

const BoundApiRoutes = [
  "GET /tenants/me", "POST /api/tenants/register", "POST /api/auth/login",
  "POST /api/sites", "GET /api/sites", "POST /api/assets", "GET /api/assets",
  "POST /api/imports/readings", "POST /api/imports/tariffs",
  "POST /api/imports/assets", "POST /api/imports/forecasts",
  "POST /api/forecasts", "GET /api/forecasts/:id",
  "POST /api/plans", "GET /api/plans", "GET /api/plans/:id"]

proc healthResponse*(): JsonNode = %*{"ok": true}

proc readinessResponse*(cfg: AppConfig): JsonNode =
  %*{"ok": true, "mode": $cfg.appMode, "integrations": {
    "iot_enabled": cfg.features.iotEnabled,
    "notification_hub_enabled": cfg.features.notificationHubEnabled,
    "workflow_engine_enabled": cfg.features.workflowEngineEnabled
  }}

proc responseHeaders(): seq[(string, string)] =
  @[("Content-Type", "application/json; charset=utf-8")]

proc toMummyResponse(request: Request; response: ApiResponse) =
  request.respond(response.status, responseHeaders(), $response.body)

proc requestHeaders(request: Request): seq[(string, string)] =
  for key, value in request.headers: result.add((key, value))

proc bindApiRoutes(router: var Router; pool: DbPool; cfg: AppConfig) =
  router.get("/tenants/me", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "GET", "/tenants/me", "", request.requestHeaders())))
  router.post("/api/tenants/register", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/tenants/register", request.body, request.requestHeaders())))
  router.post("/api/auth/login", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/auth/login", request.body, request.requestHeaders())))
  router.post("/api/sites", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/sites", request.body, request.requestHeaders())))
  router.get("/api/sites", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "GET", "/api/sites", "", request.requestHeaders())))
  router.post("/api/assets", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/assets", request.body, request.requestHeaders())))
  router.get("/api/assets", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "GET", "/api/assets", "", request.requestHeaders())))
  router.post("/api/imports/readings", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/imports/readings", request.body, request.requestHeaders())))
  router.post("/api/imports/tariffs", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/imports/tariffs", request.body, request.requestHeaders())))
  router.post("/api/imports/assets", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/imports/assets", request.body, request.requestHeaders())))
  router.post("/api/imports/forecasts", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/imports/forecasts", request.body, request.requestHeaders())))
  router.post("/api/forecasts", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/forecasts", request.body, request.requestHeaders())))
  router.get("/api/forecasts/@id", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "GET", "/api/forecasts/" & request.pathParams["id"], "", request.requestHeaders())))
  router.post("/api/plans", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "POST", "/api/plans", request.body, request.requestHeaders())))
  router.get("/api/plans", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "GET", "/api/plans", "", request.requestHeaders())))
  router.get("/api/plans/@id", proc(request: Request) =
    request.toMummyResponse(routeRequest(pool, cfg, "GET", "/api/plans/" & request.pathParams["id"], "", request.requestHeaders())))

proc runWeb*(cfg: AppConfig) =
  let pool = newDbPool(cfg)
  pool.start()
  var router: Router
  router.get("/health", proc(request: Request) = request.respond(200, responseHeaders(), $healthResponse()))
  router.get("/ready", proc(request: Request) = request.respond(200, responseHeaders(), $readinessResponse(cfg)))
  bindApiRoutes(router, pool, cfg)
  echo fmt"Commercial Energy Planner listening on port {cfg.port}"
  echo fmt"Registered API routes: {registeredRouteInventory().len}"
  doAssert BoundApiRoutes.len == registeredRouteInventory().len
  serve(router, Port(cfg.port))

proc runWorker*(cfg: AppConfig) =
  echo fmt"Commercial Energy Planner worker starting with DB pool size {cfg.dbPoolSize}"

when isMainModule:
  let cfg = loadConfig()
  requireProductionSecrets(cfg)
  case cfg.appMode
  of amWeb: runWeb(cfg)
  of amWorker: runWorker(cfg)
