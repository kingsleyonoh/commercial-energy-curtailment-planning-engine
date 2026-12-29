import std/[strutils, uri]

const DefaultIntegrationHttpTimeoutMs* = 500
const MaxIntegrationHttpTimeoutMs* = 5000
const AllowedPathSegmentChars = {'a'..'z', 'A'..'Z', '0'..'9', '.', '_', ':', '-'}

proc hasControlOrWhitespace(value: string): bool =
  for ch in value:
    if ord(ch) < 0x20 or ord(ch) == 0x7f or ch in {' ', '\t'}:
      return true
  false

proc clampIntegrationTimeoutMs*(timeoutMs: int): int =
  if timeoutMs <= 0: DefaultIntegrationHttpTimeoutMs
  elif timeoutMs > MaxIntegrationHttpTimeoutMs: MaxIntegrationHttpTimeoutMs
  else: timeoutMs

proc validateHeaderValue*(value, label: string): string =
  for ch in value:
    if ch in {'\r', '\n', '\0'}:
      raise newException(ValueError, label & " contains invalid control characters")
  value

proc validatePathSegment*(segment, label: string): string =
  if segment.len == 0 or segment == "." or segment == "..":
    raise newException(ValueError, label & " must be a non-empty safe path segment")
  for ch in segment:
    if ch notin AllowedPathSegmentChars:
      raise newException(ValueError, label & " contains disallowed characters")
  segment

proc validateIntegrationBaseUrl*(baseUrl, label: string): string =
  let trimmed = baseUrl.strip
  if trimmed.len == 0 or hasControlOrWhitespace(trimmed):
    raise newException(ValueError, label & " must be a valid HTTP(S) URL")
  let parsed = parseUri(trimmed)
  if parsed.scheme.toLowerAscii notin ["http", "https"]:
    raise newException(ValueError, label & " must use http or https scheme")
  if parsed.hostname.len == 0:
    raise newException(ValueError, label & " must include a hostname")
  if parsed.username.len > 0 or parsed.password.len > 0:
    raise newException(ValueError, label & " must not embed credentials")
  if parsed.query.len > 0 or parsed.anchor.len > 0:
    raise newException(ValueError, label & " must not include query or fragment")
  trimmed.strip(leading = false, trailing = true, chars = {'/'})

proc joinIntegrationUrl*(baseUrl, path, label: string): string =
  validateIntegrationBaseUrl(baseUrl, label) & path
