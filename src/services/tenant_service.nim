import std/[json, options, strutils]
import ../config
import ../auth/tenant_context
import ../db/[db_pool, repositories]
import ../validation/asset_inputs

proc siteJson(site: SiteRecord): JsonNode =
  %*{"id": site.id, "tenant_id": site.tenantId, "name": site.name,
    "timezone": site.timezone, "location": site.location, "status": site.status}

proc assetJson(asset: AssetRecord): JsonNode =
  %*{"id": asset.id, "tenant_id": asset.tenantId, "site_id": asset.siteId,
    "asset_type": asset.assetType, "name": asset.name, "capacity_kw": asset.capacityKw,
    "capacity_kwh": asset.capacityKwh, "constraints": asset.constraints, "status": asset.status}

proc resolveApiKeyTenant*(pool: DbPool; cfg: AppConfig; rawApiKey: string): Option[TenantContext] =
  lookupTenantByApiKey(pool, cfg, rawApiKey)

proc profileTenant*(pool: DbPool; cfg: AppConfig; ctx: TenantContext): JsonNode =
  tenantProfile(pool, cfg, ctx)

proc registerTenant*(pool: DbPool; cfg: AppConfig; name, legalName: string; contact: JsonNode): JsonNode =
  let (tenant, apiKey) = createTenantRegistration(pool, cfg, name, legalName, contact)
  %*{"id": tenant.id, "name": tenant.name, "apiKey": apiKey, "admin_user_id": tenant.contact{"admin_user_id"}.getStr}

proc loginUser*(pool: DbPool; cfg: AppConfig; email, password: string): JsonNode =
  authenticateUser(pool, cfg, email, password)

proc addSite*(pool: DbPool; ctx: TenantContext; name, timezone: string; location: JsonNode): JsonNode =
  siteJson(createSite(pool, ctx, name, timezone, location))

proc sitesForTenant*(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray()
  for site in listSites(pool, ctx): result.add(siteJson(site))

proc addAsset*(pool: DbPool; ctx: TenantContext; siteId, assetType, name: string; capacityKw, capacityKwh: float; constraints: JsonNode): JsonNode =
  let missing = missingRequiredTelemetry(assetType, constraints)
  if missing.len > 0:
    raise newException(ValueError, "ASSET_TELEMETRY_INVALID: " & missing.join("; "))
  assetJson(createAsset(pool, ctx, siteId, assetType, name, capacityKw, capacityKwh, constraints))

proc assetsForTenant*(pool: DbPool; ctx: TenantContext; siteId = ""): JsonNode =
  result = newJArray()
  for asset in listAssets(pool, ctx, siteId): result.add(assetJson(asset))
