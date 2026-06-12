#!/usr/bin/env bash
set -euo pipefail

support_item='[FIX] Phase 0: Project Foundation support — run security audit sweep — PRD N/A (runtime support)'

grep -Fq -- "- [x] $support_item" docs/progress.md || {
  echo "security audit sweep support item must be completed in docs/progress.md" >&2
  exit 1
}

grep -Fq "Security audit sweep" docs/progress.md || {
  echo "security audit sweep must include evidence in docs/progress.md" >&2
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

getenv_outside_config="$(grep -R "getEnv" -n src --include='*.nim' | grep -v '^src/config.nim:' || true)"
if [ -n "$getenv_outside_config" ]; then
  echo "environment variables must be read through src/config.nim only:" >&2
  echo "$getenv_outside_config" >&2
  exit 1
fi

grep -q 'requireProductionSecrets\*' src/config.nim || { echo "production secret validation function missing" >&2; exit 1; }
grep -q 'JWT_SECRET must be set in production' src/config.nim || { echo "JWT_SECRET production guard missing" >&2; exit 1; }
grep -q 'API_KEY_PEPPER must be set in production' src/config.nim || { echo "API_KEY_PEPPER production guard missing" >&2; exit 1; }

grep -q 'requireTenant\*' src/auth/tenant_context.nim || { echo "tenant access-control guard missing" >&2; exit 1; }
grep -q 'tenant context required before data access' src/auth/tenant_context.nim || { echo "tenant access-control guard must fail closed" >&2; exit 1; }
grep -q 'hasRole\*' src/auth/tenant_context.nim || { echo "role authorization helper missing" >&2; exit 1; }

grep -q 'profiles: \["optional"\]' docker-compose.yml || { echo "optional services must be profile-gated" >&2; exit 1; }

echo "security audit sweep passed"
