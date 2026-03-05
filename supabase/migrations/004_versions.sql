-- ============================================================
-- 004_versions.sql — Edit history
-- ============================================================
-- Phase 4: Run when you start editing thoughts.
-- Before any content update, snapshot the old version here.
-- Lightweight insurance — not full event sourcing.
-- ============================================================

CREATE TABLE IF NOT EXISTS thought_versions (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  thought_id    UUID REFERENCES thoughts(id) ON DELETE CASCADE,
  content       TEXT NOT NULL,
  metadata      JSONB,           -- snapshot of fields that changed
  changed_at    TIMESTAMPTZ DEFAULT NOW(),
  change_source TEXT             -- manual_edit, ai_reclassify, merge, migration
);

CREATE INDEX IF NOT EXISTS versions_thought_idx
  ON thought_versions (thought_id, changed_at DESC);

ALTER TABLE thought_versions ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Service role full access on versions"
  ON thought_versions FOR ALL
  USING (auth.role() = 'service_role');
