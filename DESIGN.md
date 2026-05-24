# Design Brief — Commercial Energy Curtailment Planning Engine

Tone: industrial operations, dense but readable, evidence-led.

Visual hierarchy: peak risk and plan status first; then confidence band, constraints, savings, rejected actions, and next operator action.

Components: semantic data tables with chart fallbacks, status badges for feasible/rejected/expired/accepted/modified, import error tables, replay comparison tables, plan action cards, integration health banners, confirmation modals.

Responsive baseline: test 390px, 768px, 1440px. Mobile critical flow is open plan alert → inspect binding constraints → accept/reject with reason using ≥44px targets.

Accessibility: WCAG 2.1 AA; keyboard actions; focus trap in modals; no color-only risk; chart summaries and table fallback.

Performance: first-load JS under 150KB compressed; load charting only on dashboard/replay routes.

Evidence gates: MOBILE_VIEWPORT_PASS, FRONTEND_IMPECCABLE_AUDIT_PASS, FRONTEND_IMPECCABLE_POLISH_PASS, PRIVACY_MATRIX_PASS, BUNDLE_DYNAMIC_IMPORT_AUDIT_PASS.
