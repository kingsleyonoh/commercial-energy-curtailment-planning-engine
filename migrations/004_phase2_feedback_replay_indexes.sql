-- Phase 2 feedback/replay safeguards.
CREATE UNIQUE INDEX IF NOT EXISTS idx_operator_feedback_tenant_plan_unique
  ON operator_feedback (tenant_id, plan_id);
