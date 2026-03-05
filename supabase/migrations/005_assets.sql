-- ============================================================
-- 005_assets.sql — Non-text content references
-- ============================================================
-- Phase 4: Run when you're ready to catalog external files.
-- Assets are POINTERS with semantic descriptions — the actual
-- files live wherever they live (local, Google Drive, iCloud, etc.).
-- The description embedding makes them findable via semantic search.
-- ============================================================

CREATE TABLE IF NOT EXISTS assets (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  -- What is it?
  name              TEXT NOT NULL,
  description       TEXT,
  description_embedding VECTOR(1536),

  -- Where does it live?
  asset_type        TEXT NOT NULL,    -- audio, image, spreadsheet, pdf,
                                      -- code_repo, logic_session, video,
                                      -- design_file, stl, midi
  location_type     TEXT NOT NULL,    -- local_path, google_drive, icloud,
                                      -- dropbox, github, url
  location_uri      TEXT NOT NULL,    -- the actual path/URL/ID

  -- Link to a thought (optional)
  thought_id        UUID REFERENCES thoughts(id) ON DELETE SET NULL,

  -- File metadata
  file_size_bytes   BIGINT,
  mime_type         TEXT,
  metadata          JSONB DEFAULT '{}',   -- flexible per asset_type:
                                          -- music: {bpm, key, duration, tempo}
                                          -- image: {width, height, format}
                                          -- stl:   {material, print_time, weight}
                                          -- code:  {language, framework, repo_url}

  created_at        TIMESTAMPTZ DEFAULT NOW(),
  updated_at        TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS assets_type_idx ON assets (asset_type);
CREATE INDEX IF NOT EXISTS assets_thought_idx ON assets (thought_id);
CREATE INDEX IF NOT EXISTS assets_location_type_idx ON assets (location_type);

CREATE INDEX IF NOT EXISTS assets_description_embedding_idx ON assets
  USING ivfflat (description_embedding vector_cosine_ops)
  WITH (lists = 50);

ALTER TABLE assets ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Service role full access on assets"
  ON assets FOR ALL
  USING (auth.role() = 'service_role');

-- Trigger for updated_at
DROP TRIGGER IF EXISTS assets_updated_at ON assets;
CREATE TRIGGER assets_updated_at
  BEFORE UPDATE ON assets
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();
