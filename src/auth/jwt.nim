import std/[json, times, strutils, base64, options]
import ../config
import tenant_context
import api_keys
import sha256_hmac

proc base64UrlEncode(value: string): string =
  result = encode(value).replace("+", "-").replace("/", "_").replace("=", "")

proc base64UrlDecode(value: string): string =
  var padded = value.replace("-", "+").replace("_", "/")
  while padded.len mod 4 != 0:
    padded.add("=")
  decode(padded)

proc hmacSha256*(unsignedToken: string; cfg: AppConfig): string =
  if cfg.jwtSecret.len == 0:
    raise newException(ValueError, "JWT_SECRET is required")
  base64UrlEncode(hmacSha256Bytes(cfg.jwtSecret, unsignedToken))

proc issueJwt*(cfg: AppConfig; ctx: TenantContext; expiresInSeconds: int = 8 * 60 * 60): string =
  if ctx.userId.isNone:
    raise newException(ValueError, "JWT requires a user context")
  if expiresInSeconds <= 0:
    raise newException(ValueError, "JWT expiration must be positive")
  let header = %*{"alg": "HS256", "typ": "JWT"}
  let payload = %*{
    "tenant_id": ctx.tenantId,
    "tenant_name": ctx.tenantName,
    "user_id": ctx.userId.get,
    "role": $ctx.role,
    "exp": now().utc.toTime.toUnix + expiresInSeconds
  }
  let unsignedToken = base64UrlEncode($header) & "." & base64UrlEncode($payload)
  unsignedToken & "." & hmacSha256(unsignedToken, cfg)

proc verifyJwt*(cfg: AppConfig; token: string): Option[TenantContext] =
  let parts = token.split('.')
  if parts.len != 3:
    return none(TenantContext)
  let unsignedToken = parts[0] & "." & parts[1]
  if not constantTimeEquals(hmacSha256(unsignedToken, cfg), parts[2]):
    return none(TenantContext)
  try:
    let header = parseJson(base64UrlDecode(parts[0]))
    if header.kind != JObject or header{"alg"}.getStr != "HS256":
      return none(TenantContext)
    let payload = parseJson(base64UrlDecode(parts[1]))
    if payload.kind != JObject or not payload.hasKey("exp") or payload{"exp"}.kind != JInt:
      return none(TenantContext)
    if payload{"exp"}.getInt <= now().utc.toTime.toUnix:
      return none(TenantContext)
    some(fromJwtClaims(
      payload{"tenant_id"}.getStr,
      payload{"tenant_name"}.getStr,
      payload{"user_id"}.getStr,
      payload{"role"}.getStr
    ))
  except CatchableError:
    none(TenantContext)
