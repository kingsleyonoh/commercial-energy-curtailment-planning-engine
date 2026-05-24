import std/[algorithm, json, strutils, times]
import ../config

proc normalizedObservedAt*(row: JsonNode): string =
  row{"observed_at"}.getStr.strip

proc parseObservedAt(value: string): DateTime =
  try:
    parse(value, "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())
  except CatchableError:
    parse(value, "yyyy-MM-dd'T'HH:mm:sszzz", utc())

proc readingRowForGap(siteId, source: string; observedAt: DateTime): JsonNode =
  %*{"site_id": siteId, "observed_at": observedAt.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"),
    "interval_mins": 15, "kw": 0, "kwh": 0, "quality": "missing", "source": source,
    "gap_reason": "missing interval synthesized from timestamp gap"}

proc detectMissingIntervals*(siteId: string; acceptedRows: seq[JsonNode]; cfg: AppConfig): seq[JsonNode] =
  if acceptedRows.len < 2: return @[]
  var sortedRows = acceptedRows
  sortedRows.sort(proc (a, b: JsonNode): int = cmp(a.normalizedObservedAt, b.normalizedObservedAt))
  for idx in 0 ..< sortedRows.len - 1:
    let current = parseObservedAt(sortedRows[idx].normalizedObservedAt)
    let next = parseObservedAt(sortedRows[idx + 1].normalizedObservedAt)
    var cursor = current + initDuration(minutes = cfg.planner.intervalMins)
    while cursor < next:
      result.add(readingRowForGap(siteId, sortedRows[idx]{"source"}.getStr, cursor))
      cursor = cursor + initDuration(minutes = cfg.planner.intervalMins)
