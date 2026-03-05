# Architecture

A concise reference for Open Brain's architecture. For the full deep-dive including schema DDL, MCP tool specifications, and decision rationale, see [ARCHITECTURE_FULL.md](ARCHITECTURE_FULL.md).

## System Overview

```
Capture (Claude, ChatGPT, Slack, CLI, Voice)
  ↓
MCP Server (Supabase Edge Function, hosted)
  ↓
Processing (OpenRouter: embed + classify in parallel)
  ↓
Storage (Supabase Postgres + pgvector)
  ↓
Retrieval (MCP Server → any AI tool)
```

## Key Decisions

| Decision | Choice | Alternative Considered |
|----------|--------|----------------------|
| Database | Supabase Postgres + pgvector | Self-hosted Postgres, Pinecone, Weaviate |
| AI gateway | OpenRouter (single key) | Direct OpenAI + Anthropic (two keys, two billing) |
| MCP hosting | Supabase Edge Function | Local MCP server (goes offline with laptop) |
| Schema | Structured columns + JSONB | All-JSONB metadata blob (simpler but unqueryable) |
| Search | Hybrid (semantic + full-text) | Semantic only (misses exact keyword matches) |
| Security | 3-tier sensitivity + RLS | Boolean public/private (too coarse) |
| Embedding model | text-embedding-3-small (1536d) | text-embedding-3-large (3072d, overkill at this scale) |
| Extraction model | gpt-4o-mini via OpenRouter | Claude Haiku (equivalent, but OpenRouter keeps it swappable) |

## Data Model

### thoughts (core table)
- `content` — the raw thought text
- `embedding` — 1536-dimension vector for semantic search
- `title`, `summary` — AI-generated at ingest
- `thought_type` — note, decision, idea, reflection, meeting, person, project, reference
- `category` — configurable in `supabase/functions/_shared/brain.ts`
- `people[]`, `topics[]` — GIN-indexed arrays for fast filtering
- `action_items` — JSONB array of `{text, done, due_date}`
- `source` — where it came from (claude, slack, evernote, etc.)
- `sensitivity` — normal, sensitive, private
- `metadata` — JSONB escape hatch for anything else
- `captured_at` — when the thought originally occurred
- `created_at`, `updated_at` — database timestamps
- `archived_at` — soft delete

### assets (Phase 4)
Pointers to non-text content (Logic sessions, spreadsheets, code repos). Searchable via embedded descriptions.

### thought_versions (Phase 4)
Lightweight edit history. Snapshots old content before updates.

## MCP Tools

| Tool | Type | Purpose |
|------|------|---------|
| `capture_thought` | Write | Save a thought with auto-embedding + classification |
| `search_thoughts` | Read | Semantic search with optional filters |
| `list_recent` | Read | Browse recent thoughts |
| `get_thought` | Read | Retrieve by ID |
| `get_related` | Read | Find semantically similar thoughts |
| `get_stats` | Read | Counts, patterns, capture streak |

## Processing Pipeline

Every captured thought goes through the same pipeline regardless of source:

```
content received
  ├── OpenRouter: embed (text-embedding-3-small → 1536d vector)
  └── OpenRouter: classify (gpt-4o-mini → title, summary, category, type, people, topics, actions)
  │   (these run in PARALLEL)
  ▼
  Store in Postgres → return confirmation
```

If classification fails, the thought is still stored with default metadata. Content is never lost due to an extraction error.

## Security Model

1. **Supabase RLS** — service role only, blocks anon/public access
2. **MCP access key** — 64-char hex on every request, rotatable
3. **Sensitivity tiers** — normal (MCP-visible), sensitive (targeted queries only), private (never via MCP)
4. **Hosted MCP** — DB credentials stay on Supabase, never on client machines
