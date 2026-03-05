-- ============================================================
-- 001_foundation.sql — Core thoughts table
-- ============================================================
-- Phase 0: Run this first.
-- Prerequisites: Enable pgvector extension in Supabase dashboard
--   Database → Extensions → search "vector" → flip ON
-- ============================================================

CREATE EXTENSION IF NOT EXISTS vector;

-- -----------------------------------------------------------
-- Thoughts table
-- -----------------------------------------------------------
-- Each row is one thought: content, embedding, metadata.
-- The embedding powers semantic search. The columns power filtering.
-- The JSONB metadata field is the escape hatch for anything else.
-- -----------------------------------------------------------

CREATE TABLE IF NOT EXISTS thoughts (
  -- Identity
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  -- Content
  content       TEXT NOT NULL,
  title         TEXT,
  summary       TEXT,

  -- Embedding (1536 dims = text-embedding-3-small via OpenRouter)
  -- If you change models, update this dimension + re-embed everything.
  embedding     VECTOR(1536),

  -- Classification (AI-extracted at ingest, human-correctable)
  thought_type  TEXT DEFAULT 'note',
  category      TEXT,

  -- Extracted entities (arrays for GIN-indexed filtering)
  people        TEXT[] DEFAULT '{}',
  topics        TEXT[] DEFAULT '{}',
  action_items  JSONB DEFAULT '[]',

  -- Provenance
  source        TEXT DEFAULT 'manual',
  source_id     TEXT,
  source_url    TEXT,

  -- Access control
  sensitivity   TEXT DEFAULT 'normal',

  -- Flexible metadata (your escape hatch)
  metadata      JSONB DEFAULT '{}',

  -- Timestamps
  captured_at   TIMESTAMPTZ DEFAULT NOW(),
  created_at    TIMESTAMPTZ DEFAULT NOW(),
  updated_at    TIMESTAMPTZ DEFAULT NOW(),

  -- Soft delete
  archived_at   TIMESTAMPTZ
);

-- -----------------------------------------------------------
-- Indexes
-- -----------------------------------------------------------

-- Semantic search (primary retrieval mechanism)
CREATE INDEX IF NOT EXISTS thoughts_embedding_idx ON thoughts
  USING ivfflat (embedding vector_cosine_ops)
  WITH (lists = 100);

-- Filtering
CREATE INDEX IF NOT EXISTS thoughts_category_idx ON thoughts (category);
CREATE INDEX IF NOT EXISTS thoughts_type_idx ON thoughts (thought_type);
CREATE INDEX IF NOT EXISTS thoughts_captured_idx ON thoughts (captured_at DESC);
CREATE INDEX IF NOT EXISTS thoughts_source_idx ON thoughts (source);
CREATE INDEX IF NOT EXISTS thoughts_sensitivity_idx ON thoughts (sensitivity);
CREATE INDEX IF NOT EXISTS thoughts_people_idx ON thoughts USING GIN (people);
CREATE INDEX IF NOT EXISTS thoughts_topics_idx ON thoughts USING GIN (topics);

-- Full-text search (keyword fallback for exact matches)
ALTER TABLE thoughts ADD COLUMN IF NOT EXISTS fts TSVECTOR
  GENERATED ALWAYS AS (
    to_tsvector('english', coalesce(title, '') || ' ' || content)
  ) STORED;
CREATE INDEX IF NOT EXISTS thoughts_fts_idx ON thoughts USING GIN (fts);

-- -----------------------------------------------------------
-- Auto-update timestamp trigger
-- -----------------------------------------------------------

CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS thoughts_updated_at ON thoughts;
CREATE TRIGGER thoughts_updated_at
  BEFORE UPDATE ON thoughts
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();
