#!/usr/bin/env bash
set -euo pipefail

# Regression test for YOLO runtime support items in docs/progress.md.
# Runtime-generated [FIX]/[BUG] items use PRD N/A, and the project foundation
# verifier must accept them instead of treating them as malformed PRD-derived work.
bash tests/verify_foundation.sh
