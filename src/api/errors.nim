import std/[json, times]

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
