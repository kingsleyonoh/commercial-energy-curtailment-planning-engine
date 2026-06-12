import std/[json, strutils, tables]
import ../config
import events_outbox

type
  IntegrationHttpRequest* = object
    `method`*: string
    url*: string
    headers*: Table[string, string]
    body*: JsonNode

  OutboxDeliveryPlan* = object
    status*: string
    retryAfterSeconds*: int
    error*: string

proc joinUrl(base, path: string): string =
  base.strip(leading = false, trailing = true, chars = {'/'}) & path

proc buildNotificationHubRequest*(cfg: AppConfig; event: OutboxEvent): IntegrationHttpRequest =
  if not cfg.features.notificationHubEnabled:
    raise newException(ValueError, "NOTIFICATION_HUB_ENABLED=false")
  if cfg.integrations.notificationHubApiKey.len == 0:
    raise newException(ValueError, "NOTIFICATION_HUB_API_KEY is required when Notification Hub is enabled")
  IntegrationHttpRequest(`method`: "POST", url: joinUrl(cfg.integrations.notificationHubUrl, "/api/events"),
    headers: {"X-API-Key": cfg.integrations.notificationHubApiKey, "Content-Type": "application/json"}.toTable,
    body: %*{"tenant_id": event.tenantId, "event_type": event.eventType, "event_id": event.eventId,
      "destination": "notification_hub", "payload": event.payload})

proc classifyOutboxDelivery*(httpStatus, attempts, maxAttempts: int): OutboxDeliveryPlan =
  if httpStatus >= 200 and httpStatus < 300:
    return OutboxDeliveryPlan(status: "sent", retryAfterSeconds: 0, error: "")
  if httpStatus == 429 or httpStatus >= 500:
    if attempts >= maxAttempts:
      return OutboxDeliveryPlan(status: "dead_letter", retryAfterSeconds: 0, error: "delivery attempts exhausted: " & $httpStatus)
    return OutboxDeliveryPlan(status: "retrying", retryAfterSeconds: 60, error: "retryable delivery status: " & $httpStatus)
  OutboxDeliveryPlan(status: "dead_letter", retryAfterSeconds: 0, error: "non-retryable delivery status: " & $httpStatus)
