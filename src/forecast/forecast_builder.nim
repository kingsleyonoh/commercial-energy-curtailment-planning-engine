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

const MaxForecastIntervals* = 35_040

proc isFiniteFloat(value: float): bool =
  value.classify notin {fcNaN, fcInf, fcNegInf}

proc median(values: seq[float]): float =
  if values.len == 0: return 0
  var ordered = values
  ordered.sort()
  let mid = ordered.len div 2
  if ordered.len mod 2 == 1: ordered[mid] else: (ordered[mid - 1] + ordered[mid]) / 2

proc bandPoint(ts: string; value: float): JsonNode =
  %*{"observed_at": ts, "kw": value}

proc confidenceBandCorrect*(bands: ForecastBandSet): bool =
  if bands.status != "ready": return false
  if bands.p10.kind != JArray or bands.p50.kind != JArray or bands.p90.kind != JArray: return false
  if bands.p10.len != bands.p50.len or bands.p50.len != bands.p90.len: return false
  for i in 0 ..< bands.p50.len:
    let v10 = bands.p10[i]{"kw"}.getFloat
    let v50 = bands.p50[i]{"kw"}.getFloat
    let v90 = bands.p90[i]{"kw"}.getFloat
    if not (isFiniteFloat(v10) and isFiniteFloat(v50) and isFiniteFloat(v90)): return false
    if v10 > v50 or v50 > v90: return false
  true

proc isForecastStale*(forecastAt, tariffUpdatedAt, nowTime: DateTime; maxAgeHours = 24): bool =
  ## stale forecast cannot be used for a new plan without explicit override.
  if tariffUpdatedAt > forecastAt: return true
  nowTime > forecastAt + initDuration(hours = maxAgeHours)

proc buildForecast*(ctx: TenantContext; window: QualifiedIntervalWindow; forecastStart, forecastEnd: DateTime; intervalMins = 15): ForecastBandSet =
  if ctx.tenantId != window.tenantId:
    return ForecastBandSet(status: "failed", failureReason: "tenant_isolation_violation")
  if intervalMins <= 0:
    return ForecastBandSet(status: "failed", failureReason: "interval_mins must be positive")
  if forecastEnd <= forecastStart:
    return ForecastBandSet(status: "failed", failureReason: "window_end must be after window_start")
  let step = initDuration(minutes = intervalMins)
  let totalMinutes = (forecastEnd - forecastStart).inMinutes
  let maxSteps = (totalMinutes + intervalMins - 1) div intervalMins
  if maxSteps > MaxForecastIntervals:
    return ForecastBandSet(status: "failed", failureReason: "forecast horizon exceeds maximum allowed intervals")
  var values = newSeqOfCap[float](window.readings.len)
  var missingCount = 0
  for reading in window.readings:
    if reading.quality == rqMissing:
      inc missingCount
    elif isFiniteFloat(reading.kw):
      values.add(reading.kw)
  if values.len == 0:
    return ForecastBandSet(status: "failed", failureReason: "no usable history")

  let baseline = median(values)
  let spread = if missingCount > 0 or window.hasMissing: abs(baseline) * 0.25 else: abs(baseline) * 0.10
  # missing data widens p10/p90 while keeping p50 as the baseline.
  var p10 = newJArray()
  var p50 = newJArray()
  var p90 = newJArray()
  var cursor = forecastStart
  while cursor < forecastEnd:
    let ts = cursor.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")
    p10.add(bandPoint(ts, max(0.0, baseline - spread)))
    p50.add(bandPoint(ts, baseline))
    p90.add(bandPoint(ts, baseline + spread))
    cursor = cursor + step
  result = ForecastBandSet(status: "ready", p10: p10, p50: p50, p90: p90,
    inputSnapshot: %*{"tenant_id": ctx.tenantId, "site_id": window.siteId,
      "history_count": values.len, "missing_count": missingCount,
      "window_start": $window.windowStart, "window_end": $window.windowEnd})
