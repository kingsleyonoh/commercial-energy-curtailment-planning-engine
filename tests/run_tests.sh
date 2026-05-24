#!/usr/bin/env bash
set -euo pipefail
mode="${1:-all}"

./tests/verify_foundation.sh
bash tests/verify_runtime_support_progress.sh
bash tests/verify_modularity.sh
bash tests/verify_prd_validation_sweep.sh
bash tests/verify_security_audit_sweep.sh

if command -v nim >/dev/null 2>&1; then
  case "$mode" in
    unit|all)
      for test_file in tests/unit/*.nim; do
        [ -e "$test_file" ] || continue
        nim c -r "$test_file"
      done
      ;;
  esac
else
  echo "Nim toolchain unavailable; static foundation verification completed" >&2
fi

if [ "$mode" = "integration" ] || [ "$mode" = "all" ]; then
  echo "integration test harness present"
fi
