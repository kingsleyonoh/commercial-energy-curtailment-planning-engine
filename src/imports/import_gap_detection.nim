import std/[algorithm, json, strutils, times]
import ../config

const MaxGapIntervals* = 35_040

proc normalizedObservedAt*(row: JsonNode): string =
  row{"observed_at"}.getStr.strip

proc parseObservedAt(value: string): DateTime =
  try:
    parse(value, "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())
  except CatchableError:
    parse(value, "yyyy-MM-dd'T'HH:mm:sszzz", utc())

proc readingRowForGap(siteId, source: string; observedAt: DateTime; intervalMins: int): JsonNode =
  %*{"site_id": siteId, "observed_at": observedAt.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"),
    "interval_mins": intervalMins, "kw": 0, "kwh": 0, "quality": "missing", "source": source,
    "gap_reason": "missing interval synthesized from timestamp gap"}

proc detectMissingIntervals*(siteId: string; acceptedRows: seq[JsonNode]; cfg: AppConfig): seq[JsonNode] =
  if acceptedRows.len < 2: return @[]
  if cfg.planner.intervalMins <= 0:
    raise newException(ValueError, "interval_mins must be positive")
  let step = initDuration(minutes = cfg.planner.intervalMins)
  var sortedRows = acceptedRows
  sortedRows.sort(proc (a, b: JsonNode): int = cmp(a.normalizedObservedAt, b.normalizedObservedAt))
  var current = parseObservedAt(sortedRows[0].normalizedObservedAt)
  for idx in 0 ..< sortedRows.len - 1:
    let next = parseObservedAt(sortedRows[idx + 1].normalizedObservedAt)
    var cursor = current + step
    while cursor < next:
      if result.len >= MaxGapIntervals:
        raise newException(ValueError, "interval gap exceeds MAX_GAP_INTERVALS")
      result.add(readingRowForGap(siteId, sortedRows[idx]{"source"}.getStr, cursor, cfg.planner.intervalMins))
      cursor = cursor + step
    current = next
