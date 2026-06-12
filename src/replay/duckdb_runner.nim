import std/[json, math, os, osproc, strutils, times]
import ../db/planning_repositories

type DuckDbScanResult* = object
  intervalCount*: int
  totalKwh*: float
  peakKw*: float
  missingCount*: int

proc csvCell(value: string): string =
  "\"" & value.replace("\"", "\"\"") & "\""

proc sqlString(value: string): string =
  "'" & value.replace("'", "''") & "'"

proc writeReplayCsv(path: string; intervals: seq[ReplayIntervalRecord]) =
  var text = "observed_at,kw,kwh,quality\n"
  for item in intervals:
    text.add(csvCell(item.observedAt) & "," & $item.kw & "," & $item.kwh & "," & csvCell(item.quality) & "\n")
  writeFile(path, text)

proc parseDuckDbScan(output: string): DuckDbScanResult =
  var rows: seq[string] = @[]
  for line in output.splitLines:
    if line.strip.len > 0: rows.add(line.strip)
  if rows.len == 0: raise newException(ValueError, "DUCKDB_EMPTY_RESULT")
  let cells = rows[^1].split(',')
  if cells.len < 4: raise newException(ValueError, "DUCKDB_RESULT_SHAPE_INVALID")
  result.intervalCount = parseInt(cells[0])
  result.totalKwh = parseFloat(cells[1])
  result.peakKw = parseFloat(cells[2])
  result.missingCount = parseInt(cells[3])

proc runDuckDbPolicyScan*(intervals: seq[ReplayIntervalRecord]; duckdbCliPath = "duckdb"): DuckDbScanResult =
  ## Executes the replay aggregate in the real DuckDB runtime so planner,
  ## no_action, and threshold policies share the same historical input scan.
  let cliPath = if duckdbCliPath.strip.len == 0: "duckdb" else: duckdbCliPath.strip
  let csvPath = getTempDir() / ("cec_replay_" & $getCurrentProcessId() & "_" & $epochTime() & ".csv")
  writeReplayCsv(csvPath, intervals)
  defer:
    if fileExists(csvPath): removeFile(csvPath)
  let sql = "CREATE TEMP TABLE intervals AS SELECT * FROM read_csv_auto(" & csvPath.sqlString & ", header = true); " &
    "SELECT COUNT(*) AS interval_count, COALESCE(SUM(kwh), 0) AS total_kwh, " &
    "COALESCE(MAX(kw), 0) AS peak_kw, " &
    "COALESCE(SUM(CASE WHEN quality = 'missing' THEN 1 ELSE 0 END), 0) AS missing_count FROM intervals;"
  let (output, exitCode) = execCmdEx(quoteShell(cliPath) & " :memory: -csv -c " & quoteShell(sql))
  if exitCode != 0:
    raise newException(ValueError, "DUCKDB_RUNTIME_UNAVAILABLE DUCKDB_CLI_PATH=" & cliPath & ": " & output.strip)
  parseDuckDbScan(output)

proc toJson*(scan: DuckDbScanResult): JsonNode =
  %*{"engine": "duckdb", "runtime": "duckdb_cli", "interval_count": scan.intervalCount,
    "total_kwh": scan.totalKwh, "peak_kw": scan.peakKw, "missing_count": scan.missingCount}
