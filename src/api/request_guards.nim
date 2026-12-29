import std/[locks, options, strutils, tables, times]
import ../config
import ../auth/tenant_context

type
  RateLimitDecision* = object
    allowed*: bool
    retryAfterSeconds*: int

  RateLimitBucket = object
    windowStart: float
    count: int

const MaxRateLimitBuckets* = 4096

var rateLimitBuckets = initTable[string, RateLimitBucket]()
var rateLimitLock: Lock
initLock(rateLimitLock)

proc pruneRateLimitBuckets(nowSeconds: float; windowSeconds: int) =
  let window = float(windowSeconds)
  var expired: seq[string] = @[]
  var oldestKey = ""
  var oldestStart = nowSeconds + 1.0
  for key, bucket in rateLimitBuckets.pairs:
    if nowSeconds - bucket.windowStart >= window:
      expired.add(key)
    elif bucket.windowStart < oldestStart:
      oldestStart = bucket.windowStart
      oldestKey = key
  for key in expired:
    rateLimitBuckets.del(key)
  if rateLimitBuckets.len >= MaxRateLimitBuckets and oldestKey.len > 0:
    rateLimitBuckets.del(oldestKey)

proc rateLimitBucketCount*(): int =
  withLock rateLimitLock:
    result = rateLimitBuckets.len

proc firstForwardedIp(value: string): string =
  let comma = value.find(',')
  if comma < 0: value.strip else: value[0 ..< comma].strip

proc clientIp*(headers: openArray[(string, string)]; trustProxyHeaders = false): string =
  if not trustProxyHeaders: return "direct-client"
  for (name, value) in headers:
    case name.toLowerAscii
    of "x-forwarded-for":
      let ip = firstForwardedIp(value)
      if ip.len > 0: return ip
    of "x-real-ip":
      if value.strip.len > 0: return value.strip
    else: discard
  "unknown"

proc publicLimitFor(cfg: AppConfig; key: string): int =
  case key
  of "tenant_register": cfg.rateLimitTenantRegisterPerMinute
  of "auth_login": cfg.rateLimitAuthLoginPerMinute
  else: 0

proc authenticatedLimitFor(cfg: AppConfig; key: string): int =
  case key
  of "tenant_me": cfg.rateLimitTenantProfilePerMinute
  of "sites_create": cfg.rateLimitSiteWritePerMinute
  of "sites_list": cfg.rateLimitSiteReadPerMinute
  of "assets_create": cfg.rateLimitAssetWritePerMinute
  of "assets_list": cfg.rateLimitAssetReadPerMinute
  of "imports_readings", "imports_tariffs", "imports_assets", "imports_forecasts": cfg.rateLimitImportPerMinute
  of "forecasts_create": cfg.rateLimitForecastWritePerMinute
  of "forecasts_get": cfg.rateLimitForecastReadPerMinute
  of "plans_create": cfg.rateLimitPlanWritePerMinute
  of "plans_list", "plans_get": cfg.rateLimitPlanReadPerMinute
  else: 0

proc rateLimitDecision(cfg: AppConfig; bucketKey: string; maxRequests: int): RateLimitDecision =
  if maxRequests <= 0 or cfg.rateLimitWindowSeconds <= 0:
    return RateLimitDecision(allowed: true, retryAfterSeconds: 0)
  let nowSeconds = epochTime()
  withLock rateLimitLock:
    if rateLimitBuckets.len >= MaxRateLimitBuckets:
      pruneRateLimitBuckets(nowSeconds, cfg.rateLimitWindowSeconds)
    var bucket = RateLimitBucket(windowStart: nowSeconds, count: 0)
    if rateLimitBuckets.hasKey(bucketKey): bucket = rateLimitBuckets[bucketKey]
    if nowSeconds - bucket.windowStart >= float(cfg.rateLimitWindowSeconds):
      bucket.windowStart = nowSeconds
      bucket.count = 0
    if bucket.count >= maxRequests:
      let remaining = bucket.windowStart + float(cfg.rateLimitWindowSeconds) - nowSeconds
      rateLimitBuckets[bucketKey] = bucket
      return RateLimitDecision(allowed: false, retryAfterSeconds: max(1, int(remaining) + 1))
    inc bucket.count
    rateLimitBuckets[bucketKey] = bucket
  RateLimitDecision(allowed: true, retryAfterSeconds: 0)

proc authenticatedSubject(ctx: TenantContext): string =
  if ctx.userId.isSome: ctx.tenantId & ":user:" & ctx.userId.get
  else: ctx.tenantId & ":api_key"

proc enforcePublicRateLimit*(cfg: AppConfig; headers: openArray[(string, string)]; key: string): RateLimitDecision =
  rateLimitDecision(cfg, "public:" & key & ":" & clientIp(headers, cfg.trustedProxyHeaders), publicLimitFor(cfg, key))

proc enforceAuthenticatedRateLimit*(cfg: AppConfig; ctx: TenantContext; key: string): RateLimitDecision =
  rateLimitDecision(cfg, "auth:" & key & ":" & authenticatedSubject(ctx), authenticatedLimitFor(cfg, key))

proc bodyExceedsLimit*(cfg: AppConfig; rawBody: string): bool =
  cfg.maxUploadBytes > 0 and rawBody.len > cfg.maxUploadBytes
