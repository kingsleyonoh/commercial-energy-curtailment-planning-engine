import std/[json, strutils, times]

const SensitiveKeyTokens = [
  "password", "secret", "token", "apikey", "authorization",
  "cookie", "databaseurl", "credential", "privatekey", "natscreds",
  "sentrydsn", "pepper"
]

const TokenChars = {'a'..'z', 'A'..'Z', '0'..'9', '.', '_', '-'}

proc isSensitiveKey*(key: string): bool {.gcsafe.} =
  let norm = key.normalize
  for token in SensitiveKeyTokens:
    if norm.contains(token):
      return true
  false

proc redactUrlCredentials(value: string): string {.gcsafe.} =
  var i = 0
  while i < value.len:
    let sep = value.find("://", i)
    if sep < 0:
      result.add(value[i .. ^1])
      break
    result.add(value[i ..< sep + 3])
    let authStart = sep + 3
    var authEnd = authStart
    while authEnd < value.len and value[authEnd] notin {'/', ' ', '\t', '\r', '\n', '"', '\'', '?', '#'}:
      inc authEnd
    let auth = value[authStart ..< authEnd]
    let at = auth.rfind('@')
    let colon = if at > 0: auth.find(':') else: -1
    if at > 0 and colon >= 0 and colon < at:
      result.add("[REDACTED]@")
      result.add(auth[at + 1 .. ^1])
    else:
      result.add(auth)
    i = authEnd

proc redactPrefixToken(value, prefix: string; minLen: int; replacement: string): string {.gcsafe.} =
  var i = 0
  while i < value.len:
    let hit = value.find(prefix, i)
    if hit < 0:
      result.add(value[i .. ^1])
      break
    let start = hit + prefix.len
    var stop = start
    while stop < value.len and value[stop] in TokenChars:
      inc stop
    if stop - start >= minLen:
      result.add(value[i ..< hit])
      result.add(replacement)
      i = stop
    else:
      result.add(value[i ..< start])
      i = start

proc redactBearer(value: string): string {.gcsafe.} =
  let lower = value.toLowerAscii
  var i = 0
  while i < value.len:
    let hit = lower.find("bearer ", i)
    if hit < 0:
      result.add(value[i .. ^1])
      break
    let start = hit + 7
    var stop = start
    while stop < value.len and value[stop] in TokenChars:
      inc stop
    if stop - start >= 16:
      result.add(value[i ..< hit])
      result.add("Bearer [REDACTED]")
      i = stop
    else:
      result.add(value[i ..< start])
      i = start

proc redactJwt(value: string): string {.gcsafe.} =
  var i = 0
  while i < value.len:
    let hit = value.find("eyJ", i)
    if hit < 0:
      result.add(value[i .. ^1])
      break
    var stop = hit
    var dots = 0
    while stop < value.len and value[stop] in TokenChars:
      if value[stop] == '.': inc dots
      inc stop
    if dots == 2 and stop - hit >= 20:
      result.add(value[i ..< hit])
      result.add("[REDACTED_JWT]")
      i = stop
    else:
      result.add(value[i ..< hit + 3])
      i = hit + 3

proc sanitizeLogText*(value: string): string {.gcsafe.} =
  result = value
  if result.len == 0: return
  if result.contains("://") and result.contains("@"):
    result = redactUrlCredentials(result)
  if result.contains("cep_live_"):
    result = redactPrefixToken(result, "cep_live_", 16, "cep_live_[REDACTED]")
  if result.contains("eyJ"):
    result = redactJwt(result)
  if result.toLowerAscii.contains("bearer "):
    result = redactBearer(result)

proc sanitizeLogNode(node: JsonNode): JsonNode =
  if node.isNil: return newJNull()
  case node.kind
  of JString: %sanitizeLogText(node.getStr)
  of JObject:
    var obj = newJObject()
    for key, val in node:
      if not isSensitiveKey(key):
        obj[key] = sanitizeLogNode(val)
    obj
  of JArray:
    var arr = newJArray()
    for item in node: arr.add(sanitizeLogNode(item))
    arr
  else: node

proc baseEntry*(level, event, message: string; fields: JsonNode): JsonNode =
  result = %*{
    "ts": now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"),
    "level": level,
    "event": event,
    "message": sanitizeLogText(message)
  }
  if not fields.isNil and fields.kind == JObject:
    for key, value in fields:
      if not isSensitiveKey(key):
        result[key] = sanitizeLogNode(value)

proc emit(level, event, message: string; fields: JsonNode = newJObject()) =
  let entry = baseEntry(level, event, message, fields)
  when not defined(release):
    discard parseJson($entry)
  echo $entry

proc logInfo*(event, message: string; fields: JsonNode = newJObject()) =
  emit("info", event, message, fields)

proc logWarn*(event, message: string; fields: JsonNode = newJObject()) =
  emit("warning", event, message, fields)

proc logError*(event, message: string; fields: JsonNode = newJObject()) =
  emit("error", event, message, fields)
