import std/[algorithm, json, options, strutils, tables]
import ../auth/tenant_context
import ../config
import ../db/[db_pool, import_repositories]
import ../validation/asset_inputs
import ../planner/action_matrix
import ../planner/planner_core
import import_parsers
import import_gap_detection

type
  ImportKind* = enum
    ikReadings = "readings", ikTariffs = "tariff", ikAssets = "assets", ikForecast = "forecast"

  ImportRowError* = object
    row*: int
    code*: string
    message*: string

  ImportReport* = object
    importId*: string
    tenantId*: string
    siteId*: string
    importType*: string
    sourceName*: string
    status*: string
    rowCount*: int
    validCount*: int
    invalidCount*: int
    errorReport*: seq[ImportRowError]
    records*: JsonNode

proc toJson*(err: ImportRowError): JsonNode = %*{"row": err.row, "code": err.code, "message": err.message}

proc errorsJson(report: ImportReport): JsonNode =
  result = newJArray()
  for err in report.errorReport: result.add(err.toJson)

proc toJson*(report: ImportReport): JsonNode =
  %*{"import_id": report.importId, "tenant_id": report.tenantId, "site_id": report.siteId,
    "import_type": report.importType, "source_name": report.sourceName,
    "status": report.status, "row_count": report.rowCount,
    "valid_count": report.validCount, "invalid_count": report.invalidCount,
    "error_report": report.errorsJson, "records": report.records}

proc sourcePriorityRank*(source: string; cfg: AppConfig): int =
  for i, known in cfg.planner.sourcePriority:
    if $known == source: return i
  cfg.planner.sourcePriority.len + 1

proc statusFor(validCount, invalidCount: int): string =
  if validCount == 0 and invalidCount > 0: "failed"
  elif invalidCount > 0: "completed_with_errors" else: "completed"
proc parseImportPayload*(body: JsonNode): seq[JsonNode] = import_parsers.parseImportPayload(body)
proc ensureImportPayloadWithinLimit*(cfg: AppConfig; body: JsonNode) =
  if body.isNil or cfg.maxUploadBytes <= 0: return
  if body.hasKey("content") and body{"content"}.getStr.len > cfg.maxUploadBytes: raise newException(ValueError, "import content exceeds MAX_UPLOAD_BYTES")
proc checkedImportRows(cfg: AppConfig; body: JsonNode): seq[JsonNode] =
  ensureImportPayloadWithinLimit(cfg, body); parseImportPayload(body)

proc baseReport(ctx: TenantContext; body: JsonNode; kind: ImportKind): ImportReport =
  ImportReport(tenantId: ctx.tenantId, siteId: body{"site_id"}.getStr,
    importType: $kind, sourceName: body{"source_name"}.getStr,
    records: newJArray())

proc addError(report: var ImportReport; row: int; code, message: string) =
  report.errorReport.add(ImportRowError(row: row, code: code, message: message))
  inc report.invalidCount

proc finish(report: var ImportReport) = report.status = statusFor(report.validCount, report.invalidCount)
proc rowNumber(row: JsonNode; idx: int): int =
  if row.hasKey("_row"): row{"_row"}.getInt else: idx + 1
proc rowMatchesTenant(row: JsonNode; ctx: TenantContext): bool = not row.hasKey("tenant_id") or row{"tenant_id"}.getStr == ctx.tenantId
proc rejectTenantMismatch(report: var ImportReport; rowNo: int) =
  report.addError(rowNo, "tenant_isolation_violation", "row tenant_id does not match tenant context")

proc persistImportReport*(pool: DbPool; ctx: TenantContext; report: var ImportReport) =
  report.importId = import_repositories.persistImportReport(pool, ctx, report.siteId, report.importType,
    report.sourceName, report.status, report.rowCount, report.validCount, report.invalidCount,
    report.errorsJson)

proc resolveImportSite*(pool: DbPool; ctx: TenantContext; body: JsonNode; report: var ImportReport): bool =
  let siteId = body{"site_id"}.getStr.strip
  let siteName = body{"site_name"}.getStr.strip
  if siteId.len == 0 and siteName.len == 0:
    report.addError(0, "SITE_NOT_FOUND", "site_id is required for tenant-scoped import")
    report.finish()
    persistImportReport(pool, ctx, report)
    return false
  let site = findSiteForImport(pool, ctx, siteId, siteName)
  if site.isNone:
    report.addError(0, "SITE_NOT_FOUND", "site was not found for tenant context")
    report.finish()
    persistImportReport(pool, ctx, report)
    return false
  report.siteId = site.get.id
  true

proc detectMissingIntervals*(siteId: string; acceptedRows: seq[JsonNode]; cfg: AppConfig): seq[JsonNode] = import_gap_detection.detectMissingIntervals(siteId, acceptedRows, cfg)

proc rowFloat(row: JsonNode; key: string): float =
  if row.hasKey(key): row{key}.getFloat else: 0

proc rowInt(row: JsonNode; key: string; fallback: int): int =
  if row.hasKey(key): row{key}.getInt else: fallback

proc rowQuality(row: JsonNode): string =
  if row{"quality"}.getStr.len > 0: row{"quality"}.getStr else: "actual"

proc rowSource(row: JsonNode): string =
  if row{"source"}.getStr.len > 0: row{"source"}.getStr else: "csv"

proc optionalObject(row: JsonNode; key: string): JsonNode =
  if row.hasKey(key) and row{key}.kind == JObject: row{key} else: newJObject()

proc assetTelemetry(row: JsonNode): JsonNode =
  if row.hasKey("telemetry") and row{"telemetry"}.kind == JObject: row{"telemetry"}
  else: row{"constraints"}

proc mergedAssetConstraints(row: JsonNode): JsonNode =
  result = newJObject()
  if row.hasKey("constraints") and row{"constraints"}.kind == JObject:
    for key, value in row{"constraints"}:
      result[key] = value
  if row.hasKey("telemetry") and row{"telemetry"}.kind == JObject:
    for key, value in row{"telemetry"}:
      if not result.hasKey(key): result[key] = value

proc persistReading(pool: DbPool; ctx: TenantContext; siteId: string; row: JsonNode) =
  persistImportedIntervalReading(pool, ctx, siteId, rowSource(row), row.normalizedObservedAt,
    rowInt(row, "interval_mins", 15), rowFloat(row, "kw"), rowFloat(row, "kwh"), rowQuality(row), row)

proc finalizeReadingRows(pool: DbPool; ctx: TenantContext; cfg: AppConfig; report: var ImportReport; acceptedByInterval: Table[string, JsonNode]; missingMarkers: Table[string, bool]) =
  var acceptedRows: seq[JsonNode] = @[]
  for key, row in acceptedByInterval:
    if missingMarkers.hasKey(key): row["quality"] = %"missing"
    acceptedRows.add(row)
  for gapRow in detectMissingIntervals(report.siteId, acceptedRows, cfg):
    report.addError(0, "missing_interval", "missing interval synthesized from timestamp gap")
    acceptedRows.add(gapRow)
  acceptedRows.sort(proc (a, b: JsonNode): int = cmp(a.normalizedObservedAt, b.normalizedObservedAt))
  for row in acceptedRows:
    row["source_name"] = %report.sourceName; row["import_type"] = %"readings"
    report.records.add(row); persistReading(pool, ctx, report.siteId, row)

proc importReadings*(pool: DbPool; ctx: TenantContext; cfg: AppConfig; body: JsonNode): ImportReport =
  result = baseReport(ctx, body, ikReadings)
  if not resolveImportSite(pool, ctx, body, result): return
  let rows = checkedImportRows(cfg, body)
  var acceptedByInterval = initTable[string, JsonNode]()
  var missingMarkers = initTable[string, bool]()
  result.rowCount = rows.len
  for idx, row in rows:
    let rowNo = rowNumber(row, idx)
    if not rowMatchesTenant(row, ctx):
      result.rejectTenantMismatch(rowNo)
      continue
    let observedAt = row.normalizedObservedAt
    if observedAt.len == 0:
      result.addError(rowNo, "missing_interval", "observed_at is required")
      continue
    let source = rowSource(row)
    if row.hasKey("quality") and row{"quality"}.getStr == "missing":
      missingMarkers[observedAt] = true
    if acceptedByInterval.hasKey(observedAt):
      let existing = acceptedByInterval[observedAt]{"source"}.getStr
      if sourcePriorityRank(source, cfg) < sourcePriorityRank(existing, cfg):
        acceptedByInterval[observedAt] = row
      result.addError(rowNo, "duplicate_interval", "duplicate_interval resolved by source priority")
      continue
    if observedAt.contains("+01:00") or observedAt.contains("+00:00"):
      row["dst_crossing"] = %true
    row["source"] = %source
    acceptedByInterval[observedAt] = row
    inc result.validCount
  finalizeReadingRows(pool, ctx, cfg, result, acceptedByInterval, missingMarkers)
  result.finish()
  persistImportReport(pool, ctx, result)

proc importTariffs*(pool: DbPool; ctx: TenantContext; cfg: AppConfig; body: JsonNode): ImportReport =
  result = baseReport(ctx, body, ikTariffs)
  if not resolveImportSite(pool, ctx, body, result): return
  let rows = checkedImportRows(cfg, body)
  result.rowCount = rows.len
  for idx, row in rows:
    let rowNo = rowNumber(row, idx)
    if not rowMatchesTenant(row, ctx):
      result.rejectTenantMismatch(rowNo)
      continue
    let tariffType = row{"tariff_type"}.getStr
    if tariffType.len == 0:
      result.addError(rowNo, "VALIDATION_ERROR", "tariff_type is required")
      continue
    let decision = tariffAllowsAction(tariffType, patDoNothing)
    if not decision.allowed:
      row["status"] = %"draft"
      result.addError(rowNo, "INVALID_TARIFF_RULE", decision.reason)
    else:
      row["status"] = %"active"
      inc result.validCount
      let persistedTariffId = persistImportedTariff(pool, ctx, result.siteId, row{"name"}.getStr, tariffType,
        row{"currency"}.getStr, row{"rules"}, row{"status"}.getStr)
      row["id"] = %persistedTariffId
      row["tariff_id"] = %persistedTariffId
      result.records.add(row)
  result.finish()
  persistImportReport(pool, ctx, result)

proc importAssets*(pool: DbPool; ctx: TenantContext; cfg: AppConfig; body: JsonNode): ImportReport =
  result = baseReport(ctx, body, ikAssets)
  if not resolveImportSite(pool, ctx, body, result): return
  let rows = checkedImportRows(cfg, body)
  result.rowCount = rows.len
  for idx, row in rows:
    let rowNo = rowNumber(row, idx)
    if not rowMatchesTenant(row, ctx):
      result.rejectTenantMismatch(rowNo)
      continue
    let assetType = row{"asset_type"}.getStr
    let missing = missingRequiredTelemetry(assetType, assetTelemetry(row))
    if assetType.len == 0 or missing.len > 0:
      result.addError(rowNo, "ASSET_TELEMETRY_INVALID", missing.join("; "))
    else:
      let constraints = mergedAssetConstraints(row)
      row["constraints"] = constraints
      inc result.validCount
      result.records.add(row)
      persistImportedAsset(pool, ctx, result.siteId, assetType, row{"name"}.getStr,
        rowFloat(row, "capacity_kw"), rowFloat(row, "capacity_kwh"), constraints)
  result.finish()
  persistImportReport(pool, ctx, result)

proc importForecasts*(pool: DbPool; ctx: TenantContext; cfg: AppConfig; body: JsonNode): ImportReport =
  result = baseReport(ctx, body, ikForecast)
  if not resolveImportSite(pool, ctx, body, result): return
  let rows = checkedImportRows(cfg, body)
  result.rowCount = rows.len
  for idx, row in rows:
    let rowNo = rowNumber(row, idx)
    if not rowMatchesTenant(row, ctx):
      result.rejectTenantMismatch(rowNo)
      continue
    if not (row.hasKey("p10") and row.hasKey("p50") and row.hasKey("p90")):
      result.addError(rowNo, "FORECAST_BANDS_REQUIRED", "p10, p50, and p90 are required")
    else:
      inc result.validCount
      result.records.add(row)
      persistImportedForecast(pool, ctx, result.siteId, row{"forecast_at"}.getStr,
        row{"window_start"}.getStr, row{"window_end"}.getStr, row{"p10"}, row{"p50"}, row{"p90"},
        optionalObject(row, "input_snapshot"), "ready", "")
  result.finish()
  persistImportReport(pool, ctx, result)
