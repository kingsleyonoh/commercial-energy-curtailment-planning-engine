import std/[json, strformat]
import config
import api/errors

proc healthResponse*(): JsonNode = %*{"ok": true}

proc readinessResponse*(cfg: AppConfig): JsonNode =
  %*{"ok": true, "mode": $cfg.appMode, "integrations": {
    "iot_enabled": cfg.features.iotEnabled,
    "notification_hub_enabled": cfg.features.notificationHubEnabled,
    "workflow_engine_enabled": cfg.features.workflowEngineEnabled
  }}

proc runWeb*(cfg: AppConfig) =
  echo fmt"Commercial Energy Planner listening on port {cfg.port}"
  echo $healthResponse()

proc runWorker*(cfg: AppConfig) =
  echo fmt"Commercial Energy Planner worker starting with DB pool size {cfg.dbPoolSize}"

when isMainModule:
  let cfg = loadConfig()
  requireProductionSecrets(cfg)
  case cfg.appMode
  of amWeb: runWeb(cfg)
  of amWorker: runWorker(cfg)
