import std/[json, strutils, tables]
import ../auth/tenant_context

type
  TariffCacheKey* = object
    tenantId*: string
    tariffId*: string
    version*: string

  ParsedTariff* = object
    tariffType*: string
    currency*: string
    rules*: JsonNode

  TariffEvaluatorCache* = ref object
    entries*: Table[string, ParsedTariff]

proc keyString*(key: TariffCacheKey): string = key.tenantId & ":" & key.tariffId & ":" & key.version

proc newTariffEvaluatorCache*(): TariffEvaluatorCache =
  TariffEvaluatorCache(entries: initTable[string, ParsedTariff]())

proc parseTariff*(ctx: TenantContext; tariffId, version, tariffType, currency: string; rules: JsonNode; cache: TariffEvaluatorCache): ParsedTariff =
  if ctx.tenantId.len == 0:
    raise newException(ValueError, "tenant context is required for tariff parsing")
  if tariffId.len == 0 or version.len == 0:
    raise newException(ValueError, "tariff id and version are required for cache-safe parsing")
  let cacheKey = TariffCacheKey(tenantId: ctx.tenantId, tariffId: tariffId, version: version).keyString
  if cache.entries.hasKey(cacheKey):
    return cache.entries[cacheKey]
  result = ParsedTariff(tariffType: tariffType, currency: currency, rules: rules)
  cache.entries[cacheKey] = result

proc invalidateTariff*(ctx: TenantContext; tariffId: string; cache: TariffEvaluatorCache) =
  var toDelete: seq[string] = @[]
  for key in cache.entries.keys:
    if key.startsWith(ctx.tenantId & ":" & tariffId & ":"):
      toDelete.add(key)
  for key in toDelete:
    cache.entries.del(key)
