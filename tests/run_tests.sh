#!/usr/bin/env bash
set -euo pipefail
mode="${1:-all}"

./tests/verify_foundation.sh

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
