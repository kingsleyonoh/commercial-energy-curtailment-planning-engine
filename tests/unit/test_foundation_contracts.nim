import std/[json, options, unittest]
import ../../src/config
import ../../src/api/errors
import ../../src/auth/tenant_context
import ../../src/tariffs/tariff_evaluator
import ../../src/planner/planner_core

suite "foundation contracts":
  test "source priority prefers fresher owned sources before manual fixtures":
    check SourcePriority == @[skIot, skApi, skCsv, skManual, skFixture]

  test "api errors use canonical error envelope":
    let payload = newApiError(ecValidation, "Invalid input").toJson
    check payload["error"]["code"].getStr == "VALIDATION_ERROR"
    check payload["error"]["message"].getStr == "Invalid input"
    check payload["error"].hasKey("details")

  test "tenant context is required before tenant-scoped work":
    let ctx = fromApiKeyLookup("tenant-a", "Operator A")
    check ctx.tenantId == "tenant-a"
    expect ValueError:
      discard requireTenant(none(TenantContext))

  test "tariff cache key includes tenant id to prevent cross-tenant cache reuse":
    let ctx = fromApiKeyLookup("tenant-a", "Operator A")
    let cache = newTariffEvaluatorCache()
    discard parseTariff(ctx, "tariff-1", "v1", "time_of_use", "GBP", %*{"periods": []}, cache)
    check cache.entries.hasKey("tenant-a:tariff-1:v1")

  test "planner rejects mismatched tenant input before economics":
    let ctx = fromApiKeyLookup("tenant-a", "Operator A")
    let input = PlannerInput(tenantId: "tenant-b", siteId: "site-1", tariffId: "tariff-1", confidenceBand: cbP90, inputSnapshot: %*{})
    expect ValueError:
      validateInput(ctx, input)
