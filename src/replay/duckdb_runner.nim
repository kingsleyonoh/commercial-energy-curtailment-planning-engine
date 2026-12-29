import std/[json, math, os, osproc, streams, strutils, tempfiles]
import ../db/planning_repositories
import ../observability/logging

const DuckDbTimeoutMs* = 60_000

type DuckDbScanResult* = object
  intervalCount*: int
  totalKwh*: float
  peakKw*: float
  missingCount*: int

proc csvCell(value: string): string =
  "\"" & value.replace("\0", "").replace("\"", "\"\"") & "\""

proc sqlString(value: string): string =
  if value.contains('\0'):
    raise newException(ValueError, "DUCKDB_INVALID_PATH")
  "'" & value.replace("'", "''") & "'"

proc safeFloatText(value: float): string =
  if value.classify in {fcNaN, fcInf, fcNegInf}: "0" else: $value

proc writeReplayCsv(csvFile: var File; intervals: seq[ReplayIntervalRecord]) =
  csvFile.writeLine("observed_at,kw,kwh,quality")
  for item in intervals:
    csvFile.writeLine(csvCell(item.observedAt) & "," & safeFloatText(item.kw) & "," &
      safeFloatText(item.kwh) & "," & csvCell(item.quality))
  csvFile.flushFile()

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

proc runDuckDbProcess(cliPath, sql: string; timeoutMs: int): tuple[output: string, exitCode: int] =
  let process = startProcess(cliPath, args = @[":memory:", "-csv", "-c", sql],
    options = {poUsePath, poStdErrToStdOut})
  defer: process.close()
  let exitCode = process.waitForExit(timeoutMs)
  if exitCode == -1:
    try: process.terminate()
    except CatchableError: discard
    try: process.kill()
    except CatchableError: discard
    raise newException(ValueError, "DUCKDB_TIMEOUT DUCKDB_CLI_PATH=" & cliPath)
  let output = process.outputStream.readAll()
  (output: output, exitCode: exitCode)

proc runDuckDbPolicyScan*(intervals: seq[ReplayIntervalRecord]; duckdbCliPath = "duckdb"; timeoutMs = DuckDbTimeoutMs): DuckDbScanResult =
  ## Executes the replay aggregate in the real DuckDB runtime so planner,
  ## no_action, and threshold policies share the same historical input scan.
  let cliPath = if duckdbCliPath.strip.len == 0: "duckdb" else: duckdbCliPath.strip
  if cliPath.contains('\0'):
    raise newException(ValueError, "DUCKDB_INVALID_CLI_PATH")
  let (tmpFile, csvPath) = createTempFile("cec_replay_", ".csv")
  var ownedFile = tmpFile
  var fileClosed = false
  defer:
    if not fileClosed: ownedFile.close()
    if fileExists(csvPath): removeFile(csvPath)
  when defined(posix):
    setFilePermissions(csvPath, {fpUserRead, fpUserWrite})
  writeReplayCsv(ownedFile, intervals)
  ownedFile.close()
  fileClosed = true
  let sql = "CREATE TEMP TABLE intervals AS SELECT * FROM read_csv_auto(" & csvPath.sqlString & ", header = true); " &
    "SELECT COUNT(*) AS interval_count, COALESCE(SUM(kwh), 0) AS total_kwh, " &
    "COALESCE(MAX(kw), 0) AS peak_kw, " &
    "COALESCE(SUM(CASE WHEN quality = 'missing' THEN 1 ELSE 0 END), 0) AS missing_count FROM intervals;"
  let boundedTimeout = if timeoutMs <= 0: DuckDbTimeoutMs else: timeoutMs
  let (output, exitCode) = try:
    runDuckDbProcess(cliPath, sql, boundedTimeout)
  except OSError as exc:
    raise newException(ValueError, "DUCKDB_RUNTIME_UNAVAILABLE DUCKDB_CLI_PATH=" & cliPath & ": " & sanitizeLogText(exc.msg))
  if exitCode != 0:
    raise newException(ValueError, "DUCKDB_RUNTIME_UNAVAILABLE DUCKDB_CLI_PATH=" & cliPath & ": " & sanitizeLogText(output.strip))
  parseDuckDbScan(output)

proc toJson*(scan: DuckDbScanResult): JsonNode =
  %*{"engine": "duckdb", "runtime": "duckdb_cli", "interval_count": scan.intervalCount,
    "total_kwh": scan.totalKwh, "peak_kw": scan.peakKw, "missing_count": scan.missingCount}
