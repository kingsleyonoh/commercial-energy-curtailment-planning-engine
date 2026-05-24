import std/[json, times]
import ../auth/tenant_context

type
  OutboxDestination* = enum
    odNotificationHub = "notification_hub", odWorkflowEngine = "workflow_engine", odLocal = "local"

  OutboxEvent* = object
    tenantId*: string
    eventType*: string
    eventId*: string
    destination*: OutboxDestination
    payload*: JsonNode
    createdAt*: DateTime

proc buildOutboxEvent*(ctx: TenantContext; eventType, eventId: string; destination: OutboxDestination; payload: JsonNode): OutboxEvent =
  if ctx.tenantId.len == 0:
    raise newException(ValueError, "tenant context required for outbox event")
  if eventType.len == 0 or eventId.len == 0:
    raise newException(ValueError, "event_type and event_id are required")
  if payload.isNil:
    raise newException(ValueError, "outbox payload is required and must be retry-safe")
  OutboxEvent(tenantId: ctx.tenantId, eventType: eventType, eventId: eventId, destination: destination, payload: payload, createdAt: now().utc)
