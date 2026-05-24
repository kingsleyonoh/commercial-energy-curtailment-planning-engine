import std/[options, strutils]

type
  TenantRole* = enum
    trAdmin = "admin", trOperator = "operator", trAnalyst = "analyst", trAuditor = "auditor", trService = "service"

  TenantContext* = object
    tenantId*: string
    tenantName*: string
    userId*: Option[string]
    role*: TenantRole
    source*: string

proc requireTenant*(ctx: Option[TenantContext]): TenantContext =
  if ctx.isNone:
    raise newException(ValueError, "tenant context required before data access")
  ctx.get

proc hasRole*(ctx: TenantContext; allowed: openArray[TenantRole]): bool =
  for role in allowed:
    if ctx.role == role:
      return true
  false

proc tenantCacheKey*(ctx: TenantContext; parts: openArray[string]): string =
  var cleanParts: seq[string] = @[ctx.tenantId]
  for part in parts:
    cleanParts.add(part.strip)
  cleanParts.join(":")

proc fromApiKeyLookup*(tenantId, tenantName: string): TenantContext =
  if tenantId.len == 0:
    raise newException(ValueError, "tenant id from API key lookup cannot be empty")
  TenantContext(tenantId: tenantId, tenantName: tenantName, userId: none(string), role: trService, source: "api_key")

proc fromJwtClaims*(tenantId, tenantName, userId, role: string): TenantContext =
  if tenantId.len == 0 or userId.len == 0:
    raise newException(ValueError, "JWT tenant_id and user_id claims are required")
  let parsedRole = case role.normalized
    of "admin": trAdmin
    of "operator": trOperator
    of "analyst": trAnalyst
    of "auditor": trAuditor
    else: raise newException(ValueError, "unsupported JWT role: " & role)
  TenantContext(tenantId: tenantId, tenantName: tenantName, userId: some(userId), role: parsedRole, source: "jwt")
