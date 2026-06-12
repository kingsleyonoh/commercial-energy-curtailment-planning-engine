import std/[json, options, strutils, tables, unittest]
import ../../src/config
import ../../src/auth/tenant_context
import ../../src/integrations/[events_outbox, iot_nats_adapter, notification_hub_adapter, workflow_engine_adapter]
import ../../src/ui/[page_context, routes]

suite "phase 3 optional integration adapters":
  test "optional IoT defaults disabled and reports fixture-backed disabled health":
    let cfg = loadConfig()
    check cfg.features.iotEnabled == false
    let health = iotHealth(cfg, @[%*{"sensor_id": "fixture-meter", "kw": 42.5}])
    check health.integration == "iot_sensor_data_aggregator"
    check health.status == "disabled"
    check health.degraded == true
    check health.fixtureCount == 1
    check health.message.contains("IOT_ENABLED=false")

  test "enabled IoT without local fixture reports degraded instead of blocking core planning":
    var cfg = loadConfig()
    cfg.features.iotEnabled = true
    cfg.integrations.natsUrl = "nats://localhost:4222"
    let health = iotHealth(cfg, @[])
    check health.status == "degraded"
    check health.degraded == true
    check health.message.contains("recorded fixtures")

  test "notification hub adapter builds POST /api/events with api key header and tenant envelope":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    var cfg = loadConfig()
    cfg.features.notificationHubEnabled = true
    cfg.integrations.notificationHubUrl = "http://localhost:3847/root/"
    cfg.integrations.notificationHubApiKey = "fake_key_notification"
    let event = buildOutboxEvent(ctx, "energy.plan_expired", "evt-1", odNotificationHub, %*{"plan_id": "plan-a"})
    let request = buildNotificationHubRequest(cfg, event)
    check request.method == "POST"
    check request.url == "http://localhost:3847/root/api/events"
    check request.headers["X-API-Key"] == "fake_key_notification"
    check request.body["tenant_id"].getStr == "tenant-a"
    check request.body["event_type"].getStr == "energy.plan_expired"
    check request.body["event_id"].getStr == "evt-1"
    check request.body["payload"]["plan_id"].getStr == "plan-a"

  test "outbox retry plan is retry-safe and dead-letters after max attempts":
    check classifyOutboxDelivery(503, 1, 3).status == "retrying"
    check classifyOutboxDelivery(503, 3, 3).status == "dead_letter"
    check classifyOutboxDelivery(202, 2, 3).status == "sent"
    check classifyOutboxDelivery(400, 1, 3).status == "dead_letter"

  test "workflow engine adapter builds manual trigger and polling requests with idempotency metadata":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    var cfg = loadConfig()
    cfg.features.workflowEngineEnabled = true
    cfg.integrations.workflowEngineUrl = "http://localhost:3851"
    cfg.integrations.workflowEngineApiKey = "fake_key_workflow"
    cfg.integrations.workflowPlanApprovalId = "wf-plan-approval"
    let trigger = buildWorkflowTriggerRequest(cfg, ctx, "wf-plan-approval", "plan-123", %*{"plan_id": "plan-123"})
    check trigger.method == "POST"
    check trigger.url == "http://localhost:3851/api/workflows/wf-plan-approval/triggers/manual"
    check trigger.headers["X-API-Key"] == "fake_key_workflow"
    check trigger.body["metadata"]["tenant_id"].getStr == "tenant-a"
    check trigger.body["metadata"]["idempotency_key"].getStr == "tenant-a:wf-plan-approval:plan-123"
    let poll = buildWorkflowStatusRequest(cfg, "run-789")
    check poll.method == "GET"
    check poll.url == "http://localhost:3851/api/workflow-runs/run-789"

  test "integration settings UI shows degradation banner and disabled controls without hard blocking":
    let ctx = TenantContext(tenantId: "tenant-a", tenantName: "Tenant A", userId: none(string), role: trAuditor, source: "jwt")
    let model = IntegrationUiContext(integrations: %*[
      {"integration": "iot_sensor_data_aggregator", "enabled": false, "status": "disabled", "last_checked_at": "", "config": {}},
      {"integration": "notification_hub", "enabled": true, "status": "degraded", "last_checked_at": "2026-06-12T00:00:00Z", "config": {}}
    ])
    let html = renderIntegrations(ctx, model)
    check html.contains("Disabled integrations never block core planning")
    check html.contains("degraded")
    check html.contains("disabled")
    check html.contains("Admin required")
    check html.contains("aria-disabled=\"true\"")
