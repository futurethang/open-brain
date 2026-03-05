-- ============================================================
-- 002_search.sql — Search functions
-- ============================================================
-- Phase 0: Run after 001_foundation.sql
-- Creates two search functions:
--   match_thoughts  — simple semantic search (used by MCP tools)
--   hybrid_search   — semantic + keyword blend (advanced queries)
-- ============================================================

-- -----------------------------------------------------------
-- match_thoughts: Simple semantic search
-- -----------------------------------------------------------
-- Used by the MCP server's search_thoughts tool.
-- Takes an embedding, returns thoughts ranked by similarity.
-- Automatically excludes archived and private thoughts.
-- -----------------------------------------------------------

CREATE OR REPLACE FUNCTION match_thoughts(
  query_embedding VECTOR(1536),
  match_count INT DEFAULT 10,
  match_threshold FLOAT DEFAULT 0.5
)
RETURNS TABLE (
  id UUID,
  content TEXT,
  title TEXT,
  summary TEXT,
  thought_type TEXT,
  category TEXT,
  people TEXT[],
  topics TEXT[],
  action_items JSONB,
  source TEXT,
  sensitivity TEXT,
  metadata JSONB,
  captured_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ,
  similarity FLOAT
) AS $$
  SELECT
    t.id,
    t.content,
    t.title,
    t.summary,
    t.thought_type,
    t.category,
    t.people,
    t.topics,
    t.action_items,
    t.source,
    t.sensitivity,
    t.metadata,
    t.captured_at,
    t.created_at,
    1 - (t.embedding <=> query_embedding) AS similarity
  FROM thoughts t
  WHERE t.archived_at IS NULL
    AND t.sensitivity != 'private'
    AND 1 - (t.embedding <=> query_embedding) > match_threshold
  ORDER BY t.embedding <=> query_embedding
  LIMIT match_count;
$$ LANGUAGE sql;

-- -----------------------------------------------------------
-- hybrid_search: Semantic + keyword blend
-- -----------------------------------------------------------
-- Combines pgvector similarity with tsvector keyword matching.
-- Weights: 70% semantic, 30% keyword (configurable in config/brain.ts).
-- Supports filtering by category, person, date range, sensitivity.
-- -----------------------------------------------------------

CREATE OR REPLACE FUNCTION hybrid_search(
  query_embedding VECTOR(1536),
  query_text TEXT,
  match_count INT DEFAULT 10,
  min_sensitivity TEXT DEFAULT 'normal',
  category_filter TEXT DEFAULT NULL,
  person_filter TEXT DEFAULT NULL,
  after_date TIMESTAMPTZ DEFAULT NULL,
  before_date TIMESTAMPTZ DEFAULT NULL
)
RETURNS TABLE (
  id UUID,
  content TEXT,
  title TEXT,
  summary TEXT,
  thought_type TEXT,
  category TEXT,
  people TEXT[],
  topics TEXT[],
  action_items JSONB,
  source TEXT,
  sensitivity TEXT,
  metadata JSONB,
  captured_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ,
  similarity FLOAT,
  keyword_rank FLOAT,
  combined_score FLOAT
) AS $$
  WITH semantic AS (
    SELECT t.id,
           1 - (t.embedding <=> query_embedding) AS similarity
    FROM thoughts t
    WHERE t.archived_at IS NULL
      AND (
        min_sensitivity = 'private'
        OR (min_sensitivity = 'sensitive' AND t.sensitivity IN ('normal', 'sensitive'))
        OR (min_sensitivity = 'normal' AND t.sensitivity = 'normal')
      )
      AND (category_filter IS NULL OR t.category = category_filter)
      AND (person_filter IS NULL OR person_filter = ANY(t.people))
      AND (after_date IS NULL OR t.captured_at >= after_date)
      AND (before_date IS NULL OR t.captured_at <= before_date)
    ORDER BY t.embedding <=> query_embedding
    LIMIT match_count * 3
  ),
  keyword AS (
    SELECT t.id,
           ts_rank(t.fts, websearch_to_tsquery('english', query_text)) AS rank
    FROM thoughts t
    WHERE t.fts @@ websearch_to_tsquery('english', query_text)
      AND t.archived_at IS NULL
      AND (
        min_sensitivity = 'private'
        OR (min_sensitivity = 'sensitive' AND t.sensitivity IN ('normal', 'sensitive'))
        OR (min_sensitivity = 'normal' AND t.sensitivity = 'normal')
      )
    LIMIT match_count * 3
  ),
  combined AS (
    SELECT
      COALESCE(s.id, k.id) AS id,
      COALESCE(s.similarity, 0) AS similarity,
      COALESCE(k.rank, 0) AS keyword_rank,
      (COALESCE(s.similarity, 0) * 0.7 + COALESCE(k.rank, 0) * 0.3) AS combined_score
    FROM semantic s
    FULL OUTER JOIN keyword k ON s.id = k.id
    ORDER BY (COALESCE(s.similarity, 0) * 0.7 + COALESCE(k.rank, 0) * 0.3) DESC
    LIMIT match_count
  )
  SELECT
    t.id, t.content, t.title, t.summary, t.thought_type,
    t.category, t.people, t.topics, t.action_items,
    t.source, t.sensitivity, t.metadata,
    t.captured_at, t.created_at,
    c.similarity, c.keyword_rank, c.combined_score
  FROM combined c
  JOIN thoughts t ON t.id = c.id
  ORDER BY c.combined_score DESC;
$$ LANGUAGE sql;
