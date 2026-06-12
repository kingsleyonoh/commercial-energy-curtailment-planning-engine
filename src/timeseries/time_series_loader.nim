import std/[options, times]
import ../auth/tenant_context

type
  ReadingQuality* = enum
    rqActual = "actual", rqEstimated = "estimated", rqMissing = "missing"

  IntervalReading* = object
    tenantId*: string
    siteId*: string
    source*: string
    observedAt*: DateTime
    intervalMins*: int
    kw*: float
    kwh*: float
    quality*: ReadingQuality

  QualifiedIntervalWindow* = object
    tenantId*: string
    siteId*: string
    windowStart*: DateTime
    windowEnd*: DateTime
    readings*: seq[IntervalReading]
    hasMissing*: bool

proc validateWindow*(ctx: TenantContext; siteId: string; windowStart, windowEnd: DateTime) =
  if ctx.tenantId.len == 0:
    raise newException(ValueError, "tenant context required for interval loading")
  if siteId.len == 0:
    raise newException(ValueError, "site id required for interval loading")
  if windowEnd <= windowStart:
    raise newException(ValueError, "window_end must be after window_start")

proc qualifyReadings*(ctx: TenantContext; siteId: string; windowStart, windowEnd: DateTime; readings: seq[IntervalReading]): QualifiedIntervalWindow =
  validateWindow(ctx, siteId, windowStart, windowEnd)
  result = QualifiedIntervalWindow(tenantId: ctx.tenantId, siteId: siteId, windowStart: windowStart, windowEnd: windowEnd)
  for reading in readings:
    if reading.tenantId != ctx.tenantId or reading.siteId != siteId:
      continue
    if reading.observedAt >= windowStart and reading.observedAt < windowEnd:
      result.readings.add(reading)
      if reading.quality == rqMissing:
        result.hasMissing = true
