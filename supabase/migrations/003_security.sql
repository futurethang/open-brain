-- ============================================================
-- 003_security.sql — Row-Level Security
-- ============================================================
-- Phase 0: Run after 002_search.sql
-- Locks down the thoughts table so only the service role
-- (used by Edge Functions) has access.
-- ============================================================

ALTER TABLE thoughts ENABLE ROW LEVEL SECURITY;

-- Service role: full CRUD (used by Edge Functions)
CREATE POLICY "Service role full access"
  ON thoughts FOR ALL
  USING (auth.role() = 'service_role');

-- NOTE: If you later create a dedicated MCP database role with
-- restricted access, add a policy like:
--
--   CREATE ROLE mcp_reader;
--   GRANT SELECT ON thoughts TO mcp_reader;
--   CREATE POLICY "MCP excludes private"
--     ON thoughts FOR SELECT
--     USING (sensitivity != 'private');
--
-- For now, sensitivity filtering is handled in application code
-- (the MCP server and search functions both enforce it).
