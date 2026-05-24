import std/[algorithm, json, math, times]
import ../auth/tenant_context
import ../timeseries/time_series_loader

type
  ForecastBandSet* = object
    p10*: JsonNode
    p50*: JsonNode
    p90*: JsonNode
    inputSnapshot*: JsonNode
    status*: string
    failureReason*: string

proc median(values: seq[float]): float =
  if values.len == 0: return 0
  var ordered = values
  ordered.sort()
  let mid = ordered.len div 2
  if ordered.len mod 2 == 1: ordered[mid] else: (ordered[mid - 1] + ordered[mid]) / 2

proc bandPoint(ts: DateTime; value: float): JsonNode =
  %*{"observed_at": ts.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"), "kw": value}

proc confidenceBandCorrect*(bands: ForecastBandSet): bool =
  if bands.status != "ready": return false
  if bands.p10.kind != JArray or bands.p50.kind != JArray or bands.p90.kind != JArray: return false
  if bands.p10.len != bands.p50.len or bands.p50.len != bands.p90.len: return false
  for i in 0 ..< bands.p50.len:
    if bands.p10[i]{"kw"}.getFloat > bands.p50[i]{"kw"}.getFloat: return false
    if bands.p50[i]{"kw"}.getFloat > bands.p90[i]{"kw"}.getFloat: return false
  true

proc isForecastStale*(forecastAt, tariffUpdatedAt, nowTime: DateTime; maxAgeHours = 24): bool =
  ## stale forecast cannot be used for a new plan without explicit override.
  if tariffUpdatedAt > forecastAt: return true
  nowTime > forecastAt + initDuration(hours = maxAgeHours)

proc buildForecast*(ctx: TenantContext; window: QualifiedIntervalWindow; forecastStart, forecastEnd: DateTime): ForecastBandSet =
  if ctx.tenantId != window.tenantId:
    return ForecastBandSet(status: "failed", failureReason: "tenant_isolation_violation")
  if forecastEnd <= forecastStart:
    return ForecastBandSet(status: "failed", failureReason: "window_end must be after window_start")
  var values: seq[float] = @[]
  var missingCount = 0
  for reading in window.readings:
    if reading.quality == rqMissing:
      inc missingCount
    else:
      values.add(reading.kw)
  if values.len == 0:
    return ForecastBandSet(status: "failed", failureReason: "no usable history")

  let baseline = median(values)
  let spread = if missingCount > 0 or window.hasMissing: baseline * 0.25 else: baseline * 0.10
  # missing data widens p10/p90 while keeping p50 as the baseline.
  var p10 = newJArray()
  var p50 = newJArray()
  var p90 = newJArray()
  var cursor = forecastStart
  while cursor < forecastEnd:
    p10.add(bandPoint(cursor, max(0, baseline - spread)))
    p50.add(bandPoint(cursor, baseline))
    p90.add(bandPoint(cursor, baseline + spread))
    cursor = cursor + initDuration(minutes = 15)
  result = ForecastBandSet(status: "ready", p10: p10, p50: p50, p90: p90,
    inputSnapshot: %*{"tenant_id": ctx.tenantId, "site_id": window.siteId,
      "history_count": values.len, "missing_count": missingCount,
      "window_start": $window.windowStart, "window_end": $window.windowEnd})
