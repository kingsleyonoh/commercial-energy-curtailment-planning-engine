import std/[httpclient, json]
import ../config
import http_safety

proc resolveWorkflowId(cfg: AppConfig; payload: JsonNode): string =
  let rawId = if not payload.isNil and payload.kind == JObject and payload.hasKey("workflow_id"):
    payload{"workflow_id"}.getStr
  else:
    cfg.integrations.workflowPeakRiskId
  if rawId.len == 0:
    raise newException(ValueError, "Workflow Engine enabled but workflow id is missing")
  validatePathSegment(rawId, "workflow_id")

proc postWorkflowTrigger*(cfg: AppConfig; tenantId, sourceId: string; payload: JsonNode;
    timeoutMs = DefaultIntegrationHttpTimeoutMs): int =
  if not cfg.features.workflowEngineEnabled:
    return 204
  if cfg.integrations.workflowEngineUrl.len == 0 or cfg.integrations.workflowEngineApiKey.len == 0:
    raise newException(ValueError, "Workflow Engine enabled but URL/API key is missing")
  let workflowId = resolveWorkflowId(cfg, payload)
  let endpoint = joinIntegrationUrl(cfg.integrations.workflowEngineUrl,
    "/api/workflows/" & workflowId & "/triggers/manual", "WORKFLOW_ENGINE_URL")
  let apiKey = validateHeaderValue(cfg.integrations.workflowEngineApiKey, "WORKFLOW_ENGINE_API_KEY")
  let client = newHttpClient(timeout = clampIntegrationTimeoutMs(timeoutMs), maxRedirects = 0)
  defer: client.close()
  let envelope = %*{"payload": payload, "metadata": {"tenant_id": tenantId, "workflow_id": workflowId, "source_id": sourceId, "idempotency_key": tenantId & ":" & workflowId & ":" & sourceId}}
  let headers = newHttpHeaders({"Content-Type": "application/json", "X-API-Key": apiKey})
  let response = client.request(endpoint, httpMethod = HttpPost, body = $envelope, headers = headers)
  result = response.code.int
  if result < 200 or result >= 300:
    raise newException(IOError, "Workflow Engine trigger failed with HTTP " & $result)
