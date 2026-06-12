import std/[httpclient, json, strutils]
import ../config

proc postNotificationHubEvent*(cfg: AppConfig; tenantId, eventType, eventId: string; payload: JsonNode): int =
  ## Optional live HTTP dispatch; disabled integrations return 204 and never block core planning.
  ## Target: POST /api/events with X-API-Key.
  if not cfg.features.notificationHubEnabled:
    return 204
  if cfg.integrations.notificationHubUrl.len == 0 or cfg.integrations.notificationHubApiKey.len == 0:
    raise newException(ValueError, "Notification Hub enabled but URL/API key is missing")
  let client = newHttpClient(timeout = 500)
  defer: client.close()
  let envelope = %*{"tenant_id": tenantId, "event_type": eventType, "event_id": eventId, "payload": payload}
  let headers = newHttpHeaders({"Content-Type": "application/json", "X-API-Key": cfg.integrations.notificationHubApiKey})
  let response = client.request(cfg.integrations.notificationHubUrl.strip(leading=false, chars={'/'}) & "/api/events", httpMethod = HttpPost, body = $envelope, headers = headers)
  result = response.code.int
  if result < 200 or result >= 300:
    raise newException(IOError, "Notification Hub dispatch failed with HTTP " & $result)
