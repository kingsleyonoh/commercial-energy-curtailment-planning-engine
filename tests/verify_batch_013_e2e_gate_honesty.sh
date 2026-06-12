#!/usr/bin/env bash
set -euo pipefail

batch="013"
gate=".yolo/gates/e2e-batch-${batch}.md"
endpoint_paths=(
  "src/api/routes.nim"
  "src/api/request_guards.nim"
  "src/api/errors.nim"
  "src/main.nim"
)

changed_paths="$({
  git diff --name-only HEAD -- "${endpoint_paths[@]}"
  git ls-files --others --exclude-standard -- "${endpoint_paths[@]}"
} | sort -u)"

if [ -z "$changed_paths" ]; then
  echo "Batch ${batch} E2E honesty check skipped: no endpoint/security route changes relative to HEAD"
  exit 0
fi

if [ ! -f "$gate" ]; then
  echo "Batch ${batch} E2E gate missing while endpoint/security route files changed:" >&2
  echo "$changed_paths" >&2
  exit 1
fi

gate_body="$(cat "$gate")"
result="$(printf '%s\n' "$gate_body" | awk -F': *' '$1 == "result" { print $2; exit }')"
endpoints_touched="$(printf '%s\n' "$gate_body" | awk -F': *' '$1 == "endpoints_touched" { print tolower($2); exit }')"

if [ "$result" = "SKIPPED_NO_ENDPOINTS" ] || [ "$endpoints_touched" = "no" ]; then
  echo "Batch ${batch} E2E gate cannot claim SKIPPED_NO_ENDPOINTS/endpoints_touched:no while endpoint/security route files changed:" >&2
  echo "$changed_paths" >&2
  exit 1
fi

case "$result" in
  PASSED|FAILED)
    ;;
  *)
    echo "Batch ${batch} E2E gate result must be PASSED or FAILED when endpoint/security route files changed; got: ${result:-<missing>}" >&2
    exit 1
    ;;
esac

if [ "$result" = "PASSED" ] && printf '%s\n' "$gate_body" | grep -Eq '^endpoints_tested: *(N/A|none|skipped)$'; then
  echo "Batch ${batch} E2E gate cannot claim PASSED without naming endpoints tested" >&2
  exit 1
fi

echo "Batch ${batch} E2E honesty check passed: endpoint changes require truthful E2E gate result=${result}"
