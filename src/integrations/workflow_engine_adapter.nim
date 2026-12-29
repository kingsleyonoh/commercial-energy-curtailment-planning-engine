import std/[json, tables]
import ../auth/tenant_context
import ../config
import notification_hub_adapter
import http_safety

proc ensureWorkflowEngineReady(cfg: AppConfig): string =
  if not cfg.features.workflowEngineEnabled:
    raise newException(ValueError, "WORKFLOW_ENGINE_ENABLED=false")
  if cfg.integrations.workflowEngineApiKey.len == 0:
    raise newException(ValueError, "WORKFLOW_ENGINE_API_KEY is required when Workflow Engine is enabled")
  validateHeaderValue(cfg.integrations.workflowEngineApiKey, "WORKFLOW_ENGINE_API_KEY")

proc buildWorkflowTriggerRequest*(cfg: AppConfig; ctx: TenantContext; workflowId, sourceId: string; payload: JsonNode): IntegrationHttpRequest =
  let apiKey = ensureWorkflowEngineReady(cfg)
  let safeWorkflowId = validatePathSegment(workflowId, "workflowId")
  if sourceId.len == 0:
    raise newException(ValueError, "workflowId and sourceId are required")
  IntegrationHttpRequest(`method`: "POST",
    url: joinIntegrationUrl(cfg.integrations.workflowEngineUrl,
      "/api/workflows/" & safeWorkflowId & "/triggers/manual", "WORKFLOW_ENGINE_URL"),
    headers: {"X-API-Key": apiKey, "Content-Type": "application/json"}.toTable,
    body: %*{"payload": payload, "metadata": {"tenant_id": ctx.tenantId, "workflow_id": safeWorkflowId,
      "source_id": sourceId, "idempotency_key": ctx.tenantId & ":" & safeWorkflowId & ":" & sourceId}})

proc buildWorkflowStatusRequest*(cfg: AppConfig; runId: string): IntegrationHttpRequest =
  let apiKey = ensureWorkflowEngineReady(cfg)
  let safeRunId = validatePathSegment(runId, "runId")
  IntegrationHttpRequest(`method`: "GET",
    url: joinIntegrationUrl(cfg.integrations.workflowEngineUrl,
      "/api/workflow-runs/" & safeRunId, "WORKFLOW_ENGINE_URL"),
    headers: {"X-API-Key": apiKey}.toTable, body: newJObject())
