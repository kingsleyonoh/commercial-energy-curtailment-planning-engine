import std/[json, options, strutils, times]
import ../auth/tenant_context
import ../db/[db_pool, planning_repositories]

const allowedReasonCodes = ["comfort_risk", "production_risk", "forecast_doubt", "manual_override", "other"]

type DecisionPayload* = object
  decision*: string
  reasonCode*: string
  modifiedActions*: JsonNode
  note*: string

proc feedbackJson(record: OperatorFeedbackRecord): JsonNode =
  %*{"id": record.id, "tenant_id": record.tenantId, "plan_id": record.planId,
    "user_id": record.userId, "decision": record.decision, "reason_code": record.reasonCode,
    "modified_actions": record.modifiedActions, "original_snapshot": record.originalSnapshot,
    "note": record.note, "created_at": record.createdAt}

proc parseModifiedActions(node: JsonNode): JsonNode =
  if node.isNil or node.kind == JNull: return newJArray()
  if node.kind == JArray: return node
  if node.kind == JString and node.getStr.strip.len > 0:
    let parsed = parseJson(node.getStr.strip)
    if parsed.kind == JArray: return parsed
  raise newException(ValueError, "modified_actions must be a JSON array")

proc decisionToken(node: JsonNode): string = node.getStr.strip.toLowerAscii

proc reasonCodeToken(node: JsonNode): string = node.getStr.strip.toLowerAscii

proc decisionPayloadFromJson*(body: JsonNode): DecisionPayload =
  if body.isNil or body.kind != JObject: raise newException(ValueError, "decision payload is required")
  result = DecisionPayload(decision: body{"decision"}.decisionToken, reasonCode: body{"reason_code"}.reasonCodeToken,
    modifiedActions: parseModifiedActions(body{"modified_actions"}), note: body{"note"}.getStr.strip)
  if result.decision notin ["accepted", "rejected", "modified"]: raise newException(ValueError, "INVALID_DECISION")
  if result.reasonCode notin allowedReasonCodes: raise newException(ValueError, "INVALID_REASON_CODE")
  if result.decision == "modified" and result.modifiedActions.len == 0: raise newException(ValueError, "modified decisions require modified_actions")

proc originalSnapshot(plan: CurtailmentPlanRecord): JsonNode =
  %*{"plan_id": plan.id, "status_at_decision": plan.status, "confidence_band": plan.confidenceBand,
    "input_snapshot": plan.inputSnapshot, "plan_actions": plan.planActions,
    "rejected_actions": plan.rejectedActions, "savings_estimate": plan.savingsEstimate,
    "risk_summary": plan.riskSummary, "expires_at": plan.expiresAt, "original_snapshot": true}

proc parsePlanExpiry(value: string): DateTime =
  for pattern in ["yyyy-MM-dd'T'HH:mm:ss'Z'", "yyyy-MM-dd HH:mm:sszzz", "yyyy-MM-dd HH:mm:ss'.'fffzzz"]:
    try: return parse(value.strip, pattern, utc())
    except ValueError: discard
  raise newException(ValueError, "plan expiry timestamp could not be parsed")

proc ensureDecisionAuthorized(ctx: TenantContext) =
  if ctx.source != "jwt" or ctx.userId.isNone: raise newException(ValueError, "JWT_REQUIRED")
  if not ctx.hasRole([trAdmin, trOperator]): raise newException(ValueError, "FORBIDDEN: auditors are read-only for plan decisions")

proc ensurePlanReadyForDecision(plan: CurtailmentPlanRecord) =
  if plan.status == "expired": raise newException(ValueError, "PLAN_EXPIRED")
  if plan.status != "ready": raise newException(ValueError, "PLAN_NOT_READY")
  if plan.expiresAt.strip.len > 0 and parsePlanExpiry(plan.expiresAt) <= now().utc:
    raise newException(ValueError, "PLAN_EXPIRED")

proc submitPlanDecision*(pool: DbPool; ctx: TenantContext; planId: string; body: JsonNode): JsonNode =
  ensureDecisionAuthorized(ctx)
  let payload = decisionPayloadFromJson(body)
  let plan = getPlanForDecision(pool, ctx, planId)
  if plan.isNone: raise newException(ValueError, "PLAN_NOT_FOUND")
  ensurePlanReadyForDecision(plan.get)
  if feedbackExistsForPlan(pool, ctx, planId): raise newException(ValueError, "DUPLICATE_PLAN_DECISION")
  let feedback = insertOperatorFeedback(pool, ctx, planId, ctx.userId.get, payload.decision,
    payload.reasonCode, payload.modifiedActions, originalSnapshot(plan.get), payload.note)
  transitionPlanAfterFeedback(pool, ctx, planId, payload.decision)
  %*{"feedback": feedbackJson(feedback), "plan_status": payload.decision,
    "snapshot_preserved": true, "original_snapshot": feedback.originalSnapshot}

proc feedbackForPlan*(pool: DbPool; ctx: TenantContext; planId: string): JsonNode =
  result = newJArray()
  for record in listFeedbackForPlan(pool, ctx, planId): result.add(feedbackJson(record))

proc runPlanExpiryChecker*(pool: DbPool; ctx: TenantContext): JsonNode =
  %*{"event_type": "energy.plan_expired", "expired_plans": expireReadyPlans(pool, ctx)}
