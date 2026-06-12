#!/usr/bin/env bash
set -euo pipefail

file_size_violations="$(find src tests migrations -type f \( -name '*.nim' -o -name '*.sh' -o -name '*.sql' \) -print0 \
  | xargs -0 wc -l \
  | awk '$2 != "total" && $1 > 250 { print }')"
if [ -n "$file_size_violations" ]; then
  echo "file-size violations (>250 lines):" >&2
  echo "$file_size_violations" >&2
  exit 1
fi

function_violations="$(find src tests -type f -name '*.nim' -print0 \
  | xargs -0 awk '
    /^(proc|func)[[:space:]]/ {
      if (name != "" && count > 40) print file ":" start ": " count " lines: " name
      name = $0
      file = FILENAME
      start = FNR
      count = 1
      next
    }
    name != "" { count++ }
    ENDFILE {
      if (name != "" && count > 40) print file ":" start ": " count " lines: " name
      name = ""
      count = 0
    }
  ')"
if [ -n "$function_violations" ]; then
  echo "function-length violations (>40 lines):" >&2
  echo "$function_violations" >&2
  exit 1
fi

echo "modularity verification passed"
