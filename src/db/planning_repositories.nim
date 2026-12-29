import std/[json, options, strutils, times]
import db_connector/db_postgres
import ../auth/tenant_context
import ../timeseries/time_series_loader
import db_pool
import json_helpers

type
  ForecastRecord* = object
    id*, tenantId*, siteId*, forecastAt*, windowStart*, windowEnd*, status*, failureReason*: string
    p10*, p50*, p90*, inputSnapshot*: JsonNode

  PlanTariffRecord* = object
    id*, tenantId*, siteId*, tariffType*, currency*: string
    rules*: JsonNode
    updatedAt*: string

  PlanAssetRecord* = object
    id*, assetType*: string
    capacityKw*, capacityKwh*: float
    constraints*: JsonNode

  CurtailmentPlanRecord* = object
    id*, tenantId*, siteId*, tariffId*, forecastId*, status*, confidenceBand*, failureReason*, expiresAt*: string
    inputSnapshot*, planActions*, rejectedActions*, savingsEstimate*, riskSummary*: JsonNode

  OperatorFeedbackRecord* = object
    id*, tenantId*, planId*, userId*, decision*, reasonCode*, note*, createdAt*: string
    modifiedActions*, originalSnapshot*: JsonNode

  ReplayRunRecord* = object
    id*, tenantId*, siteId*, tariffId*, status*, policy*, windowStart*, windowEnd*, failureReason*: string
    inputSnapshot*, resultSummary*: JsonNode

  ReplayIntervalRecord* = object
    observedAt*, quality*: string
    kw*, kwh*: float

proc forecastFromRow(row: Row): ForecastRecord =
  ForecastRecord(id: row[0], tenantId: row[1], siteId: row[2], forecastAt: row[3],
    windowStart: row[4], windowEnd: row[5], p10: parseJsonOrEmpty(row[6]),
    p50: parseJsonOrEmpty(row[7]), p90: parseJsonOrEmpty(row[8]),
    inputSnapshot: parseJsonOrEmpty(row[9]), status: row[10], failureReason: row[11])

proc planFromRow(row: Row): CurtailmentPlanRecord =
  CurtailmentPlanRecord(id: row[0], tenantId: row[1], siteId: row[2], tariffId: row[3],
    forecastId: row[4], status: row[5], confidenceBand: row[6], inputSnapshot: parseJsonOrEmpty(row[7]),
    planActions: parseJsonOrEmpty(row[8]), rejectedActions: parseJsonOrEmpty(row[9]),
    savingsEstimate: parseJsonOrEmpty(row[10]), riskSummary: parseJsonOrEmpty(row[11]),
    failureReason: row[12], expiresAt: row[13])

proc feedbackFromRow(row: Row): OperatorFeedbackRecord =
  OperatorFeedbackRecord(id: row[0], tenantId: row[1], planId: row[2], userId: row[3], decision: row[4], reasonCode: row[5], modifiedActions: parseJsonOrEmpty(row[6]), originalSnapshot: parseJsonOrEmpty(row[7]), note: row[8], createdAt: row[9])

proc replayFromRow(row: Row): ReplayRunRecord =
  ReplayRunRecord(id: row[0], tenantId: row[1], siteId: row[2], tariffId: row[3], status: row[4], windowStart: row[5], windowEnd: row[6], policy: row[7], inputSnapshot: parseJsonOrEmpty(row[8]), resultSummary: parseJsonOrEmpty(row[9]), failureReason: row[10])

proc parseUtcText(value: string): DateTime =
  parse(value, "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())

proc qualityFromText(value: string): ReadingQuality =
  case value
  of "missing": rqMissing
  of "estimated": rqEstimated
  else: rqActual

proc persistForecast*(pool: DbPool; ctx: TenantContext; siteId, windowStart, windowEnd: string; p10, p50, p90, inputSnapshot: JsonNode; status, failureReason: string): ForecastRecord =
  let db = pool.openConnection()
  defer: db.close()
  forecastFromRow(db.getRow(sql"""
    INSERT INTO forecasts (tenant_id, site_id, forecast_at, window_start, window_end,
      p10, p50, p90, input_snapshot, status, failure_reason)
    VALUES (?::uuid, ?::uuid, now(), ?::timestamptz, ?::timestamptz,
      ?::jsonb, ?::jsonb, ?::jsonb, ?::jsonb, ?, NULLIF(?, ''))
    RETURNING id::text, tenant_id::text, site_id::text,
      to_char(forecast_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_end AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      p10::text, p50::text, p90::text,
      input_snapshot::text, status, COALESCE(failure_reason, '')
  """, ctx.tenantId, siteId, windowStart, windowEnd, $p10, $p50, $p90, $inputSnapshot, status, failureReason))

proc getForecastById*(pool: DbPool; ctx: TenantContext; forecastId: string): Option[ForecastRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, tenant_id::text, site_id::text,
      to_char(forecast_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      to_char(window_end AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      p10::text, p50::text, p90::text,
      input_snapshot::text, status, COALESCE(failure_reason, '')
    FROM forecasts WHERE tenant_id = ?::uuid AND id = ?::uuid
  """, ctx.tenantId, forecastId)
  if row.len == 0 or row[0].len == 0: none(ForecastRecord) else: some(forecastFromRow(row))

proc findActiveTariffForPlan*(pool: DbPool; ctx: TenantContext; siteId: string): Option[PlanTariffRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, tenant_id::text, site_id::text, tariff_type, currency, rules::text,
      to_char(updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    FROM tariffs WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND status = 'active'
    ORDER BY updated_at DESC LIMIT 1
  """, ctx.tenantId, siteId)
  if row.len == 0 or row[0].len == 0: return none(PlanTariffRecord)
  some(PlanTariffRecord(id: row[0], tenantId: row[1], siteId: row[2], tariffType: row[3], currency: row[4], rules: parseJsonOrEmpty(row[5]), updatedAt: row[6]))

proc getTariffForPlan*(pool: DbPool; ctx: TenantContext; tariffId: string): Option[PlanTariffRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, tenant_id::text, site_id::text, tariff_type, currency, rules::text,
      to_char(updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    FROM tariffs WHERE tenant_id = ?::uuid AND id = ?::uuid AND status = 'active'
  """, ctx.tenantId, tariffId)
  if row.len == 0 or row[0].len == 0: return none(PlanTariffRecord)
  some(PlanTariffRecord(id: row[0], tenantId: row[1], siteId: row[2], tariffType: row[3], currency: row[4], rules: parseJsonOrEmpty(row[5]), updatedAt: row[6]))

const MaxIntervalQueryRows* = 100_000
proc loadQualifiedIntervalWindow*(pool: DbPool; ctx: TenantContext; siteId: string; windowStart, windowEnd: DateTime): QualifiedIntervalWindow =
  let db = pool.openConnection(); defer: db.close()
  let rows = db.getAllRows(sql"""SELECT to_char(observed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), interval_mins::text, kw::text, kwh::text, quality, source FROM interval_readings WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND observed_at >= ?::timestamptz AND observed_at < ?::timestamptz ORDER BY observed_at LIMIT ?""", ctx.tenantId, siteId, windowStart.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"), windowEnd.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'"), MaxIntervalQueryRows + 1)
  if rows.len > MaxIntervalQueryRows: raise newException(ValueError, "INTERVAL_WINDOW_TOO_LARGE: requested window exceeds max interval row limit")
  var readings = newSeqOfCap[IntervalReading](rows.len)
  for row in rows: readings.add(IntervalReading(tenantId: ctx.tenantId, siteId: siteId, source: row[5], observedAt: parseUtcText(row[0]), intervalMins: parseInt(row[1]), kw: parseFloat(row[2]), kwh: parseFloat(row[3]), quality: qualityFromText(row[4])))
  qualifyReadings(ctx, siteId, windowStart, windowEnd, readings)

proc listAssetsForPlan*(pool: DbPool; ctx: TenantContext; siteId: string): seq[PlanAssetRecord] =
  let db = pool.openConnection()
  defer: db.close()
  for row in db.getAllRows(sql"""
    SELECT id::text, asset_type, COALESCE(capacity_kw, 0)::text,
      COALESCE(capacity_kwh, 0)::text, constraints::text
    FROM assets WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND status = 'active'
  """, ctx.tenantId, siteId):
    result.add(PlanAssetRecord(id: row[0], assetType: row[1], capacityKw: parseFloat(row[2]), capacityKwh: parseFloat(row[3]), constraints: parseJsonOrEmpty(row[4])))

proc captureTenantSiteSnapshot*(pool: DbPool; ctx: TenantContext; siteId: string): JsonNode =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT t.id::text, t.name, t.legal_name, t.full_legal_name, t.display_name,
      t.address::text, t.registration::text, t.contact::text, COALESCE(t.wordmark, ''),
      t.timezone, t.currency, s.id::text, s.name, s.timezone, s.location::text
    FROM tenants t JOIN sites s ON s.tenant_id = t.id
    WHERE t.id = ?::uuid AND s.id = ?::uuid AND t.is_active = true
  """, ctx.tenantId, siteId)
  if row.len == 0 or row[0].len == 0: raise newException(ValueError, "site not found")
  %*{"tenant": {"id": row[0], "name": row[1], "legal_name": row[2],
      "full_legal_name": row[3], "display_name": row[4], "address": parseJsonOrEmpty(row[5]),
      "registration": parseJsonOrEmpty(row[6]), "contact": parseJsonOrEmpty(row[7]),
      "wordmark": row[8], "timezone": row[9], "currency": row[10]},
    "site": {"id": row[11], "name": row[12], "timezone": row[13], "location": parseJsonOrEmpty(row[14])}}

proc persistCurtailmentPlan*(pool: DbPool; ctx: TenantContext; siteId, tariffId, forecastId, confidenceBand, status: string; inputSnapshot, planActions, rejectedActions, savingsEstimate, riskSummary: JsonNode; failureReason: string): CurtailmentPlanRecord =
  let db = pool.openConnection()
  defer: db.close()
  planFromRow(db.getRow(sql"""
    INSERT INTO curtailment_plans (tenant_id, site_id, tariff_id, forecast_id, status,
      confidence_band, input_snapshot, plan_actions, rejected_actions, savings_estimate,
      risk_summary, failure_reason, expires_at)
    VALUES (?::uuid, ?::uuid, ?::uuid, NULLIF(?, '')::uuid, ?, ?, ?::jsonb,
      ?::jsonb, ?::jsonb, ?::jsonb, ?::jsonb, NULLIF(?, ''), now() + interval '60 minutes')
    RETURNING id::text, tenant_id::text, site_id::text, tariff_id::text,
      COALESCE(forecast_id::text, ''), status, confidence_band, input_snapshot::text,
      plan_actions::text, rejected_actions::text, savings_estimate::text, risk_summary::text,
      COALESCE(failure_reason, ''), COALESCE(to_char(expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '')
  """, ctx.tenantId, siteId, tariffId, forecastId, status, confidenceBand, $inputSnapshot,
    $planActions, $rejectedActions, $savingsEstimate, $riskSummary, failureReason))

proc listCurtailmentPlans*(pool: DbPool; ctx: TenantContext; siteId = ""; status = ""): seq[CurtailmentPlanRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let rows = db.getAllRows(sql"""
    SELECT id::text, tenant_id::text, site_id::text, tariff_id::text,
      COALESCE(forecast_id::text, ''), status, confidence_band, input_snapshot::text,
      plan_actions::text, rejected_actions::text, savings_estimate::text, risk_summary::text,
      COALESCE(failure_reason, ''), COALESCE(to_char(expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '')
    FROM curtailment_plans WHERE tenant_id = ?::uuid
      AND (NULLIF(?, '')::uuid IS NULL OR site_id = NULLIF(?, '')::uuid)
      AND (NULLIF(?, '') IS NULL OR status = NULLIF(?, ''))
    ORDER BY created_at DESC LIMIT 100
  """, ctx.tenantId, siteId, siteId, status, status)
  for row in rows: result.add(planFromRow(row))

proc getCurtailmentPlanById*(pool: DbPool; ctx: TenantContext; planId: string): Option[CurtailmentPlanRecord] =
  let db = pool.openConnection()
  defer: db.close()
  let row = db.getRow(sql"""
    SELECT id::text, tenant_id::text, site_id::text, tariff_id::text,
      COALESCE(forecast_id::text, ''), status, confidence_band, input_snapshot::text,
      plan_actions::text, rejected_actions::text, savings_estimate::text, risk_summary::text,
      COALESCE(failure_reason, ''), COALESCE(to_char(expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '')
    FROM curtailment_plans WHERE tenant_id = ?::uuid AND id = ?::uuid
  """, ctx.tenantId, planId)
  if row.len == 0 or row[0].len == 0: none(CurtailmentPlanRecord) else: some(planFromRow(row))

proc getPlanForDecision*(pool: DbPool; ctx: TenantContext; planId: string): Option[CurtailmentPlanRecord] = getCurtailmentPlanById(pool, ctx, planId)
proc feedbackExistsForPlan*(pool: DbPool; ctx: TenantContext; planId: string): bool =
  let db = pool.openConnection(); defer: db.close()
  db.getValue(sql"SELECT EXISTS (SELECT 1 FROM operator_feedback WHERE tenant_id = ?::uuid AND plan_id = ?::uuid)::text", ctx.tenantId, planId) == "true"
proc insertOperatorFeedback*(pool: DbPool; ctx: TenantContext; planId, userId, decision, reasonCode: string; modifiedActions, originalSnapshot: JsonNode; note: string): OperatorFeedbackRecord =
  let db = pool.openConnection(); defer: db.close()
  feedbackFromRow(db.getRow(sql"""INSERT INTO operator_feedback (tenant_id, plan_id, user_id, decision, reason_code, modified_actions, original_snapshot, note) VALUES (?::uuid, ?::uuid, ?::uuid, ?, ?, ?::jsonb, ?::jsonb, NULLIF(?, '')) RETURNING id::text, tenant_id::text, plan_id::text, user_id::text, decision, reason_code, modified_actions::text, original_snapshot::text, COALESCE(note, ''), to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')""", ctx.tenantId, planId, userId, decision, reasonCode, $modifiedActions, $originalSnapshot, note))
proc listFeedbackForPlan*(pool: DbPool; ctx: TenantContext; planId: string): seq[OperatorFeedbackRecord] =
  let db = pool.openConnection(); defer: db.close()
  for row in db.getAllRows(sql"""SELECT id::text, tenant_id::text, plan_id::text, user_id::text, decision, reason_code, modified_actions::text, original_snapshot::text, COALESCE(note, ''), to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') FROM operator_feedback WHERE tenant_id = ?::uuid AND plan_id = ?::uuid ORDER BY created_at""", ctx.tenantId, planId): result.add(feedbackFromRow(row))
proc transitionPlanAfterFeedback*(pool: DbPool; ctx: TenantContext; planId, decision: string) =
  let db = pool.openConnection(); defer: db.close()
  db.exec(sql"UPDATE curtailment_plans SET status = ?, updated_at = now() WHERE tenant_id = ?::uuid AND id = ?::uuid AND status = 'ready'", decision, ctx.tenantId, planId)
proc expireReadyPlans*(pool: DbPool; ctx: TenantContext): JsonNode =
  result = newJArray(); let db = pool.openConnection(); defer: db.close()
  for row in db.getAllRows(sql"""WITH expired AS (UPDATE curtailment_plans SET status = 'expired', updated_at = now() WHERE tenant_id = ?::uuid AND status = 'ready' AND expires_at IS NOT NULL AND expires_at <= now() RETURNING tenant_id::text, id::text, site_id::text, COALESCE(to_char(expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '')) INSERT INTO outbox_events (tenant_id, event_type, event_id, destination, payload, status) SELECT tenant_id::uuid, 'energy.plan_expired', 'plan-expired-' || id, 'local', jsonb_build_object('event_type','energy.plan_expired','plan_id',id,'site_id',site_id,'expires_at',expires_at), 'sent' FROM expired ON CONFLICT (tenant_id, destination, event_id) DO UPDATE SET payload = EXCLUDED.payload, status = 'sent', updated_at = now() RETURNING payload::text""", ctx.tenantId): result.add(parseJsonOrEmpty(row[0]))
proc createReplayRun*(pool: DbPool; ctx: TenantContext; siteId, tariffId, policy, windowStart, windowEnd: string; inputSnapshot: JsonNode): ReplayRunRecord =
  let db = pool.openConnection(); defer: db.close()
  replayFromRow(db.getRow(sql"""INSERT INTO replay_runs (tenant_id, site_id, tariff_id, status, window_start, window_end, policy, input_snapshot) VALUES (?::uuid, ?::uuid, ?::uuid, 'queued', ?::timestamptz, ?::timestamptz, ?, ?::jsonb) RETURNING id::text, tenant_id::text, site_id::text, tariff_id::text, status, to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), to_char(window_end AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), policy, input_snapshot::text, result_summary::text, COALESCE(failure_reason, '')""", ctx.tenantId, siteId, tariffId, windowStart, windowEnd, policy, $inputSnapshot))
proc getReplayRunById*(pool: DbPool; ctx: TenantContext; replayId: string): Option[ReplayRunRecord] =
  let db = pool.openConnection(); defer: db.close()
  let row = db.getRow(sql"""SELECT id::text, tenant_id::text, site_id::text, tariff_id::text, status, to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), to_char(window_end AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), policy, input_snapshot::text, result_summary::text, COALESCE(failure_reason, '') FROM replay_runs WHERE tenant_id = ?::uuid AND id = ?::uuid""", ctx.tenantId, replayId)
  if row.len == 0 or row[0].len == 0: none(ReplayRunRecord) else: some(replayFromRow(row))
proc markReplayRunRunning*(pool: DbPool; ctx: TenantContext; replayId: string) =
  let db = pool.openConnection(); defer: db.close()
  db.exec(sql"UPDATE replay_runs SET status = 'running', updated_at = now() WHERE tenant_id = ?::uuid AND id = ?::uuid AND status IN ('queued','running')", ctx.tenantId, replayId)
proc loadReplayIntervals*(pool: DbPool; ctx: TenantContext; siteId, windowStart, windowEnd: string): seq[ReplayIntervalRecord] =
  let db = pool.openConnection(); defer: db.close()
  let rows = db.getAllRows(sql"""SELECT to_char(observed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), kw::text, kwh::text, quality FROM interval_readings WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND observed_at >= ?::timestamptz AND observed_at < ?::timestamptz ORDER BY observed_at LIMIT ?""", ctx.tenantId, siteId, windowStart, windowEnd, MaxIntervalQueryRows + 1)
  if rows.len > MaxIntervalQueryRows:
    raise newException(ValueError, "INTERVAL_WINDOW_TOO_LARGE: replay window exceeds max interval row limit")
  result = newSeqOfCap[ReplayIntervalRecord](rows.len)
  for row in rows: result.add(ReplayIntervalRecord(observedAt: row[0], kw: parseFloat(row[1]), kwh: parseFloat(row[2]), quality: row[3]))
proc replayInputEvidence*(pool: DbPool; ctx: TenantContext; siteId, windowStart, windowEnd: string): JsonNode =
  result = %*{"tenant_scope": {"tenant_id": ctx.tenantId, "site_id": siteId}, "quality_counts": {"actual": 0, "estimated": 0, "missing": 0}, "source_import_ids": [], "source_names": []}
  let db = pool.openConnection(); defer: db.close()
  for row in db.getAllRows(sql"SELECT quality, count(*)::text FROM interval_readings WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND observed_at >= ?::timestamptz AND observed_at < ?::timestamptz GROUP BY quality", ctx.tenantId, siteId, windowStart, windowEnd): result{"quality_counts"}[row[0]] = %parseInt(row[1])
  for row in db.getAllRows(sql"SELECT DISTINCT COALESCE(payload->>'source_name', source) FROM interval_readings WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND observed_at >= ?::timestamptz AND observed_at < ?::timestamptz ORDER BY 1", ctx.tenantId, siteId, windowStart, windowEnd):
    if row[0].len > 0: result{"source_names"}.add(%row[0])
  for row in db.getAllRows(sql"SELECT id::text FROM imports WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND import_type = 'readings' ORDER BY created_at DESC LIMIT 25", ctx.tenantId, siteId): result{"source_import_ids"}.add(%row[0])
proc completeReplayRun*(pool: DbPool; ctx: TenantContext; replayId: string; resultSummary: JsonNode) =
  let db = pool.openConnection(); defer: db.close()
  db.exec(sql"UPDATE replay_runs SET status = 'completed', result_summary = ?::jsonb, failure_reason = NULL, updated_at = now() WHERE tenant_id = ?::uuid AND id = ?::uuid", $resultSummary, ctx.tenantId, replayId)
proc failReplayRun*(pool: DbPool; ctx: TenantContext; replayId, failureReason: string) =
  let db = pool.openConnection(); defer: db.close()
  db.exec(sql"UPDATE replay_runs SET status = 'failed', failure_reason = ?, updated_at = now() WHERE tenant_id = ?::uuid AND id = ?::uuid", failureReason, ctx.tenantId, replayId)
