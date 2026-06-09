import std/[json, strutils]
import ../auth/tenant_context
import ../db/[db_pool, planning_repositories]
import ../jobs/job_repository

const replayPolicies = ["planner", "no_action", "threshold"]

proc field(node: JsonNode; key: string): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key): "" else: node{key}.getStr

proc replayJson(record: ReplayRunRecord): JsonNode =
  %*{"id": record.id, "tenant_id": record.tenantId, "site_id": record.siteId,
    "tariff_id": record.tariffId, "status": record.status, "policy": record.policy,
    "window_start": record.windowStart, "window_end": record.windowEnd,
    "input_snapshot": record.inputSnapshot, "result_summary": record.resultSummary,
    "failure_reason": record.failureReason}

proc replayPolicyToken(value: string): string =
  strip(value).toLowerAscii

proc policiesFromBody(body: JsonNode): seq[string] =
  if body.hasKey("policies") and body{"policies"}.kind == JArray:
    for item in body{"policies"}: result.add(replayPolicyToken(item.getStr))
  else:
    for policy in replayPolicies: result.add(policy)
  for policy in result:
    if policy notin replayPolicies: raise newException(ValueError, "unsupported replay policy")

proc replayInputSnapshot(pool: DbPool; ctx: TenantContext; siteId, tariffId, windowStart, windowEnd: string): JsonNode =
  let tariff = getTariffForPlan(pool, ctx, tariffId)
  if tariff.isNone: raise newException(ValueError, "tariff not found for replay")
  if tariff.get.siteId != siteId: raise newException(ValueError, "tariff site_id does not match replay site_id")
  result = captureTenantSiteSnapshot(pool, ctx, siteId)
  result["tariff"] = %*{"id": tariff.get.id, "tariff_type": tariff.get.tariffType,
    "currency": tariff.get.currency, "rules": tariff.get.rules, "updated_at": tariff.get.updatedAt}
  result["replay_window"] = %*{"window_start": windowStart, "window_end": windowEnd,
    "same_historical_input_snapshot": true}

proc createReplays*(pool: DbPool; ctx: TenantContext; body: JsonNode): JsonNode =
  if body.isNil or body{"site_id"}.getStr.len == 0 or body{"tariff_id"}.getStr.len == 0:
    raise newException(ValueError, "site_id and tariff_id are required")
  if body{"window_start"}.getStr.len == 0 or body{"window_end"}.getStr.len == 0:
    raise newException(ValueError, "window_start and window_end are required")
  let siteId = body{"site_id"}.getStr; let tariffId = body{"tariff_id"}.getStr
  let windowStart = body{"window_start"}.getStr; let windowEnd = body{"window_end"}.getStr
  let snapshot = replayInputSnapshot(pool, ctx, siteId, tariffId, windowStart, windowEnd)
  result = %*{"replays": [], "job_ids": [], "same_historical_input_snapshot": true}
  for policy in policiesFromBody(body):
    let run = createReplayRun(pool, ctx, siteId, tariffId, policy, windowStart, windowEnd, snapshot)
    let jobId = enqueueJobRun(pool, ctx, "replay_backtest", %*{"replay_id": run.id,
      "tenant_name": ctx.tenantName, "site_id": siteId, "tariff_id": tariffId,
      "window_start": windowStart, "window_end": windowEnd, "policy": policy})
    result{"replays"}.add(replayJson(run)); result{"job_ids"}.add(%jobId)

proc getReplay*(pool: DbPool; ctx: TenantContext; replayId: string): JsonNode =
  let run = getReplayRunById(pool, ctx, replayId)
  if run.isNone: raise newException(ValueError, "replay not found")
  replayJson(run.get)

proc exportReplayJson*(pool: DbPool; ctx: TenantContext; replayId: string): JsonNode =
  let replay = getReplay(pool, ctx, replayId)
  %*{"replay": replay, "export_format": "json", "same_historical_input_snapshot": replay{"input_snapshot"}{"replay_window"}{"same_historical_input_snapshot"}.getBool}

proc exportReplayCsv*(pool: DbPool; ctx: TenantContext; replayId: string): string =
  let replay = getReplay(pool, ctx, replayId)
  let summary = replay{"result_summary"}
  result = "replay_id,policy,status,total_cost,peak_kw,same_historical_input_snapshot\n"
  if summary.hasKey("selected_policy"):
    let selected = summary{"selected_policy"}
    result.add(replay.field("id") & "," & replay.field("policy") & "," & replay.field("status") & "," & $selected{"total_cost"}.getFloat & "," & $selected{"peak_kw"}.getFloat & ",true\n")
  else:
    result.add(replay.field("id") & "," & replay.field("policy") & "," & replay.field("status") & ",,,true\n")
