#!/usr/bin/env bash
set -euo pipefail
mode="${1:-all}"

./tests/verify_foundation.sh
bash tests/verify_runtime_support_progress.sh
bash tests/verify_modularity.sh
bash tests/verify_prd_validation_sweep.sh
bash tests/verify_phase1_prd_validation_sweep.sh
bash tests/verify_security_audit_sweep.sh
bash tests/verify_phase1_security_audit_sweep.sh
bash tests/verify_phase1_core_schema.sh
bash tests/verify_batch_007.sh
bash tests/verify_batch_007_validation_recovery.sh
bash tests/verify_batch_008.sh
bash tests/verify_batch_008_validation_recovery.sh
bash tests/verify_batch_009.sh
bash tests/verify_batch_009_validation_recovery.sh
bash tests/verify_batch_010_validation_recovery.sh
bash tests/verify_batch_012_stale_forecast_recovery.sh
bash tests/verify_batch_013_e2e_gate_honesty.sh
bash tests/verify_batch_013_runnable_server_preflight.sh
bash tests/verify_batch_014_phase2_surface.sh
bash tests/verify_batch_014_validation_recovery.sh
bash tests/verify_batch_014_bugfix_recovery.sh
bash tests/verify_batch_015_ui_screens.sh
bash tests/verify_batch_015_bugfix_ui_admin_validation.sh
bash tests/verify_batch_016_feedback_replay.sh
bash tests/verify_batch_016_business_drift_recovery.sh
# Batch 017 verifies tests/e2e/batch017-journeys.spec.ts live journey coverage.
bash tests/verify_batch_017_playwright_flows.sh
# Batch 018 verifies Phase 2 import/replay close-out recovery evidence.
bash tests/verify_batch_018_phase2_closeout_recovery.sh
bash tests/verify_batch_018_live_e2e_stack.sh
bash tests/verify_batch_018_bugfix_e2e_locator.sh
bash tests/verify_phase3_optional_integrations.sh
bash tests/verify_batch_019_observability_release.sh
bash tests/verify_phase3_final_evidence_audit.sh
bash tests/verify_playwright_npx_resolution.sh
bash tests/verify_phase1_live_harness_resilience.sh
if [ "$mode" = "integration" ] || [ "$mode" = "all" ]; then
  bash tests/verify_phase1_tenant_integrity_live.sh
  bash tests/verify_phase1_planning_schema_live.sh
fi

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
