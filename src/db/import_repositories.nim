import std/[json, options, strutils]
import db_connector/db_postgres
import ../auth/tenant_context
import db_pool

type ImportSiteRecord* = object
  id*: string

proc findSiteForImport*(pool: DbPool; ctx: TenantContext; siteId, siteName: string): Option[ImportSiteRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = if siteId.strip.len > 0: db.getRow(sql"""
    SELECT id::text FROM sites
    WHERE tenant_id = ?::uuid AND id = ?::uuid AND status = 'active'
  """, ctx.tenantId, siteId.strip) else: db.getRow(sql"""
    SELECT id::text FROM sites
    WHERE tenant_id = ?::uuid AND name = ? AND status = 'active'
  """, ctx.tenantId, siteName.strip)
  if row.len == 0 or row[0].len == 0: none(ImportSiteRecord) else: some(ImportSiteRecord(id: row[0]))

proc persistImportReport*(pool: DbPool; ctx: TenantContext; siteId, importType, sourceName, status: string; rowCount, validCount, invalidCount: int; errorReport: JsonNode): string =
  let db = pool.openConnection()
  defer: db.close()
  db.getValue(sql"""
    INSERT INTO imports (tenant_id, site_id, import_type, source_name, status,
      row_count, valid_count, invalid_count, error_report)
    VALUES (?::uuid, NULLIF(?, '')::uuid, ?, ?, ?, ?, ?, ?, ?::jsonb)
    RETURNING id::text
  """, ctx.tenantId, siteId, importType, sourceName, status, rowCount, validCount, invalidCount, $errorReport)

proc persistImportedIntervalReading*(pool: DbPool; ctx: TenantContext; siteId, source, observedAt: string; intervalMins: int; kw, kwh: float; quality: string; payload: JsonNode) =
  let db = pool.openConnection()
  defer: db.close()
  db.exec(sql"""
    INSERT INTO interval_readings (tenant_id, site_id, source, observed_at, interval_mins, kw, kwh, quality, payload)
    VALUES (?::uuid, ?::uuid, ?, ?::timestamptz, ?, ?, ?, ?, ?::jsonb)
    ON CONFLICT (tenant_id, site_id, source, observed_at) DO UPDATE
      SET interval_mins = EXCLUDED.interval_mins, kw = EXCLUDED.kw, kwh = EXCLUDED.kwh,
          quality = EXCLUDED.quality, payload = EXCLUDED.payload, updated_at = now()
  """, ctx.tenantId, siteId, source, observedAt, intervalMins, kw, kwh, quality, $payload)

proc persistImportedIntervalReadingsBatch*(pool: DbPool; ctx: TenantContext; siteId: string; rows: seq[JsonNode]) =
  if rows.len == 0: return
  let db = pool.openConnection()
  defer: db.close()
  db.exec(sql"BEGIN")
  try:
    for row in rows:
      let source = if row{"source"}.getStr.len > 0: row{"source"}.getStr else: "csv"
      let observedAt = row{"observed_at"}.getStr.strip
      let intervalMins = if row.hasKey("interval_mins"): row{"interval_mins"}.getInt else: 15
      let kw = if row.hasKey("kw"): row{"kw"}.getFloat else: 0
      let kwh = if row.hasKey("kwh"): row{"kwh"}.getFloat else: 0
      let quality = if row{"quality"}.getStr.len > 0: row{"quality"}.getStr else: "actual"
      db.exec(sql"""
        INSERT INTO interval_readings (tenant_id, site_id, source, observed_at, interval_mins, kw, kwh, quality, payload)
        VALUES (?::uuid, ?::uuid, ?, ?::timestamptz, ?, ?, ?, ?, ?::jsonb)
        ON CONFLICT (tenant_id, site_id, source, observed_at) DO UPDATE
          SET interval_mins = EXCLUDED.interval_mins, kw = EXCLUDED.kw, kwh = EXCLUDED.kwh,
              quality = EXCLUDED.quality, payload = EXCLUDED.payload, updated_at = now()
      """, ctx.tenantId, siteId, source, observedAt, intervalMins, kw, kwh, quality, $row)
    db.exec(sql"COMMIT")
  except CatchableError:
    try: db.exec(sql"ROLLBACK")
    except CatchableError: discard
    raise

proc persistImportedTariff*(pool: DbPool; ctx: TenantContext; siteId, name, tariffType, currency: string; rules: JsonNode; status: string): string =
  let db = pool.openConnection()
  defer: db.close()
  let safeName = if name.strip.len > 0: name.strip else: tariffType & " import"
  let safeCurrency = if currency.strip.len > 0: currency.strip else: "GBP"
  db.getValue(sql"""
    INSERT INTO tariffs (tenant_id, site_id, name, tariff_type, currency, rules, status)
    VALUES (?::uuid, ?::uuid, ?, ?, ?, ?::jsonb, ?)
    ON CONFLICT (tenant_id, site_id, name) DO UPDATE
      SET tariff_type = EXCLUDED.tariff_type, currency = EXCLUDED.currency, rules = EXCLUDED.rules,
          status = EXCLUDED.status, updated_at = now()
    RETURNING id::text
  """, ctx.tenantId, siteId, safeName, tariffType, safeCurrency, $rules, status)

proc persistImportedAsset*(pool: DbPool; ctx: TenantContext; siteId, assetType, name: string; capacityKw, capacityKwh: float; constraints: JsonNode) =
  let db = pool.openConnection()
  defer: db.close()
  let safeName = if name.strip.len > 0: name.strip else: assetType & " import"
  db.exec(sql"""
    INSERT INTO assets (tenant_id, site_id, asset_type, name, capacity_kw, capacity_kwh, constraints, status)
    VALUES (?::uuid, ?::uuid, ?, ?, ?, ?, ?::jsonb, 'active')
  """, ctx.tenantId, siteId, assetType, safeName, capacityKw, capacityKwh, $constraints)

proc persistImportedForecast*(pool: DbPool; ctx: TenantContext; siteId, forecastAt, windowStart, windowEnd: string; p10, p50, p90, inputSnapshot: JsonNode; status, failureReason: string) =
  let db = pool.openConnection()
  defer: db.close()
  db.exec(sql"""
    INSERT INTO forecasts (tenant_id, site_id, forecast_at, window_start, window_end,
      p10, p50, p90, input_snapshot, status, failure_reason)
    VALUES (?::uuid, ?::uuid, COALESCE(NULLIF(?, '')::timestamptz, now()),
      COALESCE(NULLIF(?, '')::timestamptz, now()),
      COALESCE(NULLIF(?, '')::timestamptz, now() + interval '24 hours'),
      ?::jsonb, ?::jsonb, ?::jsonb, ?::jsonb, ?, NULLIF(?, ''))
  """, ctx.tenantId, siteId, forecastAt, windowStart, windowEnd, $p10, $p50, $p90, $inputSnapshot, status, failureReason)
