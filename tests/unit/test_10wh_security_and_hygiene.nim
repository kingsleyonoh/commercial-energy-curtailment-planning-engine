import std/[base64, json, math, options, strutils, times, unittest]
import ../../src/config
import ../../src/auth/[jwt, tenant_context]
import ../../src/api/request_guards
import ../../src/db/[db_pool, planning_repositories]
import ../../src/forecast/forecast_builder
import ../../src/imports/import_gap_detection
import ../../src/integrations/[events_outbox, http_safety, notification_hub_adapter,
  notification_hub_client, workflow_engine_adapter, workflow_engine_client]
import ../../src/observability/logging
import ../../src/planner/planner_core
import ../../src/replay/duckdb_runner
import ../../src/services/replay_service
import ../../src/timeseries/time_series_loader
import ../../src/ui/routes as ui_routes

proc b64url(value: string): string =
  encode(value).replace("+", "-").replace("/", "_").replace("=", "")

proc testCfg(): AppConfig =
  result = loadConfig()
  result.jwtSecret = "test-only-signing-key-value-123456"
  result.apiKeyPepper = "test-only-pepper-value-123456"
  result.defaultAdminEmail = "ops@example.invalid"
  result.defaultAdminPassword = "test-only-password-value"

suite "10WH security, bounds, and hygiene regressions":
  test "ecosystem integrations default disabled and local-only":
    let cfg = loadConfig()
    check cfg.features.iotEnabled == false
    check cfg.features.notificationHubEnabled == false
    check cfg.features.workflowEngineEnabled == false
    check cfg.trustedProxyHeaders == false
    check cfg.integrations.workflowEngineUrl.startsWith("http://localhost")
    check postNotificationHubEvent(cfg, "t1", "evt", "id1", %*{}) == 204
    check postWorkflowTrigger(cfg, "t1", "src1", %*{}) == 204

  test "http safety validates URLs, path segments, headers, and timeouts":
    check clampIntegrationTimeoutMs(0) == DefaultIntegrationHttpTimeoutMs
    check clampIntegrationTimeoutMs(-10) == DefaultIntegrationHttpTimeoutMs
    check clampIntegrationTimeoutMs(99_999) == MaxIntegrationHttpTimeoutMs
    check clampIntegrationTimeoutMs(1200) == 1200
    check validateIntegrationBaseUrl("https://example.invalid/api/", "URL") == "https://example.invalid/api"
    expect ValueError: discard validateIntegrationBaseUrl("file:///etc/passwd", "URL")
    expect ValueError: discard validateIntegrationBaseUrl("http://user:pass@example.invalid", "URL")
    expect ValueError: discard validateIntegrationBaseUrl("http://example.invalid?x=1", "URL")
    expect ValueError: discard validateIntegrationBaseUrl("http://example.invalid\r\nX: 1", "URL")
    check validatePathSegment("wf_plan-01:v2", "workflowId") == "wf_plan-01:v2"
    expect ValueError: discard validatePathSegment("../admin", "workflowId")
    expect ValueError: discard validatePathSegment("a/b", "workflowId")
    expect ValueError: discard validatePathSegment("id?x=1", "workflowId")
    expect ValueError: discard validatePathSegment("id%2f..", "workflowId")
    expect ValueError: discard validatePathSegment("..", "workflowId")
    expect ValueError: discard validateHeaderValue("abc\r\nInjected: 1", "X-API-Key")

  test "integration adapters fail closed when disabled or given unsafe inputs":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    var cfg = testCfg()
    expect ValueError: discard buildWorkflowStatusRequest(cfg, "run-1")
    cfg.features.workflowEngineEnabled = true
    cfg.integrations.workflowEngineApiKey = ""
    expect ValueError: discard buildWorkflowStatusRequest(cfg, "run-1")
    cfg.integrations.workflowEngineApiKey = "fake_key_test"
    expect ValueError: discard buildWorkflowTriggerRequest(cfg, ctx, "../../etc", "src-1", %*{})
    expect ValueError: discard buildWorkflowStatusRequest(cfg, "run-1?admin=true")
    cfg.features.notificationHubEnabled = true
    cfg.integrations.notificationHubApiKey = "fake_key_test"
    cfg.integrations.notificationHubUrl = "ftp://example.invalid"
    let evt = buildOutboxEvent(ctx, "energy.test", "evt-1", odNotificationHub, %*{})
    expect ValueError: discard buildNotificationHubRequest(cfg, evt)

  test "production secret guard normalizes APP_ENV and rejects blanks":
    var cfg = testCfg()
    cfg.appEnv = "PRODUCTION"
    cfg.jwtSecret = "   "
    expect ValueError: requireProductionSecrets(cfg)
    cfg = testCfg()
    cfg.appEnv = "Production"
    cfg.apiKeyPepper = "change-me"
    expect ValueError: requireProductionSecrets(cfg)
    cfg = testCfg()
    cfg.appEnv = "production"
    requireProductionSecrets(cfg)

  test "jwt verification enforces HS256 header and integer exp":
    let cfg = testCfg()
    let ctx = fromJwtClaims("tenant-a", "Tenant A", "user-1", "operator")
    let valid = issueJwt(cfg, ctx)
    check verifyJwt(cfg, valid).isSome
    expect ValueError: discard issueJwt(cfg, ctx, 0)
    let noneHeader = b64url($(%*{"alg": "none", "typ": "JWT"}))
    let payload = b64url($(%*{
      "tenant_id": "tenant-a", "tenant_name": "Tenant A",
      "user_id": "user-1", "role": "operator",
      "exp": now().utc.toTime.toUnix + 3600
    }))
    let forgedNone = noneHeader & "." & payload & "." & hmacSha256(noneHeader & "." & payload, cfg)
    check verifyJwt(cfg, forgedNone).isNone
    let noExpPayload = b64url($(%*{
      "tenant_id": "tenant-a", "tenant_name": "Tenant A",
      "user_id": "user-1", "role": "operator"
    }))
    let hsHeader = b64url($(%*{"alg": "HS256", "typ": "JWT"}))
    let forgedNoExp = hsHeader & "." & noExpPayload & "." & hmacSha256(hsHeader & "." & noExpPayload, cfg)
    check verifyJwt(cfg, forgedNoExp).isNone

  test "logging redacts sensitive keys and credential patterns":
    check isSensitiveKey("api_key_pepper")
    check isSensitiveKey("Authorization")
    check isSensitiveKey("DATABASE_URL")
    check isSensitiveKey("Set-Cookie")
    check isSensitiveKey("jwt_secret")
    check isSensitiveKey("password_hash")
    check not isSensitiveKey("site_id")
    let redacted = sanitizeLogText("failed postgres" & "://admin:s3cr3t@db.local:5432/app cep_live_0123456789abcdef0123 Bearer abcdefghijklmnop1234")
    check not redacted.contains("s3cr3t")
    check not redacted.contains("0123456789abcdef0123")
    check not redacted.contains("abcdefghijklmnop1234")
    let entry = baseEntry("error", "test", "postgres" & "://u:pw@h/d", %*{
      "api_key_pepper": "hidden",
      "nested": {"authorization": "Bearer xyz", "ok": "yes"},
      "safe": "value"
    })
    check not entry.hasKey("api_key_pepper")
    check not entry["nested"].hasKey("authorization")
    check entry["nested"]["ok"].getStr == "yes"
    check not entry["message"].getStr.contains("pw@")

  test "db conninfo escapes backslashes and adds default connect_timeout":
    let info = postgresConnInfo("postgres" & "://usr:p%5C%27w@db.internal:5433/energy")
    check info.contains("password='p\\\\\\'w'")
    check info.contains("connect_timeout='10'")
    let explicit = postgresConnInfo("postgres" & "://usr:pw@db.internal/energy?connect_timeout=3")
    check not explicit.contains("connect_timeout='10'")

  test "forecast builder bounds horizon and skips non-finite readings":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    let start = parse("2026-01-01T00:00:00Z", "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())
    let window = QualifiedIntervalWindow(tenantId: "tenant-a", siteId: "site-a",
      windowStart: start, windowEnd: start + initDuration(hours = 1),
      readings: @[
        IntervalReading(tenantId: "tenant-a", siteId: "site-a", source: "csv", observedAt: start, intervalMins: 15, kw: NaN, kwh: 0, quality: rqActual),
        IntervalReading(tenantId: "tenant-a", siteId: "site-a", source: "csv", observedAt: start, intervalMins: 15, kw: 80.0, kwh: 20.0, quality: rqActual)
      ])
    let huge = buildForecast(ctx, window, start, start + initDuration(days = 400))
    check huge.status == "failed"
    check huge.failureReason.contains("maximum allowed intervals")
    let badStep = buildForecast(ctx, window, start, start + initDuration(hours = 1), 0)
    check badStep.status == "failed"
    let good = buildForecast(ctx, window, start, start + initDuration(hours = 1))
    check good.status == "ready"
    check confidenceBandCorrect(good)
    check good.p50.len == 4
    check good.p50[0]{"kw"}.getFloat == 80.0
    var poisoned = good
    poisoned.p90[0]["kw"] = %Inf
    check confidenceBandCorrect(poisoned) == false

  test "import gap detection prevents infinite loop and unbounded synthesis":
    var cfg = testCfg()
    let rows = @[
      %*{"observed_at": "2026-01-01T00:00:00Z", "source": "csv"},
      %*{"observed_at": "2026-01-01T00:45:00Z", "source": "csv"}
    ]
    let gaps = detectMissingIntervals("site-a", rows, cfg)
    check gaps.len == 2
    cfg.planner.intervalMins = 0
    expect ValueError: discard detectMissingIntervals("site-a", rows, cfg)
    cfg.planner.intervalMins = 15
    let hugeGap = @[
      %*{"observed_at": "2020-01-01T00:00:00Z", "source": "csv"},
      %*{"observed_at": "2026-01-01T00:00:00Z", "source": "csv"}
    ]
    expect ValueError: discard detectMissingIntervals("site-a", hugeGap, cfg)

  test "planner rejects non-finite forecast demand and checks action types directly":
    let ctx = fromApiKeyLookup("tenant-a", "Tenant A")
    expect ValueError:
      validateInput(ctx, PlannerInput(tenantId: "tenant-a", siteId: "s", tariffId: "t",
        confidenceBand: cbP90, forecastBandKw: NaN, inputSnapshot: %*{}))
    expect ValueError:
      validateInput(ctx, PlannerInput(tenantId: "tenant-a", siteId: "s", tariffId: "t",
        confidenceBand: cbP90, forecastBandKw: Inf, inputSnapshot: %*{}))
    let actions = %*[{"action_type": "curtail"}, {"action_type": "discharge_battery"}]
    check hasActionType(actions, "discharge_battery")
    check not hasActionType(actions, "charge_battery")
    check not hasActionType(newJNull(), "curtail")

  test "replay service bounds policies, validates window, and neutralizes CSV injection":
    check policiesFromBody(%*{"policies": ["planner", "PLANNER", "no_action"]}) == @["planner", "no_action"]
    expect ValueError: discard policiesFromBody(%*{"policies": []})
    expect ValueError: discard policiesFromBody(%*{"policies": ["planner", "planner", "planner", "planner", "planner", "planner", "planner"]})
    validateReplayWindow("2026-01-01T00:00:00Z", "2026-06-01T00:00:00Z")
    expect ValueError: validateReplayWindow("2026-06-01T00:00:00Z", "2026-01-01T00:00:00Z")
    expect ValueError: validateReplayWindow("2020-01-01T00:00:00Z", "2026-01-01T00:00:00Z")
    check csvSafeCell("=CMD|' /C calc'!A0") == "\"'=CMD|' /C calc'!A0\""
    check csvSafeCell("a\"b\nc") == "\"a\"\"b c\""

  test "rate limit bucket table stays bounded under high-cardinality callers":
    var cfg = testCfg()
    cfg.trustedProxyHeaders = true
    cfg.rateLimitWindowSeconds = 60
    cfg.rateLimitTenantRegisterPerMinute = 5
    for i in 0 ..< MaxRateLimitBuckets + 50:
      discard enforcePublicRateLimit(cfg, @[("X-Forwarded-For", "192.0.2." & $i)], "tenant_register")
    check rateLimitBucketCount() <= MaxRateLimitBuckets

  test "UI HTML escaper escapes single quotes for single-quoted attributes":
    let escaped = ui_routes.esc("x' onmouseover='alert(1)")
    check not escaped.contains("'")
    check escaped.contains("&#39;")

  test "duckdb runner rejects NUL paths and reports unavailable binary safely":
    let sample = @[ReplayIntervalRecord(observedAt: "2026-01-01T00:00:00Z", kw: 10.0, kwh: 2.5, quality: "actual")]
    expect ValueError: discard runDuckDbPolicyScan(sample, "duckdb\0evil")
    var caught = ""
    try:
      discard runDuckDbPolicyScan(sample, "definitely-missing-duckdb-binary-10wh")
    except ValueError as exc:
      caught = exc.msg
    check caught.contains("DUCKDB_RUNTIME_UNAVAILABLE")
    check caught.contains("DUCKDB_CLI_PATH=")
