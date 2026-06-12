import std/[json, options, times, strutils]
import db_connector/db_postgres
import ../auth/tenant_context
import ../db/db_pool
import ../db/json_helpers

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

  OutboxRecord* = object
    id*, tenantId*, eventType*, eventId*, destination*, status*, lastError*: string
    attempts*: int
    payload*: JsonNode

const OutboxRetryBackoffSeconds* = 60

proc outboxRecordFromRow(row: Row): OutboxRecord =
  OutboxRecord(id: row[0], tenantId: row[1], eventType: row[2], eventId: row[3],
    destination: row[4], status: row[5], attempts: parseInt(row[6]),
    payload: parseJsonOrEmpty(row[7]), lastError: row[8])

proc buildOutboxEvent*(ctx: TenantContext; eventType, eventId: string; destination: OutboxDestination; payload: JsonNode): OutboxEvent =
  if ctx.tenantId.len == 0:
    raise newException(ValueError, "tenant context required for outbox event")
  if eventType.len == 0 or eventId.len == 0:
    raise newException(ValueError, "event_type and event_id are required")
  if payload.isNil:
    raise newException(ValueError, "outbox payload is required and must be retry-safe")
  OutboxEvent(tenantId: ctx.tenantId, eventType: eventType, eventId: eventId, destination: destination, payload: payload, createdAt: now().utc)


proc enqueueOutboxEvent*(pool: DbPool; event: OutboxEvent; status = "queued"): string =
  let db = pool.openConnection()
  defer: db.close()
  db.getValue(sql"""
    INSERT INTO outbox_events (tenant_id, event_type, event_id, destination, payload, status)
    VALUES (?::uuid, ?, ?, ?, ?::jsonb, ?)
    ON CONFLICT (tenant_id, destination, event_id) DO UPDATE
      SET payload = EXCLUDED.payload, status = EXCLUDED.status, next_attempt_at = now(), updated_at = now()
    RETURNING id::text
  """, event.tenantId, event.eventType, event.eventId, $event.destination, $event.payload, status)

proc claimNextOutboxEvent*(pool: DbPool; tenantId = ""): Option[OutboxRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    WITH candidate AS (
      SELECT id FROM outbox_events
      WHERE status IN ('queued', 'retrying')
        AND next_attempt_at <= now()
        AND (? = '' OR tenant_id = ?::uuid)
      ORDER BY next_attempt_at, created_at
      LIMIT 1
      FOR UPDATE SKIP LOCKED
    )
    UPDATE outbox_events o
    SET attempts = attempts + 1, updated_at = now()
    FROM candidate WHERE o.id = candidate.id
    RETURNING o.id::text, o.tenant_id::text, o.event_type, o.event_id, o.destination, o.status,
      o.attempts::text, o.payload::text, COALESCE(o.last_error, '')
  """, tenantId, tenantId)
  if row.len == 0 or row[0].len == 0: none(OutboxRecord) else: some(outboxRecordFromRow(row))

proc markOutboxSent*(pool: DbPool; record: OutboxRecord) =
  let db = pool.openConnection()
  defer: db.close()
  db.exec(sql"""
    UPDATE outbox_events SET status = 'sent', last_error = NULL, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid
  """, record.tenantId, record.id)

proc markOutboxRetrying*(pool: DbPool; record: OutboxRecord; error: string; maxAttempts = 3) =
  let nextStatus = if record.attempts >= maxAttempts: "dead_letter" else: "retrying"
  let db = pool.openConnection()
  defer: db.close()
  db.exec(sql"""
    UPDATE outbox_events
    SET status = ?, next_attempt_at = now() + (? || ' seconds')::interval,
      last_error = ?, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid
  """, nextStatus, $OutboxRetryBackoffSeconds, error.strip, record.tenantId, record.id)
