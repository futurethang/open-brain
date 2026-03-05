# Open Brain: Architecture & Implementation Guide (v2)

## Executive Summary

This is your implementation-ready architecture for Open Brain — a Postgres-backed, MCP-accessible personal knowledge system. One database, one AI gateway (OpenRouter), one protocol (MCP). Every AI tool you use shares the same persistent memory of you.

The design prioritizes: **ship fast** (capturing thoughts by end of Weekend 1), **query well** (structured columns + semantic search + full-text fallback), and **stay secure** (three-tier sensitivity model for career/financial/personal content).

**Core insight driving every decision:** The embedding is the index, the metadata is a bonus. Semantic search via pgvector is so effective that even imperfect categorization doesn't break retrieval. Ship simple, refine classification later.

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────┐
│                    CAPTURE LAYER                         │
│  Claude Desktop │ Claude Code │ ChatGPT │ Slack │ CLI   │
└──────────┬──────────┬──────────┬──────────┬─────────────┘
           │          │          │          │
           ▼          ▼          ▼          ▼
┌─────────────────────────────────────────────────────────┐
│          MCP SERVER (Supabase Edge Function)             │
│  capture_thought │ semantic_search │ list_recent         │
│  get_thought │ get_related │ get_stats                   │
└──────────────────────────┬──────────────────────────────┘
           │               │
           ▼               ▼
┌──────────────────┐  ┌──────────────────────────────────┐
│ SLACK CAPTURE     │  │ PROCESSING (Edge Functions)       │
│ Edge Function     │  │ embed()  — OpenRouter             │
│ (parallel path)   │  │   → text-embedding-3-small        │
│                   │  │ extract_metadata()  — OpenRouter   │
│                   │  │   → gpt-4o-mini (swappable)       │
│                   │  │ Both run in PARALLEL               │
└──────────────────┘  └──────────────────────────────────┘
                           │
                           ▼
┌─────────────────────────────────────────────────────────┐
│              STORAGE (Supabase Postgres + pgvector)       │
│                                                          │
│  thoughts ──────── thought_versions                      │
│    │                                                     │
│    └── assets                                            │
│                                                          │
│  Indexes: pgvector (semantic) + GIN (full-text, arrays)  │
└─────────────────────────────────────────────────────────┘
                           │
                           ▼
┌─────────────────────────────────────────────────────────┐
│              BACKUP LAYER                                │
│  Weekly pg_dump (encrypted, local)                       │
│  Monthly offsite (B2 / S3 / Google Drive)                │
└─────────────────────────────────────────────────────────┘
```

### Key Architectural Decisions

| Decision | Choice | Why |
|----------|--------|-----|
| AI Gateway | OpenRouter (single key) | One account, one billing relationship. Swap models (embeddings, classification) without changing credentials. Future-proofs for any model. |
| MCP Server | Hosted (Supabase Edge Function) | No local server to keep running. Works from any device including mobile. Access key provides auth. |
| Capture paths | MCP + Slack (parallel) | MCP is primary (capture from any AI tool). Slack is supplementary (always open, mobile, visual confirmations). |
| Processing | Parallel embedding + extraction | Cuts capture round-trip from ~5s to ~2-3s. Speed matters for building the habit. |
| Schema | Structured columns + JSONB escape hatch | Dedicated columns for fields you'll filter on (category, people, sensitivity). JSONB for everything else. |
| Search | Hybrid (semantic + full-text) | Semantic handles meaning; full-text catches exact matches ("P1S bed adhesion"). |
| Security | 3-tier sensitivity + RLS + access key | Career/financial thoughts protected from casual AI searches. |

---

## Schema Design

### `thoughts` — The Core Table

```sql
-- ============================================================
-- OPEN BRAIN SCHEMA v2
-- Run in Supabase SQL Editor (Database → SQL Editor → New Query)
-- Execute each block separately
-- ============================================================

-- BLOCK 1: Enable extensions
CREATE EXTENSION IF NOT EXISTS vector;

-- BLOCK 2: Create thoughts table
CREATE TABLE thoughts (
  -- Identity
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  -- Content
  content       TEXT NOT NULL,
  title         TEXT,                    -- optional, AI-generated if blank
  summary       TEXT,                    -- AI-generated one-liner

  -- Embedding
  embedding     VECTOR(1536),            -- text-embedding-3-small via OpenRouter

  -- Classification (AI-extracted at ingest, human-correctable)
  thought_type  TEXT DEFAULT 'note',     -- note, decision, idea, reflection,
                                         -- meeting, person, project, reference
  category      TEXT,                    -- music, career, home, art, reading,
                                         -- travel, people, journal, finance, health

  -- Extracted entities
  people        TEXT[] DEFAULT '{}',     -- names mentioned
  topics        TEXT[] DEFAULT '{}',     -- key topics/themes
  action_items  JSONB DEFAULT '[]',      -- [{text, done, due_date}]

  -- Provenance
  source        TEXT DEFAULT 'manual',   -- manual, slack, claude, chatgpt, claude_code,
                                         -- evernote, notion, apple_notes, voice, email, web
  source_id     TEXT,                    -- original ID from source system
  source_url    TEXT,                    -- link back to original if applicable

  -- Access control
  sensitivity   TEXT DEFAULT 'normal',   -- normal, sensitive, private
                                         -- normal: fully MCP-visible
                                         -- sensitive: excluded from broad searches
                                         -- private: never returned via MCP

  -- Flexible metadata (escape hatch for anything else)
  metadata      JSONB DEFAULT '{}',      -- mood, energy, location, project_name,
                                         -- related_urls, migration_batch, etc.

  -- Timestamps
  captured_at   TIMESTAMPTZ DEFAULT NOW(), -- when thought actually occurred
  created_at    TIMESTAMPTZ DEFAULT NOW(), -- when record was created (ingest time)
  updated_at    TIMESTAMPTZ DEFAULT NOW(),

  -- Soft delete
  archived_at   TIMESTAMPTZ              -- NULL = active, set = archived
);

-- BLOCK 3: Create indexes
-- Semantic search (primary retrieval mechanism)
CREATE INDEX thoughts_embedding_idx ON thoughts
  USING ivfflat (embedding vector_cosine_ops)
  WITH (lists = 100);

-- Filtering indexes
CREATE INDEX thoughts_category_idx ON thoughts (category);
CREATE INDEX thoughts_type_idx ON thoughts (thought_type);
CREATE INDEX thoughts_captured_idx ON thoughts (captured_at DESC);
CREATE INDEX thoughts_source_idx ON thoughts (source);
CREATE INDEX thoughts_sensitivity_idx ON thoughts (sensitivity);
CREATE INDEX thoughts_people_idx ON thoughts USING GIN (people);
CREATE INDEX thoughts_topics_idx ON thoughts USING GIN (topics);

-- Full-text search (keyword fallback)
ALTER TABLE thoughts ADD COLUMN fts TSVECTOR
  GENERATED ALWAYS AS (
    to_tsvector('english', coalesce(title,'') || ' ' || content)
  ) STORED;
CREATE INDEX thoughts_fts_idx ON thoughts USING GIN (fts);

-- BLOCK 4: Auto-update timestamp trigger
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER thoughts_updated_at
  BEFORE UPDATE ON thoughts
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();
```

### `thought_versions` — Edit History (Phase 2+)

```sql
-- BLOCK 5: Version tracking (deploy when you start editing thoughts)
CREATE TABLE thought_versions (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  thought_id    UUID REFERENCES thoughts(id) ON DELETE CASCADE,
  content       TEXT NOT NULL,
  metadata      JSONB,                   -- snapshot of changed fields
  changed_at    TIMESTAMPTZ DEFAULT NOW(),
  change_source TEXT                     -- manual_edit, ai_reclassify, merge
);

CREATE INDEX versions_thought_idx ON thought_versions (thought_id, changed_at DESC);
```

### `assets` — Non-Text Content References (Phase 4)

```sql
-- BLOCK 6: Asset references (deploy when you're ready for Phase 4)
CREATE TABLE assets (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  -- What is it?
  name              TEXT NOT NULL,        -- "Song X Logic Session", "Kitchen Reno Budget"
  description       TEXT,                 -- searchable description
  description_embedding VECTOR(1536),     -- semantic search over descriptions

  -- Where does it live?
  asset_type        TEXT NOT NULL,        -- audio, image, spreadsheet, pdf, code_repo,
                                          -- logic_session, video, design_file, stl
  location_type     TEXT NOT NULL,        -- local_path, google_drive, icloud, github, url
  location_uri      TEXT NOT NULL,        -- actual path/URL/ID

  -- Link to a thought
  thought_id        UUID REFERENCES thoughts(id) ON DELETE SET NULL,

  -- Metadata
  file_size_bytes   BIGINT,
  mime_type         TEXT,
  metadata          JSONB DEFAULT '{}',   -- {bpm, key, duration} for music,
                                          -- {dimensions} for images,
                                          -- {material, print_time} for STL, etc.

  created_at        TIMESTAMPTZ DEFAULT NOW(),
  updated_at        TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX assets_type_idx ON assets (asset_type);
CREATE INDEX assets_thought_idx ON assets (thought_id);
CREATE INDEX assets_description_embedding_idx ON assets
  USING ivfflat (description_embedding vector_cosine_ops)
  WITH (lists = 50);
```

### Security (Row-Level Security)

```sql
-- BLOCK 7: Row-Level Security
ALTER TABLE thoughts ENABLE ROW LEVEL SECURITY;

-- Service role: full access (used by Edge Functions)
CREATE POLICY "Service role full access"
  ON thoughts FOR ALL
  USING (auth.role() = 'service_role');

-- If you later create a dedicated MCP role:
-- CREATE ROLE mcp_reader;
-- GRANT SELECT ON thoughts TO mcp_reader;
-- CREATE POLICY "MCP excludes private"
--   ON thoughts FOR SELECT
--   USING (sensitivity != 'private');

-- Same for assets when deployed
-- ALTER TABLE assets ENABLE ROW LEVEL SECURITY;
-- CREATE POLICY "Service role full access on assets"
--   ON assets FOR ALL
--   USING (auth.role() = 'service_role');
```

### Hybrid Search Function

```sql
-- BLOCK 8: Hybrid search combining semantic + keyword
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
```

### Simple Semantic Search (Nate-compatible, for MCP server)

```sql
-- BLOCK 9: Simple semantic search (used by MCP tools)
CREATE OR REPLACE FUNCTION match_thoughts(
  query_embedding VECTOR(1536),
  match_count INT DEFAULT 10,
  match_threshold FLOAT DEFAULT 0.5
)
RETURNS TABLE (
  id UUID,
  content TEXT,
  metadata JSONB,
  similarity FLOAT,
  created_at TIMESTAMPTZ,
  -- Extended fields beyond Nate's schema
  title TEXT,
  summary TEXT,
  thought_type TEXT,
  category TEXT,
  people TEXT[],
  topics TEXT[],
  action_items JSONB,
  source TEXT,
  sensitivity TEXT,
  captured_at TIMESTAMPTZ
) AS $$
  SELECT
    t.id,
    t.content,
    t.metadata,
    1 - (t.embedding <=> query_embedding) AS similarity,
    t.created_at,
    t.title,
    t.summary,
    t.thought_type,
    t.category,
    t.people,
    t.topics,
    t.action_items,
    t.source,
    t.sensitivity,
    t.captured_at
  FROM thoughts t
  WHERE t.archived_at IS NULL
    AND t.sensitivity != 'private'
    AND 1 - (t.embedding <=> query_embedding) > match_threshold
  ORDER BY t.embedding <=> query_embedding
  LIMIT match_count;
$$ LANGUAGE sql;
```

---

## MCP Server Specification

### Hosted on Supabase Edge Functions

The MCP server deploys as a Supabase Edge Function — same infrastructure as capture. Reachable from anywhere via URL. No local dependencies.

**Connection URL format:**
```
https://YOUR_PROJECT_REF.supabase.co/functions/v1/open-brain-mcp?key=YOUR_ACCESS_KEY
```

**Auth:** 64-character hex access key, passed as `?key=` parameter or `x-brain-key` header.

### V1 Tools (6 total)

#### `capture_thought` (write)

```typescript
{
  name: "capture_thought",
  description: "Save a thought to Open Brain. The system automatically generates embeddings and extracts metadata (category, type, people, topics, action items).",
  inputSchema: {
    type: "object",
    properties: {
      content:      { type: "string", description: "The thought to capture" },
      category:     { type: "string", description: "Optional override: music, career, home, art, reading, travel, people, journal, finance, health" },
      thought_type: { type: "string", description: "Optional override: note, decision, idea, reflection, meeting, person, project, reference" },
      sensitivity:  { type: "string", enum: ["normal", "sensitive", "private"], description: "Access level. Default: normal" },
      captured_at:  { type: "string", description: "ISO date if backdating. Default: now" },
      source:       { type: "string", description: "Where this came from. Auto-detected if not set." }
    },
    required: ["content"]
  }
}
```

**Processing pipeline (parallel):**
```
content received
  ├── OpenRouter: text-embedding-3-small → embedding (1536 dims)
  └── OpenRouter: gpt-4o-mini → extract {title, summary, category, thought_type, people, topics, action_items}
  │
  ▼ both complete
Store row in thoughts table
Return confirmation with extracted metadata
```

#### `search_thoughts` (read)

```typescript
{
  name: "search_thoughts",
  description: "Search Open Brain by meaning. Returns thoughts semantically similar to your query, with optional filters.",
  inputSchema: {
    type: "object",
    properties: {
      query:    { type: "string", description: "What to search for (searched by meaning, not just keywords)" },
      category: { type: "string", description: "Filter by category" },
      person:   { type: "string", description: "Filter to thoughts mentioning this person" },
      after:    { type: "string", description: "Only thoughts after this ISO date" },
      before:   { type: "string", description: "Only thoughts before this ISO date" },
      limit:    { type: "number", description: "Max results (default 10, max 50)" },
      threshold:{ type: "number", description: "Min similarity 0-1 (default 0.5, lower = broader)" }
    },
    required: ["query"]
  }
}
```

#### `list_recent` (read)

```typescript
{
  name: "list_recent",
  description: "Browse recently captured thoughts, newest first.",
  inputSchema: {
    type: "object",
    properties: {
      limit:    { type: "number", description: "How many (default 10, max 50)" },
      category: { type: "string", description: "Filter by category" },
      source:   { type: "string", description: "Filter by source (slack, claude, chatgpt, etc.)" }
    }
  }
}
```

#### `get_thought` (read)

```typescript
{
  name: "get_thought",
  description: "Retrieve a specific thought by ID.",
  inputSchema: {
    type: "object",
    properties: {
      id: { type: "string", description: "UUID of the thought" }
    },
    required: ["id"]
  }
}
```

#### `get_related` (read)

```typescript
{
  name: "get_related",
  description: "Find thoughts semantically related to a specific thought.",
  inputSchema: {
    type: "object",
    properties: {
      thought_id: { type: "string", description: "UUID of the thought to find relatives of" },
      limit:      { type: "number", description: "How many (default 5)" }
    },
    required: ["thought_id"]
  }
}
```

#### `get_stats` (read)

```typescript
{
  name: "get_stats",
  description: "Get stats and patterns from Open Brain — total thoughts, breakdowns by category/type, recent people and topics, capture streak.",
  inputSchema: {
    type: "object",
    properties: {
      period: { type: "string", description: "Time period: today, week, month, all (default: all)" }
    }
  }
}
```

### Sensitivity Enforcement

Every read tool automatically excludes `private` thoughts. The `sensitive` level is included in filtered searches (when you specifically ask about career or finance) but excluded from broad queries. This is enforced at the database level via the search functions — even a buggy MCP client can't leak private thoughts.

---

## Slack Capture Setup

Slack is a **parallel capture path** alongside MCP. It's worth setting up because:
- It's always open (desktop + mobile)
- Threaded confirmation replies give you immediate metadata feedback
- You can glance at the channel to review what you've been capturing

### Setup Summary (from Nate's guide)

1. Create private `#capture` channel in your Slack workspace
2. Create Slack app at api.slack.com/apps with scopes: `channels:history`, `groups:history`, `chat:write`
3. Deploy `ingest-thought` Edge Function (receives Slack webhooks)
4. Enable Event Subscriptions pointing at the Edge Function URL
5. Subscribe to bot events: `message.channels` AND `message.groups` (need both)

### Slack-Specific Gotchas

- **Duplicate entries:** Slack retries webhooks after 3 seconds. If processing takes longer (it can), you get duplicate rows. Harmless for search — the duplicates are identical. Clean up manually or add idempotency checking later.
- **Both event types required:** Public channels fire `message.channels`, private channels fire `message.groups`. Missing one = silent failures with no error.
- **Channel ID format:** Starts with `C`, found at bottom of channel details.

---

## Client Connection Reference

### Claude Desktop

Settings → Connectors → Add custom connector
- Name: `Open Brain`
- Remote MCP server URL: your MCP Connection URL (with `?key=`)

No JSON config files. No Node.js. No terminal.

### Claude Code

```bash
claude mcp add --transport http open-brain \
  https://YOUR_PROJECT_REF.supabase.co/functions/v1/open-brain-mcp \
  --header "x-brain-key: YOUR_ACCESS_KEY"
```

### ChatGPT (requires Plus/Pro)

1. Enable Developer Mode: Settings → Apps & Connectors → Advanced settings → toggle ON
2. Create connector: Settings → Apps & Connectors → Create
   - Name: `Open Brain`
   - MCP endpoint URL: your MCP Connection URL
   - Authentication: No Authentication (key is in URL)

Note: Enabling Developer Mode disables ChatGPT's built-in Memory. Your Open Brain replaces it — and works across every AI, not just ChatGPT.

### Cursor / VS Code / Other (stdio bridge)

```json
{
  "mcpServers": {
    "open-brain": {
      "command": "npx",
      "args": [
        "mcp-remote",
        "https://YOUR_PROJECT_REF.supabase.co/functions/v1/open-brain-mcp",
        "--header",
        "x-brain-key:${BRAIN_KEY}"
      ],
      "env": {
        "BRAIN_KEY": "your-access-key"
      }
    }
  }
}
```

Note: No space after colon in `x-brain-key:${BRAIN_KEY}` — some clients mangle spaces in args.

---

## OpenRouter Configuration

### Why OpenRouter

One API key handles both embedding generation and metadata extraction. You can swap models by changing a string — no new accounts, no new billing.

### Models Used

| Purpose | Model | OpenRouter ID | Cost |
|---------|-------|--------------|------|
| Embeddings | text-embedding-3-small | `openai/text-embedding-3-small` | ~$0.02/M tokens |
| Metadata extraction | GPT-4o Mini | `openai/gpt-4o-mini` | ~$0.15/M input tokens |

### Setup

1. Sign up at openrouter.ai
2. Create key at openrouter.ai/keys (name it `open-brain`)
3. Add $5 in credits (lasts months at this usage level)
4. Set as Supabase secret: `supabase secrets set OPENROUTER_API_KEY=your-key`

### Swapping Models Later

Browse openrouter.ai/models. Change the model string in your Edge Function code and redeploy. Just ensure embedding dimensions match (1536 for current setup). If you switch to a different-dimension embedding model, you'll need to re-embed all existing thoughts.

---

## Metadata Extraction Prompt

The LLM metadata extraction runs at ingest time via OpenRouter. Here's the system prompt for the extraction call:

```
You are a metadata extraction engine for a personal knowledge base.
Given a thought/note, extract the following as JSON:

{
  "title": "Brief title (5-8 words max)",
  "summary": "One-sentence summary",
  "thought_type": one of: "note", "decision", "idea", "reflection", "meeting", "person", "project", "reference",
  "category": one of: "music", "career", "home", "art", "reading", "travel", "people", "journal", "finance", "health", or null if unclear,
  "people": ["array", "of", "names", "mentioned"],
  "topics": ["array", "of", "key", "topics"],
  "action_items": [{"text": "action item description", "done": false}]
}

Rules:
- Extract ONLY what's explicitly present. Don't infer or fabricate.
- people: First names only unless last name is mentioned.
- topics: 2-5 key themes, not generic words.
- action_items: Only if the thought contains clear next steps.
- If nothing fits a field, use null or empty array.

Respond with ONLY the JSON object, no markdown, no explanation.
```

Extraction won't be perfect. That's fine — the embedding handles retrieval regardless of classification quality. The metadata is a convenience layer for filtering, not the primary search mechanism.

---

## Security Architecture

### Threat Model

| Threat | Likelihood | Impact | Mitigation |
|--------|-----------|--------|------------|
| Supabase breach | Low | High | Encryption at rest (Supabase default), RLS |
| MCP server exposure | Medium | High | 64-char access key on every request |
| AI tool data retention | Medium | Medium | Sensitivity levels exclude private thoughts |
| Accidental oversharing | Medium | Low-Med | Sensitivity filtering on every query |
| Device compromise | Low | High | Standard device security, rotatable keys |
| Slack channel compromise | Low | Medium | Private channel, workspace-level access |

### Security Layers

1. **Supabase RLS:** Service role only policy. Even a leaked anon key can't read thoughts.
2. **MCP access key:** 64-character random hex, checked on every request. Rotatable — generate a new one and update secrets + client configs.
3. **Sensitivity tiers:**
   - `normal` — fully visible to all MCP queries
   - `sensitive` — excluded from broad searches, visible in targeted queries (e.g., "what are my notes about career changes")
   - `private` — never returned via MCP. Only visible via direct Supabase dashboard queries.
4. **No credentials on client machines:** Hosted MCP means your Supabase service key lives only in Supabase secrets. Clients connect with the access key, which has no direct database access.

### Generating the Access Key

```bash
# Mac/Linux
openssl rand -hex 32

# Windows PowerShell
-join ((1..32) | ForEach-Object { '{0:x2}' -f (Get-Random -Maximum 256) })
```

Store as: `supabase secrets set MCP_ACCESS_KEY=your-key`

---

## Backup Strategy

### Weekly Automated Backup

```bash
#!/bin/bash
# open-brain-backup.sh
# Run via cron: 0 3 * * 0 /path/to/open-brain-backup.sh

DATE=$(date +%Y%m%d)
BACKUP_DIR="$HOME/backups/open-brain"
mkdir -p "$BACKUP_DIR"

# Dump database (content + metadata, skip raw vector data to save space)
pg_dump "$SUPABASE_DB_URL" \
  --no-owner \
  --no-privileges \
  -f "$BACKUP_DIR/open-brain-$DATE.sql"

# Compress
gzip "$BACKUP_DIR/open-brain-$DATE.sql"

# Encrypt
gpg --batch --yes --symmetric --cipher-algo AES256 \
  --passphrase-file "$HOME/.open-brain-backup-passphrase" \
  "$BACKUP_DIR/open-brain-$DATE.sql.gz"

# Clean up unencrypted
rm "$BACKUP_DIR/open-brain-$DATE.sql.gz"

# Keep last 8 weekly backups
ls -t "$BACKUP_DIR"/*.gpg | tail -n +9 | xargs rm -f 2>/dev/null

echo "Backup complete: open-brain-$DATE.sql.gz.gpg"
```

### Monthly Offsite

Copy the latest backup to a different cloud — B2, S3, or even Google Drive. Manual is fine for V1; automate with rclone later if you want.

### Verification (Quarterly)

```bash
# Decrypt
gpg --decrypt backup.sql.gz.gpg > backup.sql.gz
gunzip backup.sql.gz

# Restore to local Postgres
createdb open-brain-verify
psql open-brain-verify < backup.sql

# Verify
psql open-brain-verify -c "SELECT COUNT(*) FROM thoughts;"

# Cleanup
dropdb open-brain-verify
```

### What About Embeddings?

Don't worry about backing up embeddings separately. They're deterministically regeneratable from content. Your backup of the raw SQL (content, metadata, timestamps) is what's irreplaceable. Re-embedding costs pennies.

---

## Migration Strategy

### Priority Order

1. **Evernote** — irreplaceable songwriting content, highest priority
2. **Apple Notes** — current capture tool, recent context
3. **Claude Memory** — extract via prompt
4. **ChatGPT Memory** — extract via prompt
5. **Notion** — triage first, much may be stale

### Migration Pipeline (applies to all sources)

```
Export from source platform
  → Parse to plain text
  → For each note:
      → LLM classification:
          - Still relevant or purely historical?
          - Category, thought_type, people, topics
          - If long + multi-topic: suggest splits
      → Human review queue (you approve/modify)
      → Embed and store with source tracking
      → Preserve original dates as captured_at
```

### Evernote Specifics

Export format: `.enex` (XML-based). Parse with `enex2md` or Python XML libraries.

**Songwriting content safeguards:**
- Flag any note with music-related keywords for manual review
- Never auto-archive or auto-delete
- Store original HTML in `metadata.original_html` as insurance
- Create corresponding `assets` entries for referenced Logic sessions / audio files

### Apple Notes

No great export API. Options: Shortcuts app export, `apple-notes-export` (open-source), or manual copy for recent important notes.

### AI Memory Extraction

Prompt to run in Claude / ChatGPT:

```
I'm migrating to a personal knowledge system. Please export everything
you know about me — every memory, preference, project, person, and
pattern you've stored. Format each as a separate thought with:
- The content/fact
- Category (music, career, home, art, reading, etc.)
- Any people mentioned
- When you learned this (if you know)
```

Then capture each extracted thought into Open Brain via MCP.

### Deduplication (Post-Migration)

```sql
-- Find potential duplicates by embedding similarity
SELECT a.id, b.id,
       1 - (a.embedding <=> b.embedding) AS similarity,
       a.source, b.source,
       LEFT(a.content, 100) AS a_preview,
       LEFT(b.content, 100) AS b_preview
FROM thoughts a
JOIN thoughts b ON a.id < b.id
WHERE 1 - (a.embedding <=> b.embedding) > 0.95
  AND a.source != b.source
ORDER BY similarity DESC;
```

Flag for manual review. Merge (keeping metadata from both) rather than delete.

### Migration Tagging

All migrated notes get:
- `source` = origin platform
- `source_id` = original note ID
- `metadata.migrated_at` = timestamp
- `metadata.migration_batch` = batch identifier

---

## Phased Implementation Plan

### Phase 0: Foundation (Saturday morning)

**Goal:** Database exists, you can insert and query thoughts.

- [ ] Create Supabase project, save credentials
- [ ] Enable pgvector extension
- [ ] Run schema BLOCKS 1-4 in SQL Editor
- [ ] Run BLOCKS 7-9 (RLS + search functions)
- [ ] Get OpenRouter API key, add $5 credits
- [ ] Set secrets: `supabase secrets set OPENROUTER_API_KEY=your-key`
- [ ] Test: manually insert a thought via SQL, verify it stores

**Deliverable:** Working database with all indexes and search functions.

### Phase 1: MCP Server (Saturday afternoon → Sunday)

**Goal:** Capture and retrieve thoughts from Claude Desktop.

- [ ] Generate MCP access key, set as secret
- [ ] Create `open-brain-mcp` Edge Function
- [ ] Add `deno.json` with dependencies (@hono/mcp, @modelcontextprotocol/sdk, hono, zod, @supabase/supabase-js)
- [ ] Implement all 6 MCP tools
- [ ] Deploy: `supabase functions deploy open-brain-mcp --no-verify-jwt`
- [ ] Connect to Claude Desktop (Settings → Connectors)
- [ ] Test: capture 10 real thoughts, search for them semantically
- [ ] Connect to Claude Code: `claude mcp add --transport http open-brain ...`

**Deliverable:** Capturing and searching from Claude Desktop + Claude Code. **Start using this daily.**

### Phase 2: Slack Capture + Habit Building (Week 2)

**Goal:** Parallel capture path via Slack, build the daily habit.

- [ ] Create Slack app with required scopes
- [ ] Create private `#capture` channel
- [ ] Deploy `ingest-thought` Edge Function
- [ ] Connect Slack Event Subscriptions
- [ ] Test Slack capture end-to-end
- [ ] Optionally connect ChatGPT
- [ ] Build habit: aim for 5+ thoughts/day across all capture paths
- [ ] Iterate on metadata extraction prompt based on real classification quality

**Deliverable:** Three capture paths (Claude Desktop, Claude Code, Slack). Growing knowledge base.

### Phase 3: Evernote Migration (Weeks 3-4)

**Goal:** Songwriting notes and valuable Evernote content in the system.

- [ ] Export Evernote to .enex
- [ ] Build migration script with LLM classification
- [ ] Build review interface (CLI or simple web page)
- [ ] Process songwriting notes first (manual review all)
- [ ] Process remaining notes in batches with review
- [ ] Run dedup check
- [ ] Verify: count comparison, spot-check searches

**Deliverable:** Evernote content fully searchable in Open Brain.

### Phase 4: Assets + Remaining Migrations (Month 2)

**Goal:** Non-text content findable, other sources migrated.

- [ ] Run schema BLOCKS 5-6 (versions + assets tables)
- [ ] Add `search_assets` tool to MCP server
- [ ] Catalog Logic Pro sessions (directory scan → asset entries)
- [ ] Link key assets to thoughts
- [ ] Migrate Apple Notes
- [ ] Migrate Claude Memory + ChatGPT Memory
- [ ] Triage Notion (much may be stale — be ruthless)

**Deliverable:** Full knowledge base with asset references.

### Phase 5: Automation + Refinement (Month 3)

- [ ] Set up weekly backup cron job
- [ ] Build weekly review habit using get_stats + get_related
- [ ] Build simple CLI (`ob capture`, `ob search`, `ob recent`) if desired
- [ ] Tune sensitivity levels based on actual usage
- [ ] Clean up any migration artifacts

### Phase 6+: Future Extensions

Each of these is a standalone project that plugs into the existing infrastructure:

- **Voice capture:** Whisper API → text → capture_thought pipeline
- **Browser extension:** Web clipper → capture_thought with source_url
- **Calendar integration:** Link thoughts to events/time periods
- **Automated insights:** Weekly digest Edge Function
- **Multi-user:** Shared categories visible to your wife (new RLS policies)
- **Email integration:** Forward-to-capture email address

---

## Cost Estimate

| Component | Monthly Cost | Notes |
|-----------|-------------|-------|
| Supabase Free Tier | $0 | 500MB limit, pauses after 1 week inactivity |
| Supabase Pro | $25 | Recommended for reliability + PITR backups |
| OpenRouter (embeddings) | ~$0.01 | ~600 thoughts/month at 200 tokens each |
| OpenRouter (metadata) | ~$0.50 | GPT-4o Mini for classification |
| **Total (Free Tier)** | **~$0.51/month** | |
| **Total (Pro)** | **~$25.51/month** | |

**Recommendation:** Start on free tier. If you're using it daily after 2 weeks, upgrade to Pro. The $25/month buys you no-pause reliability, daily automatic backups, and point-in-time recovery. Worth it for brain infrastructure.

---

## Tech Stack Summary

| Component | Technology | Why |
|-----------|-----------|-----|
| Database | Supabase Postgres + pgvector | Managed, cheap, battle-tested |
| AI Gateway | OpenRouter | One key for all models, swap anytime |
| Embeddings | text-embedding-3-small (via OpenRouter) | Best price/performance at personal scale |
| Metadata extraction | GPT-4o Mini (via OpenRouter) | Fast, cheap, swappable |
| MCP Server | Supabase Edge Function (Deno/TypeScript) | Hosted, no local dependencies |
| MCP Framework | @hono/mcp + @modelcontextprotocol/sdk | Proven stack for hosted MCP |
| Slack capture | Supabase Edge Function + Slack Events API | Parallel capture path with visual confirmations |
| Backup | pg_dump + GPG + cron | Simple, proven, encrypted |
| Search | Hybrid: pgvector (semantic) + tsvector (keyword) | Meaning + exact match coverage |

---

## Credential Tracker Template

Copy this to a secure note before you start:

```
=== OPEN BRAIN CREDENTIALS ===

# Supabase (Step 0)
Project Ref:
Database Password:
Project URL:
Service Role Key:

# OpenRouter (Step 0)
API Key:

# MCP Server (Step 1)
Access Key:
MCP Server URL:
MCP Connection URL (with key):

# Slack (Step 2, if using)
Workspace:
Channel ID:
Bot Token (xoxb-):
Edge Function URL (ingest-thought):

# Connection strings
Claude Desktop Connector URL:
Claude Code command:
ChatGPT Connector URL:
```

---

## Quick Reference: What to Build This Weekend

**Saturday Morning (Phase 0, ~1 hour):**
1. Create Supabase project
2. Enable pgvector
3. Run all SQL blocks
4. Get OpenRouter key, set secrets

**Saturday Afternoon → Sunday (Phase 1, ~3-4 hours):**
1. Generate access key
2. Build + deploy MCP Edge Function
3. Connect Claude Desktop
4. Capture your first 10 real thoughts
5. Search for them and see the magic

**Monday onward:**
Capture 5+ thoughts per day. The system compounds — every thought makes the next search smarter.
