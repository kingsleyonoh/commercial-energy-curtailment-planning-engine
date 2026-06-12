import std/[json, strutils, tables]
import ../auth/tenant_context
import ../config
import notification_hub_adapter

proc joinUrl(base, path: string): string =
  base.strip(leading = false, trailing = true, chars = {'/'}) & path

proc buildWorkflowTriggerRequest*(cfg: AppConfig; ctx: TenantContext; workflowId, sourceId: string; payload: JsonNode): IntegrationHttpRequest =
  if not cfg.features.workflowEngineEnabled:
    raise newException(ValueError, "WORKFLOW_ENGINE_ENABLED=false")
  if cfg.integrations.workflowEngineApiKey.len == 0:
    raise newException(ValueError, "WORKFLOW_ENGINE_API_KEY is required when Workflow Engine is enabled")
  if workflowId.len == 0 or sourceId.len == 0:
    raise newException(ValueError, "workflowId and sourceId are required")
  IntegrationHttpRequest(`method`: "POST", url: joinUrl(cfg.integrations.workflowEngineUrl, "/api/workflows/" & workflowId & "/triggers/manual"),
    headers: {"X-API-Key": cfg.integrations.workflowEngineApiKey, "Content-Type": "application/json"}.toTable,
    body: %*{"payload": payload, "metadata": {"tenant_id": ctx.tenantId, "workflow_id": workflowId,
      "source_id": sourceId, "idempotency_key": ctx.tenantId & ":" & workflowId & ":" & sourceId}})

proc buildWorkflowStatusRequest*(cfg: AppConfig; runId: string): IntegrationHttpRequest =
  if runId.len == 0:
    raise newException(ValueError, "runId is required")
  IntegrationHttpRequest(`method`: "GET", url: joinUrl(cfg.integrations.workflowEngineUrl, "/api/workflow-runs/" & runId),
    headers: {"X-API-Key": cfg.integrations.workflowEngineApiKey}.toTable, body: newJObject())
