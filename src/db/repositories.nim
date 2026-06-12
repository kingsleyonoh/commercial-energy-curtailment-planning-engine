import std/[json, options, strutils]
import db_connector/db_postgres
import ../config
import db_pool
import json_helpers
import ../auth/[api_keys, jwt, tenant_context]

# Every repository opens connections through DbPool.openConnection, which calls
# requireStarted(pool) before any PostgreSQL query executes.

type
  TenantRecord* = object
    id*, name*, apiKeyHash*, legalName*, fullLegalName*, displayName*: string
    address*, registration*, contact*: JsonNode
    wordmark*, timezone*, currency*: string

  UserRecord* = object
    id*, tenantId*, email*, name*: string
    role*: TenantRole

  SiteRecord* = object
    id*, tenantId*, name*, timezone*, status*: string
    location*: JsonNode

  AssetRecord* = object
    id*, tenantId*, siteId*, assetType*, name*, status*: string
    capacityKw*, capacityKwh*: float
    constraints*: JsonNode

  SetupSeedResult* = object
    initialized*: bool
    tenant*: TenantRecord
    site*: SiteRecord
    admin*: UserRecord
    starterTariffId*: string
    apiKey*: string

proc tenantFromRow(row: Row): TenantRecord =
  TenantRecord(id: row[0], name: row[1], apiKeyHash: row[2], legalName: row[3],
    fullLegalName: row[4], displayName: row[5], address: parseJsonOrEmpty(row[6]),
    registration: parseJsonOrEmpty(row[7]), contact: parseJsonOrEmpty(row[8]),
    wordmark: row[9], timezone: row[10], currency: row[11])

proc siteFromRow(row: Row): SiteRecord =
  SiteRecord(id: row[0], tenantId: row[1], name: row[2], timezone: row[3],
    location: parseJsonOrEmpty(row[4]), status: row[5])

proc assetFromRow(row: Row): AssetRecord =
  AssetRecord(id: row[0], tenantId: row[1], siteId: row[2], assetType: row[3],
    name: row[4], capacityKw: parseFloat(row[5]), capacityKwh: parseFloat(row[6]),
    constraints: parseJsonOrEmpty(row[7]), status: row[8])

proc userFromRow(row: Row): UserRecord =
  UserRecord(id: row[0], tenantId: row[1], email: row[2], name: row[3],
    role: parseEnum[TenantRole](row[4]))

proc createTenantRegistration*(pool: DbPool; cfg: AppConfig; name, legalName: string; contact: JsonNode = newJObject()): (TenantRecord, string) =
  if name.strip.len == 0: raise newException(ValueError, "tenant name is required")
  let apiKey = generateApiKey()
  let legal = if legalName.strip.len > 0: legalName.strip else: name.strip
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    INSERT INTO tenants (name, api_key_hash, legal_name, full_legal_name,
      display_name, contact, timezone, currency)
    VALUES (?, encode(digest(? || ':' || ?, 'sha256'), 'hex'), ?, ?, ?, ?::jsonb, 'UTC', 'GBP')
    RETURNING id::text, name, api_key_hash, legal_name, full_legal_name,
      display_name, address::text, registration::text, contact::text,
      COALESCE(wordmark, ''), timezone, currency
  """, name.strip, apiKey, cfg.apiKeyPepper, legal, legal, name.strip, $contact)
  var tenant = tenantFromRow(row)
  let adminEmail = if contact.kind == JObject and contact.hasKey("email") and contact{"email"}.getStr.len > 0: contact{"email"}.getStr else: "admin+" & tenant.id & "@example.invalid"
  let adminRow = db.getRow(sql"""
    INSERT INTO users (tenant_id, email, name, role, password_hash)
    VALUES (?::uuid, lower(?), ?, 'admin', crypt(?, gen_salt('bf')))
    ON CONFLICT (tenant_id, email) DO UPDATE SET name = EXCLUDED.name
    RETURNING id::text
  """, tenant.id, adminEmail, tenant.name & " Admin", cfg.defaultAdminPassword)
  tenant.contact["admin_user_id"] = %adminRow[0]
  (tenant, apiKey)

proc lookupTenantByApiKey*(pool: DbPool; cfg: AppConfig; rawApiKey: string): Option[TenantContext] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, name FROM tenants
    WHERE api_key_hash = encode(digest(? || ':' || ?, 'sha256'), 'hex') AND is_active = true
  """, rawApiKey, cfg.apiKeyPepper)
  if row.len == 0 or row[0].len == 0: none(TenantContext) else: some(fromApiKeyLookup(row[0], row[1]))

proc tenantProfile*(pool: DbPool; cfg: AppConfig; ctx: TenantContext): JsonNode =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, name, api_key_hash, legal_name, full_legal_name,
      display_name, address::text, registration::text, contact::text,
      COALESCE(wordmark, ''), timezone, currency
    FROM tenants WHERE id = ?::uuid AND is_active = true
  """, ctx.tenantId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "tenant not found")
  let tenant = tenantFromRow(row)
  %*{"id": tenant.id, "name": tenant.name, "legal_name": tenant.legalName,
    "full_legal_name": tenant.fullLegalName, "display_name": tenant.displayName,
    "address": tenant.address, "registration": tenant.registration, "contact": tenant.contact,
    "wordmark": tenant.wordmark, "timezone": tenant.timezone, "currency": tenant.currency,
    "feature_flags": {"iot_enabled": cfg.features.iotEnabled,
      "notification_hub_enabled": cfg.features.notificationHubEnabled,
      "workflow_engine_enabled": cfg.features.workflowEngineEnabled}, "source": ctx.source}

proc createUser(pool: DbPool; tenantId, email, name: string; role: TenantRole; password: string): UserRecord =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    INSERT INTO users (tenant_id, email, name, role, password_hash)
    VALUES (?::uuid, lower(?), ?, ?, crypt(?, gen_salt('bf')))
    ON CONFLICT (tenant_id, email) DO UPDATE SET name = EXCLUDED.name
    RETURNING id::text, tenant_id::text, email, name, role
  """, tenantId, email, name, $role, password)
  userFromRow(row)

proc authenticateUser*(pool: DbPool; cfg: AppConfig; email, password: string): JsonNode =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT u.id::text, u.tenant_id::text, u.email, u.name, u.role, t.name
    FROM users u JOIN tenants t ON t.id = u.tenant_id
    WHERE u.email = lower(?) AND u.password_hash = crypt(?, u.password_hash)
      AND u.is_active = true AND t.is_active = true
  """, email, password)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "invalid email or password")
  let user = userFromRow(@[row[0], row[1], row[2], row[3], row[4]])
  let ctx = fromJwtClaims(row[1], row[5], row[0], row[4])
  %*{"token": issueJwt(cfg, ctx), "user": {"id": user.id, "email": user.email, "role": $user.role, "tenant_id": user.tenantId}}

proc createSite*(pool: DbPool; ctx: TenantContext; name, timezone: string; location: JsonNode): SiteRecord =
  if name.strip.len == 0 or timezone.strip.len == 0: raise newException(ValueError, "site name and timezone are required")
  let db = pool.openConnection()
  defer: db.close()
  siteFromRow(db.getRow(sql"""
    INSERT INTO sites (tenant_id, name, timezone, location, status)
    VALUES (?::uuid, ?, ?, ?::jsonb, 'active')
    RETURNING id::text, tenant_id::text, name, timezone, location::text, status
  """, ctx.tenantId, name.strip, timezone.strip, $location))

proc listSites*(pool: DbPool; ctx: TenantContext): seq[SiteRecord] =
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT id::text, tenant_id::text, name, timezone, location::text, status
    FROM sites WHERE tenant_id = ?::uuid ORDER BY name
  """, ctx.tenantId): result.add(siteFromRow(row))

proc createAsset*(pool: DbPool; ctx: TenantContext; siteId, assetType, name: string; capacityKw, capacityKwh: float; constraints: JsonNode): AssetRecord =
  if assetType notin ["building_load", "battery", "solar", "flexible_process"]: raise newException(ValueError, "unsupported asset_type")
  let db = pool.openConnection()
  defer: db.close()
  assetFromRow(db.getRow(sql"""
    INSERT INTO assets (tenant_id, site_id, asset_type, name, capacity_kw, capacity_kwh, constraints, status)
    VALUES (?::uuid, ?::uuid, ?, ?, ?, ?, ?::jsonb, 'active')
    RETURNING id::text, tenant_id::text, site_id::text, asset_type, name,
      COALESCE(capacity_kw, 0)::text, COALESCE(capacity_kwh, 0)::text, constraints::text, status
  """, ctx.tenantId, siteId, assetType, name.strip, capacityKw, capacityKwh, $constraints))

proc listAssets*(pool: DbPool; ctx: TenantContext; siteId: string = ""): seq[AssetRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let rows = if siteId.len == 0: db.getAllRows(sql"""
    SELECT id::text, tenant_id::text, site_id::text, asset_type, name,
      COALESCE(capacity_kw, 0)::text, COALESCE(capacity_kwh, 0)::text, constraints::text, status
    FROM assets WHERE tenant_id = ?::uuid ORDER BY name
  """, ctx.tenantId) else: db.getAllRows(sql"""
    SELECT id::text, tenant_id::text, site_id::text, asset_type, name,
      COALESCE(capacity_kw, 0)::text, COALESCE(capacity_kwh, 0)::text, constraints::text, status
    FROM assets WHERE tenant_id = ?::uuid AND site_id = ?::uuid ORDER BY name
  """, ctx.tenantId, siteId)
  for row in rows: result.add(assetFromRow(row))

proc seedStarterTariff(pool: DbPool; ctx: TenantContext; siteId: string): string =
  let db = pool.openConnection()
  defer: db.close()
  db.getValue(sql"""
    INSERT INTO tariffs (tenant_id, site_id, name, tariff_type, currency, rules, status)
    VALUES (?::uuid, ?::uuid, 'Starter tariff', 'time_of_use', 'GBP', ?::jsonb, 'active')
    ON CONFLICT (tenant_id, site_id, name) DO UPDATE SET status = 'active'
    RETURNING id::text
  """, ctx.tenantId, siteId, $(%*{"starter tariff": true, "periods": []}))

proc runFirstSetupSeed*(pool: DbPool; cfg: AppConfig): SetupSeedResult =
  let db = pool.openConnection()
  defer: db.close()
  let existing = db.getRow(sql"""
    SELECT id::text, name, api_key_hash, legal_name, full_legal_name,
      display_name, address::text, registration::text, contact::text,
      COALESCE(wordmark, ''), timezone, currency
    FROM tenants WHERE name = ? AND is_active = true LIMIT 1
  """, cfg.defaultTenantName)
  if existing.len > 0 and existing[0].len > 0:
    return SetupSeedResult(initialized: false, tenant: tenantFromRow(existing))
  let (tenant, apiKey) = createTenantRegistration(pool, cfg, cfg.defaultTenantName, cfg.defaultTenantName)
  let ctx = fromApiKeyLookup(tenant.id, tenant.name)
  let site = createSite(pool, ctx, "Default Site", "UTC", %*{})
  let admin = createUser(pool, tenant.id, cfg.defaultAdminEmail, "Default Admin", trAdmin, cfg.defaultAdminPassword)
  discard createAsset(pool, ctx, site.id, "building_load", "Main building load", 0, 0,
    %*{"meter_kw": 0, "forecast_kw": 0, "comfort_limit": 1})
  let tariffId = seedStarterTariff(pool, ctx, site.id)
  SetupSeedResult(initialized: true, tenant: tenant, site: site, admin: admin, starterTariffId: tariffId, apiKey: apiKey)
