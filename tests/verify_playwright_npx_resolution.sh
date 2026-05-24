#!/usr/bin/env bash
set -euo pipefail

output_file="${TMPDIR:-/tmp}/cep_playwright_npx_resolution.log"
if npx playwright test --list >"$output_file" 2>&1; then
  if grep -q "Cannot find module '@playwright/test'" "$output_file"; then
    echo "Playwright npx resolution failed: @playwright/test import leaked into no-install npx path" >&2
    cat "$output_file" >&2
    exit 1
  fi
  cat "$output_file"
  echo "Playwright npx resolution passed"
else
  status=$?
  cat "$output_file" >&2
  exit "$status"
fi
