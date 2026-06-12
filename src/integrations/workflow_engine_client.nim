import std/[httpclient, json, strutils]
import ../config

proc workflowEndpoint(cfg: AppConfig; payload: JsonNode): string =
  let workflowId = if payload.hasKey("workflow_id"): payload{"workflow_id"}.getStr else: cfg.integrations.workflowPeakRiskId
  if workflowId.len == 0:
    raise newException(ValueError, "Workflow Engine enabled but workflow id is missing")
  cfg.integrations.workflowEngineUrl.strip(leading=false, chars={'/'}) & "/api/workflows/" & workflowId & "/triggers/manual"

proc postWorkflowTrigger*(cfg: AppConfig; tenantId, sourceId: string; payload: JsonNode): int =
  if not cfg.features.workflowEngineEnabled:
    return 204
  if cfg.integrations.workflowEngineUrl.len == 0 or cfg.integrations.workflowEngineApiKey.len == 0:
    raise newException(ValueError, "Workflow Engine enabled but URL/API key is missing")
  let workflowId = if payload.hasKey("workflow_id"): payload{"workflow_id"}.getStr else: cfg.integrations.workflowPeakRiskId
  let client = newHttpClient(timeout = 500)
  defer: client.close()
  let envelope = %*{"payload": payload, "metadata": {"tenant_id": tenantId, "workflow_id": workflowId, "source_id": sourceId, "idempotency_key": tenantId & ":" & workflowId & ":" & sourceId}}
  let headers = newHttpHeaders({"Content-Type": "application/json", "X-API-Key": cfg.integrations.workflowEngineApiKey})
  let response = client.request(workflowEndpoint(cfg, payload), httpMethod = HttpPost, body = $envelope, headers = headers)
  result = response.code.int
  if result < 200 or result >= 300:
    raise newException(IOError, "Workflow Engine trigger failed with HTTP " & $result)
