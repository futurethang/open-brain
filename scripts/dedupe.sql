-- ============================================================
-- dedupe.sql — Find potential duplicates after migration
-- ============================================================
-- Run this after completing any migration (Evernote, Notion, etc.)
-- to find thoughts that might be duplicates across sources.
--
-- This uses embedding similarity to find semantically identical
-- thoughts regardless of minor wording differences.
--
-- Review the results manually — merge or delete as appropriate.
-- Never auto-delete: duplicates from different sources may have
-- different metadata worth preserving.
-- ============================================================

-- Find cross-source duplicates (similarity > 0.95)
SELECT
  a.id AS id_a,
  b.id AS id_b,
  ROUND((1 - (a.embedding <=> b.embedding))::numeric, 4) AS similarity,
  a.source AS source_a,
  b.source AS source_b,
  a.captured_at AS date_a,
  b.captured_at AS date_b,
  LEFT(a.content, 120) AS preview_a,
  LEFT(b.content, 120) AS preview_b
FROM thoughts a
JOIN thoughts b ON a.id < b.id  -- avoid self-matches and reverse pairs
WHERE 1 - (a.embedding <=> b.embedding) > 0.95
  AND a.source != b.source  -- only cross-source duplicates
  AND a.archived_at IS NULL
  AND b.archived_at IS NULL
ORDER BY similarity DESC
LIMIT 100;

-- Optionally: find within-source duplicates (Slack retry dupes, etc.)
-- SELECT
--   a.id AS id_a,
--   b.id AS id_b,
--   ROUND((1 - (a.embedding <=> b.embedding))::numeric, 4) AS similarity,
--   a.source,
--   a.created_at AS created_a,
--   b.created_at AS created_b,
--   LEFT(a.content, 120) AS preview
-- FROM thoughts a
-- JOIN thoughts b ON a.id < b.id
-- WHERE 1 - (a.embedding <=> b.embedding) > 0.99
--   AND a.source = b.source
--   AND a.archived_at IS NULL
--   AND b.archived_at IS NULL
--   AND ABS(EXTRACT(EPOCH FROM (a.created_at - b.created_at))) < 60  -- within 60 seconds
-- ORDER BY similarity DESC
-- LIMIT 50;
