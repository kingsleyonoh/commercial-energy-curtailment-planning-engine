#!/usr/bin/env bash
set -euo pipefail
support_item='[FIX] Phase 1: Data, Tenant, and Planning Core support — run security audit sweep — PRD N/A (runtime support)'
grep -Fq -- "- [x] $support_item" docs/progress.md || {
  echo "Phase 1 security audit support item must be completed in docs/progress.md" >&2
  exit 1
}
grep -Fq "Phase 1 security audit sweep" docs/progress.md || {
  echo "Phase 1 security audit sweep must include evidence in docs/progress.md" >&2
  exit 1
}
secret_report="$(bash scripts/scan-secrets.sh --mode all)" || {
  echo "$secret_report" >&2
  exit 1
}
tracked_env_files="$(git ls-files '.env' '.env.*' | grep -v '^\.env\.example$' || true)"
if [ -n "$tracked_env_files" ]; then
  echo "local-only env files must not be tracked:" >&2
  echo "$tracked_env_files" >&2
  exit 1
fi
if grep -R "getEnv" -n src --include='*.nim' | grep -v '^src/config.nim:'; then
  echo "environment variables must be read through src/config.nim only" >&2
  exit 1
fi
if grep -Eq 'execProcess\([^\n]*(cfg\.jwtSecret|jwtSecret)|args = \[[^\]]*(cfg\.jwtSecret|jwtSecret)' src/auth/jwt.nim; then
  echo "JWT signing secret must not be passed as a process argument" >&2
  exit 1
fi
grep -Fq 'hmacSha256Bytes(cfg.jwtSecret, unsignedToken)' src/auth/jwt.nim || {
  echo "JWT HMAC must use in-process SHA-256 HMAC helper" >&2
  exit 1
}
grep -Fq 'constantTimeEquals(hmacSha256(unsignedToken, cfg), parts[2])' src/auth/jwt.nim || {
  echo "JWT verification must use constant-time signature comparison" >&2
  exit 1
}
grep -Fq 'OS CSPRNG /dev/urandom is required for API keys' src/auth/api_keys.nim || {
  echo "API key generation must use OS CSPRNG and fail closed" >&2
  exit 1
}
grep -Fq 'digest(? || '\'':'\'' || ?, '\''sha256'\'')' src/db/repositories.nim || {
  echo "API key hashes must use parameterized pgcrypto digest with pepper" >&2
  exit 1
}
grep -Fq 'password_hash = crypt(?, u.password_hash)' src/db/repositories.nim || {
  echo "password verification must use pgcrypto crypt against the stored hash" >&2
  exit 1
}
grep -Fq 'cfg.defaultAdminPassword == "change-me"' src/config.nim || {
  echo "production config must reject the default admin password" >&2
  exit 1
}
grep -Fq 'DEFAULT_ADMIN_PASSWORD must be set in production' src/config.nim || {
  echo "production default admin password guard message missing" >&2
  exit 1
}
grep -Fq 'requireProductionSecrets(cfg)' src/setup.nim || {
  echo "nimble setup must run production secret guards before seeding" >&2
  exit 1
}
grep -Fq 'maxUploadBytes*: int' src/config.nim || {
  echo "MAX_UPLOAD_BYTES configuration missing" >&2
  exit 1
}
grep -Fq 'MAX_UPLOAD_BYTES=1048576' .env.example || {
  echo ".env.example must document MAX_UPLOAD_BYTES" >&2
  exit 1
}
grep -Fq 'ecRateLimited = "RATE_LIMITED"' src/api/errors.nim || {
  echo "RATE_LIMITED error code missing" >&2
  exit 1
}
grep -Fq 'of ecRateLimited: 429' src/api/errors.nim || {
  echo "rate limit errors must return HTTP 429" >&2
  exit 1
}
grep -Fq 'ecPayloadTooLarge = "PAYLOAD_TOO_LARGE"' src/api/errors.nim || {
  echo "PAYLOAD_TOO_LARGE error code missing" >&2
  exit 1
}
grep -Fq 'of ecPayloadTooLarge: 413' src/api/errors.nim || {
  echo "oversized request bodies must return HTTP 413" >&2
  exit 1
}
grep -Fq 'enforcePublicRateLimit(cfg, headers, "tenant_register")' src/api/routes.nim || {
  echo "tenant registration must enforce the 5/min/IP public rate limit" >&2
  exit 1
}
grep -Fq 'enforcePublicRateLimit(cfg, headers, "auth_login")' src/api/routes.nim || {
  echo "auth login must enforce the 10/min/IP public rate limit" >&2
  exit 1
}
grep -Fq 'enforceAuthenticatedRateLimit(cfg, tenant, "plans_create")' src/api/routes.nim || {
  echo "authenticated plan creation must enforce the 30/min tenant-aware rate limit" >&2
  exit 1
}
grep -Fq 'enforceAuthenticatedRateLimit(cfg, tenant, "tenant_me")' src/api/routes.nim || {
  echo "tenant profile endpoint must enforce the 120/min authenticated rate limit" >&2
  exit 1
}
grep -Fq 'trustedProxyHeaders*: bool' src/config.nim || {
  echo "TRUST_PROXY_HEADERS configuration missing for forwarded-header rate-limit safety" >&2
  exit 1
}
grep -Fq 'TRUST_PROXY_HEADERS=false' .env.example || {
  echo ".env.example must document TRUST_PROXY_HEADERS=false default" >&2
  exit 1
}
grep -Fq 'clientIp(headers, cfg.trustedProxyHeaders)' src/api/request_guards.nim || {
  echo "public IP rate limiting must not trust forwarded headers unless configured" >&2
  exit 1
}
grep -Fq 'authenticatedSubject(ctx)' src/api/request_guards.nim || {
  echo "authenticated endpoint rate limiting must key by tenant/user/API-key subject, not spoofable IP headers" >&2
  exit 1
}
grep -Fq 'rejectOversizedBody(cfg, rawBody)' src/api/routes.nim || {
  echo "routes must reject over-limit bodies before JSON parsing" >&2
  exit 1
}
grep -Fq 'ensureImportPayloadWithinLimit(cfg, body)' src/imports/import_service.nim || {
  echo "import service must cap content before CSV/JSON parsing" >&2
  exit 1
}
node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.readFileSync(p, 'utf8');
const routes = read('src/api/routes.nim');
const requestGuards = fs.existsSync('src/api/request_guards.nim') ? read('src/api/request_guards.nim') : '';
const config = read('src/config.nim');
const envExample = read('.env.example');
const repositories = read('src/db/repositories.nim') + '\n' + read('src/db/planning_repositories.nim');
const migrations = read('migrations/002_phase1_core_schema.sql') + '\n' + read('migrations/003_phase1_operations_schema.sql');
const requiredRateConfig = [
  ['rateLimitTenantProfilePerMinute', 'RATE_LIMIT_TENANT_PROFILE_PER_MINUTE=120'],
  ['rateLimitSiteWritePerMinute', 'RATE_LIMIT_SITE_WRITE_PER_MINUTE=60'],
  ['rateLimitSiteReadPerMinute', 'RATE_LIMIT_SITE_READ_PER_MINUTE=120'],
  ['rateLimitAssetWritePerMinute', 'RATE_LIMIT_ASSET_WRITE_PER_MINUTE=60'],
  ['rateLimitAssetReadPerMinute', 'RATE_LIMIT_ASSET_READ_PER_MINUTE=120'],
  ['rateLimitImportPerMinute', 'RATE_LIMIT_IMPORT_PER_MINUTE=20'],
  ['rateLimitForecastWritePerMinute', 'RATE_LIMIT_FORECAST_WRITE_PER_MINUTE=30'],
  ['rateLimitForecastReadPerMinute', 'RATE_LIMIT_FORECAST_READ_PER_MINUTE=120'],
  ['rateLimitPlanWritePerMinute', 'RATE_LIMIT_PLAN_WRITE_PER_MINUTE=30'],
  ['rateLimitPlanReadPerMinute', 'RATE_LIMIT_PLAN_READ_PER_MINUTE=120']
];
for (const [field, envToken] of requiredRateConfig) {
  if (!config.includes(`${field}*: int`)) errors.push(`authenticated rate-limit config field missing: ${field}`);
  if (!envExample.includes(envToken)) errors.push(`.env.example must document ${envToken}`);
}
const authenticatedLimits = [
  ['handleTenantMe', 'tenant_me'],
  ['handleCreateSite', 'sites_create'],
  ['handleListSites', 'sites_list'],
  ['handleCreateAsset', 'assets_create'],
  ['handleListAssets', 'assets_list'],
  ['handleImportReadings', 'imports_readings'],
  ['handleImportTariffs', 'imports_tariffs'],
  ['handleImportAssets', 'imports_assets'],
  ['handleImportForecasts', 'imports_forecasts'],
  ['handleCreateForecast', 'forecasts_create'],
  ['handleGetForecast', 'forecasts_get'],
  ['handleCreatePlan', 'plans_create'],
  ['handleListPlans', 'plans_list'],
  ['handleGetPlan', 'plans_get']
];
for (const [handler, key] of authenticatedLimits) {
  const re = new RegExp(`proc ${handler}\\*[\\s\\S]*?enforceAuthenticatedRateLimit\\(cfg, tenant, "${key}"\\)[\\s\\S]*?if not limit\\.allowed: return rateLimitFailure\\(limit\\)`);
  if (!re.test(routes)) errors.push(`${handler} must enforce authenticated endpoint rate limit ${key}`);
}
const mutatingHandlers = [
  ['handleCreateSite', 'create sites'],
  ['handleCreateAsset', 'create assets'],
  ['handleImportReadings', 'import readings'],
  ['handleImportTariffs', 'import tariffs'],
  ['handleImportAssets', 'import assets'],
  ['handleImportForecasts', 'import forecasts'],
  ['handleCreateForecast', 'create forecasts'],
  ['handleCreatePlan', 'create plans']
];
for (const [handler, action] of mutatingHandlers) {
  const re = new RegExp(`proc ${handler}\\*[\\s\\S]*?requireRole\\(tenant,[\\s\\S]*?"${action}"[\\s\\S]*?if roleFailure\\.isSome: return roleFailure\\.get`);
  if (!re.test(routes)) errors.push(`${handler} must require an authorized tenant role for ${action}`);
}
const tenantScopedQueries = [
  'FROM sites WHERE tenant_id = ?::uuid',
  'FROM assets WHERE tenant_id = ?::uuid',
  'FROM forecasts WHERE tenant_id = ?::uuid AND id = ?::uuid',
  "FROM tariffs WHERE tenant_id = ?::uuid AND site_id = ?::uuid AND status = 'active'",
  'FROM curtailment_plans WHERE tenant_id = ?::uuid AND id = ?::uuid',
  'FROM curtailment_plans WHERE tenant_id = ?::uuid'
];
for (const token of tenantScopedQueries) {
  if (!repositories.includes(token)) errors.push(`tenant-scoped repository query missing token: ${token}`);
}
const tenantCompositeConstraints = [
  'CONSTRAINT fk_assets_tenant_site',
  'CONSTRAINT fk_interval_readings_tenant_site',
  'REFERENCES sites(tenant_id, id)'
];
for (const token of tenantCompositeConstraints) {
  if (!migrations.includes(token)) errors.push(`tenant/site composite FK protection missing: ${token}`);
}
if (routes.includes('api_key_hash')) errors.push('API route layer must not serialize api_key_hash');
if (/except CatchableError as exc:\s*fail\([^\n]*exc\.msg/.test(routes)) errors.push('route handlers must not return raw exception messages to clients');
for (const token of ['rateLimitTenantRegisterPerMinute', 'rateLimitAuthLoginPerMinute', 'Retry-After', 'clientIp']) {
  if (!(routes + '\n' + requestGuards).includes(token)) errors.push(`public rate limit implementation missing token: ${token}`);
}
for (const token of ['proc authenticatedLimitFor', 'authenticatedSubject(ctx)', 'clientIp(headers, cfg.trustedProxyHeaders)', 'if not trustProxyHeaders: return "direct-client"']) {
  if (!requestGuards.includes(token)) errors.push(`authenticated/forwarded-header rate limit implementation missing token: ${token}`);
}
if (/password_hash[^\n]*RETURNING|RETURNING[^\n]*password_hash/.test(repositories)) errors.push('repositories must not return password_hash to API/service records');
if (errors.length > 0) {
  console.error('Phase 1 security audit sweep failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Phase 1 security audit sweep passed: secrets, auth, tenant isolation, and access-control criteria verified');
NODE
