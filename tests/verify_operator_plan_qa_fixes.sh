#!/usr/bin/env bash
set -euo pipefail
python - <<'PY'
from pathlib import Path
routes = Path('src/ui/routes.nim').read_text()
planner = Path('src/planner/planner_core.nim').read_text()
service = Path('src/services/planning_service.nim').read_text()
checks = [
    ('operator action table renderer', 'proc actionRows' in routes and 'Forecast driver' in routes),
    ('operator rejected action table renderer', 'proc rejectionRows' in routes and 'Rejection reason' in routes),
    ('raw JSON no longer used for plan risk/savings cards', 'jsonSummary(plan{"risk_summary"})' not in routes and 'jsonSummary(plan{"savings_estimate"})' not in routes),
    ('plan export filename is explicit json', 'curtailment-plan-' in routes and '.json' in routes),
    ('planner action forecast driver object', 'forecast_band_driver' in planner),
    ('planner action kwh and window fields', '"kwh"' in planner and 'window_start' in planner and 'window_end' in planner),
    ('forecast peak supports object summary formats', 'peak_kw' in service and 'points' in service),
    ('zero forecast bands fall back to asset telemetry for operator driver evidence', 'fallbackForecastBandKw' in service and 'meter_kw' in service and 'forecast_kw' in service),
]
failed = [name for name, ok in checks if not ok]
if failed:
    raise SystemExit('Missing operator plan QA fixes: ' + '; '.join(failed))
print('OPERATOR_PLAN_QA_FIXES_PASS')
PY
