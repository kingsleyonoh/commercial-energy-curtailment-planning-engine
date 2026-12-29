import std/[json, strutils, times]
import ../observability/logging

type
  ApiErrorCode* = enum
    ecValidation = "VALIDATION_ERROR"
    ecUnauthorized = "UNAUTHORIZED"
    ecForbidden = "FORBIDDEN"
    ecNotFound = "NOT_FOUND"
    ecConflict = "CONFLICT"
    ecTenantRequired = "TENANT_REQUIRED"
    ecServiceUnavailable = "SERVICE_UNAVAILABLE"
    ecRateLimited = "RATE_LIMITED"
    ecPayloadTooLarge = "PAYLOAD_TOO_LARGE"
    ecInternal = "INTERNAL_ERROR"

  ApiError* = object
    code*: ApiErrorCode
    message*: string
    details*: JsonNode

proc errorCodeString*(code: ApiErrorCode): string = $code

proc newApiError*(code: ApiErrorCode; message: string; details: JsonNode = newJArray()): ApiError =
  ApiError(code: code, message: message, details: details)

proc toJson*(err: ApiError): JsonNode =
  %*{
    "error": {
      "code": errorCodeString(err.code),
      "message": err.message,
      "details": err.details,
      "timestamp": now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")
    }
  }

proc statusFor*(code: ApiErrorCode): int =
  case code
  of ecValidation: 400
  of ecUnauthorized: 401
  of ecForbidden: 403
  of ecNotFound: 404
  of ecConflict: 409
  of ecTenantRequired: 401
  of ecServiceUnavailable: 503
  of ecRateLimited: 429
  of ecPayloadTooLarge: 413
  of ecInternal: 500

proc safeHeaderToken*(value: string): string =
  for ch in value:
    if ch in {'a'..'z', 'A'..'Z', '0'..'9', '-', '_'}: result.add(ch)
  if result.len == 0: result = "plan"

proc sanitizeDomainMessage*(msg: string): string =
  const SafePrefixes = [
    "DUPLICATE_PLAN_DECISION", "PLAN_EXPIRED", "PLAN_NOT_READY", "PLAN_NOT_FOUND",
    "JWT_REQUIRED", "FORBIDDEN", "INVALID_DECISION", "INVALID_REASON_CODE",
    "modified decisions require", "decision payload is required", "modified_actions must be",
    "site_id is required", "site_id and tariff_id", "window_start and window_end",
    "active tariff not found", "tariff site_id", "forecast not found", "forecast site_id",
    "confidence_band must be", "planner input tenant", "forecast band kW",
    "INTERVAL_WINDOW_TOO_LARGE", "REPLAY_TARIFF_NOT_FOUND", "REPLAY_TARIFF_SITE_MISMATCH",
    "REPLAY_MISSING_INTERVALS", "REPLAY_NOT_FOUND", "REPLAY_PLANNER_DECISION_REQUIRED",
    "DUCKDB_RUNTIME_UNAVAILABLE", "DUCKDB_EMPTY_RESULT", "DUCKDB_RESULT_SHAPE_INVALID",
    "unsupported replay policy", "unsupported replay confidence band", "too many replay policies",
    "replay window", "tariff not found for replay", "replay not found", "plan not found",
    "not found", "NOT_FOUND"
  ]
  for prefix in SafePrefixes:
    if msg.contains(prefix): return sanitizeLogText(msg)
  "request failed validation"
