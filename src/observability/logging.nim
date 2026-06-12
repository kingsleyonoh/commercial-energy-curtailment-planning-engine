import std/[json, times, strutils]

proc baseEntry(level, event, message: string; fields: JsonNode): JsonNode =
  result = %*{
    "ts": now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"),
    "level": level,
    "event": event,
    "message": message
  }
  if not fields.isNil and fields.kind == JObject:
    for key, value in fields:
      if key.normalize notin ["password", "token", "api_key", "secret"]:
        result[key] = value

proc emit(level, event, message: string; fields: JsonNode = newJObject()) =
  let entry = baseEntry(level, event, message, fields)
  discard parseJson($entry)
  echo $entry

proc logInfo*(event, message: string; fields: JsonNode = newJObject()) =
  emit("info", event, message, fields)

proc logWarn*(event, message: string; fields: JsonNode = newJObject()) =
  emit("warning", event, message, fields)

proc logError*(event, message: string; fields: JsonNode = newJObject()) =
  emit("error", event, message, fields)
