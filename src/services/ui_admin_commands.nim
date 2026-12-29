import std/[json, strutils]
import db_connector/db_postgres
import ../auth/tenant_context
import ../db/[db_pool]
import ../planner/action_matrix
import ../tariffs/tariff_evaluator
import ../validation/asset_inputs

proc ensureAdmin(ctx: TenantContext) =
  if not ctx.hasRole([trAdmin]):
    raise newException(ValueError, "admin role required for tenant UI command")

proc parseObjectJson(value: string): JsonNode =
  if value.strip.len == 0: return newJObject()
  let parsed = parseJson(value)
  if parsed.kind != JObject:
    raise newException(ValueError, "JSON object is required")
  parsed

proc parseFloatField(value: string): float =
  if value.strip.len == 0: return 0
  parseFloat(value.strip)

proc ensureAssetStatus(status: string): string =
  case status
  of "active", "inactive", "maintenance": status
  else: raise newException(ValueError, "unsupported asset status")

proc ensureTariffStatus(status: string): string =
  case status
  of "draft", "active", "retired": status
  else: raise newException(ValueError, "unsupported tariff status")

proc ensureTariffType(tariffType: string): string =
  case tariffType
  of "flat_rate", "time_of_use", "demand_charge", "critical_peak": tariffType
  else: raise newException(ValueError, "unsupported tariff type")

proc ensureUserRoleForUi(role: string): string =
  case role.normalize
  of "admin", "operator", "analyst", "auditor": role.normalize
  else: raise newException(ValueError, "unsupported user role")

proc commandJson(kind, id, status: string): JsonNode =
  %*{"kind": kind, "id": id, "status": status}

proc parseDbJson(value: string): JsonNode =
  if value.strip.len == 0: newJObject() else: parseJson(value)

proc ensureAssetTelemetryForUi(assetType: string; constraints: JsonNode) =
  let missing = missingRequiredTelemetry(assetType, constraints)
  if missing.len > 0:
    raise newException(ValueError, "ASSET_TELEMETRY_INVALID: " & missing.join("; "))

proc loadAssetForUiValidation(db: DbConn; ctx: TenantContext; assetId: string): tuple[assetType: string, constraints: JsonNode] =
  let row = db.getRow(sql"""
    SELECT asset_type, constraints::text FROM assets
    WHERE tenant_id = ?::uuid AND id = ?::uuid
  """, ctx.tenantId, assetId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "asset not found")
  (assetType: row[0], constraints: parseDbJson(row[1]))

proc ensureTariffRulesForUi(ctx: TenantContext; tariffId, tariffType, currency: string; rules: JsonNode) =
  let decision = tariffAllowsAction(tariffType, patDoNothing)
  if not decision.allowed:
    raise newException(ValueError, "INVALID_TARIFF_RULE: " & decision.reason)
  discard parseTariff(ctx, tariffId, "ui-admin", tariffType, currency, rules, newTariffEvaluatorCache())

proc loadTariffForUiValidation(db: DbConn; ctx: TenantContext; tariffId: string): tuple[tariffType: string, currency: string, rules: JsonNode] =
  let row = db.getRow(sql"""
    SELECT tariff_type, currency, rules::text FROM tariffs
    WHERE tenant_id = ?::uuid AND id = ?::uuid
  """, ctx.tenantId, tariffId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "tariff not found")
  (tariffType: row[0], currency: row[1], rules: parseDbJson(row[2]))

proc updateAssetForUi*(pool: DbPool; ctx: TenantContext; assetId, name, status, capacityKw, capacityKwh, constraints: string): JsonNode =
  ensureAdmin(ctx)
  let cleanStatus = ensureAssetStatus(status)
  let db = pool.openConnection()
  defer: db.close()
  let existing = loadAssetForUiValidation(db, ctx, assetId)
  let constraintsJson = if constraints.strip.len == 0: existing.constraints else: parseObjectJson(constraints)
  if cleanStatus == "active": ensureAssetTelemetryForUi(existing.assetType, constraintsJson)
  let row = db.getRow(sql"""
    UPDATE assets
    SET name = COALESCE(NULLIF(?, ''), name), status = ?, capacity_kw = ?,
      capacity_kwh = ?, constraints = ?::jsonb, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid
    RETURNING id::text, status
  """, name.strip, cleanStatus, parseFloatField(capacityKw), parseFloatField(capacityKwh), $constraintsJson, ctx.tenantId, assetId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "asset not found")
  commandJson("asset", row[0], row[1])

proc setAssetStatusForUi*(pool: DbPool; ctx: TenantContext; assetId, status: string): JsonNode =
  ensureAdmin(ctx)
  let cleanStatus = ensureAssetStatus(status)
  let db = pool.openConnection()
  defer: db.close()
  let existing = loadAssetForUiValidation(db, ctx, assetId)
  if cleanStatus == "active": ensureAssetTelemetryForUi(existing.assetType, existing.constraints)
  let row = db.getRow(sql"""
    UPDATE assets SET status = ?, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid
    RETURNING id::text, status
  """, cleanStatus, ctx.tenantId, assetId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "asset not found")
  commandJson("asset", row[0], row[1])

proc updateTariffForUi*(pool: DbPool; ctx: TenantContext; tariffId, name, tariffType, currency, status, rules: string): JsonNode =
  ensureAdmin(ctx)
  let cleanStatus = ensureTariffStatus(status)
  let cleanType = ensureTariffType(tariffType)
  let rulesJson = parseObjectJson(rules)
  let db = pool.openConnection()
  defer: db.close()
  if cleanStatus == "active": ensureTariffRulesForUi(ctx, tariffId, cleanType, currency.strip, rulesJson)
  let row = db.getRow(sql"""
    UPDATE tariffs
    SET name = COALESCE(NULLIF(?, ''), name), tariff_type = ?, currency = ?,
      status = ?, rules = ?::jsonb, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid
    RETURNING id::text, status
  """, name.strip, cleanType, currency.strip, cleanStatus, $rulesJson, ctx.tenantId, tariffId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "tariff not found")
  commandJson("tariff", row[0], row[1])

proc setTariffStatusForUi*(pool: DbPool; ctx: TenantContext; tariffId, status: string): JsonNode =
  ensureAdmin(ctx)
  let cleanStatus = ensureTariffStatus(status)
  let db = pool.openConnection()
  defer: db.close()
  let existing = loadTariffForUiValidation(db, ctx, tariffId)
  if cleanStatus == "active": ensureTariffRulesForUi(ctx, tariffId, existing.tariffType, existing.currency, existing.rules)
  let row = db.getRow(sql"""
    UPDATE tariffs SET status = ?, updated_at = now()
    WHERE tenant_id = ?::uuid AND id = ?::uuid
    RETURNING id::text, status
  """, cleanStatus, ctx.tenantId, tariffId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "tariff not found")
  commandJson("tariff", row[0], row[1])

proc setIntegrationForUi*(pool: DbPool; ctx: TenantContext; integration, enabled, configText: string): JsonNode =
  ensureAdmin(ctx)
  let cleanIntegration = integration.strip
  if cleanIntegration notin ["iot_sensor_data_aggregator", "notification_hub", "workflow_engine"]:
    raise newException(ValueError, "unsupported integration")
  let isEnabled = enabled == "on" or enabled == "true"
  let configJson = parseObjectJson(configText)
  let status = if isEnabled: "degraded" else: "disabled"
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    INSERT INTO integration_settings (tenant_id, integration, enabled, config, status, last_checked_at)
    VALUES (?::uuid, ?, ?, ?::jsonb, ?, now())
    ON CONFLICT (tenant_id, integration) DO UPDATE
      SET enabled = EXCLUDED.enabled, config = EXCLUDED.config, status = EXCLUDED.status,
        last_checked_at = now(), updated_at = now()
    RETURNING integration, status
  """, ctx.tenantId, cleanIntegration, isEnabled, $configJson, status)
  commandJson("integration", row[0], row[1])

proc updateTenantIdentityForUi*(pool: DbPool; ctx: TenantContext; displayName, contactText: string): JsonNode =
  ensureAdmin(ctx)
  let contactJson = parseObjectJson(contactText)
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    UPDATE tenants SET display_name = COALESCE(NULLIF(?, ''), display_name),
      contact = ?::jsonb, updated_at = now()
    WHERE id = ?::uuid AND is_active = true
    RETURNING id::text, display_name
  """, displayName.strip, $contactJson, ctx.tenantId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "tenant not found")
  commandJson("tenant", row[0], row[1])

proc inviteUserForUi*(pool: DbPool; ctx: TenantContext; email, name, role: string): JsonNode =
  ensureAdmin(ctx)
  let cleanEmail = email.strip.toLowerAscii
  if cleanEmail.len == 0 or not cleanEmail.contains("@"):
    raise newException(ValueError, "email is required for user invite")
  let cleanRole = ensureUserRoleForUi(role)
  let cleanName = if name.strip.len > 0: name.strip else: cleanEmail
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    INSERT INTO users (tenant_id, email, name, role, password_hash, is_active)
    VALUES (?::uuid, lower(?), ?, ?, NULL, true)
    ON CONFLICT (tenant_id, email) DO UPDATE
      SET name = EXCLUDED.name, role = EXCLUDED.role,
        is_active = true, updated_at = now()
    RETURNING id::text, email, name, role, is_active::text
  """, ctx.tenantId, cleanEmail, cleanName, cleanRole)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "user invite failed")
  %*{"kind": "user", "id": row[0], "email": row[1], "name": row[2],
    "role": row[3], "status": (if row[4] == "true": "invited" else: "inactive")}
