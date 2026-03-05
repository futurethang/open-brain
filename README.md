# Open Brain

A database-backed personal knowledge system accessible to any AI tool via [MCP](https://modelcontextprotocol.io). One brain, every AI, persistent memory that never starts from zero.

```
You → type a thought anywhere (Claude, ChatGPT, Slack, CLI)
     → auto-embedded, classified, stored in Postgres
     → searchable by meaning from any MCP-compatible AI tool
```

## Why

Every AI platform builds memory as a lock-in feature. Claude's memory doesn't know what you told ChatGPT. ChatGPT's memory doesn't follow you into Cursor. Your knowledge is hostage to whichever tool you happened to use last.

Open Brain fixes this. Your thoughts live in a Postgres database you control. Every AI tool connects to the same brain via MCP. Switch tools whenever you want — your context comes with you.

## What You Get

- **Semantic search** — find thoughts by meaning, not keywords
- **Structured metadata** — AI-extracted categories, people, topics, action items
- **Sensitivity tiers** — control what your AI tools can see (normal / sensitive / private)
- **Hybrid search** — semantic + full-text for both fuzzy and exact matching
- **Multiple capture paths** — MCP (from any AI), Slack, CLI
- **Asset references** — link to Logic sessions, spreadsheets, repos, anything
- **Portable** — standard Postgres. Export anytime. No vendor lock-in.

## Architecture

```
┌─────────────────────────────────────────────┐
│              CAPTURE LAYER                   │
│  Claude │ ChatGPT │ Cursor │ Slack │ CLI    │
└────────────────────┬────────────────────────┘
                     ▼
┌─────────────────────────────────────────────┐
│        MCP SERVER (Supabase Edge Function)   │
│  capture │ search │ recent │ related │ stats │
└────────────────────┬────────────────────────┘
                     ▼
┌──────────────┐  ┌──────────────────────────┐
│  OpenRouter   │  │  Supabase Postgres       │
│  (embed +     │  │  + pgvector              │
│   classify)   │  │  + full-text search      │
└──────────────┘  └──────────────────────────┘
```

## Quick Start

See **[docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md)** for the full progressive build guide.

**Weekend overview:**

| Phase | Time | What you get |
|-------|------|-------------|
| 0 — Foundation | ~1 hour | Database with schema, indexes, search functions |
| 1 — MCP Server | ~3 hours | Capture + search from Claude Desktop & Claude Code |
| 2 — Slack Capture | ~1 hour | Parallel capture path with visual confirmations |

After that, you're live. Phases 3–6 cover migration, assets, backups, and extensions — build them as you need them.

## Project Structure

```
open-brain/
├── README.md                          ← you are here
├── CLAUDE.md                          ← project context for AI coding agents
├── LICENSE                            ← MIT
├── .env.example                       ← required environment variables
│
├── supabase/
│   ├── config.toml                    ← Supabase project config
│   ├── migrations/
│   │   ├── 001_foundation.sql         ← thoughts table, indexes, triggers
│   │   ├── 002_search.sql             ← search functions (semantic, hybrid)
│   │   ├── 003_security.sql           ← RLS policies
│   │   ├── 004_versions.sql           ← edit history (Phase 4)
│   │   └── 005_assets.sql             ← non-text content references (Phase 4)
│   │
│   └── functions/
│       ├── _shared/
│       │   └── brain.ts               ← ALL config: categories, models, prompts
│       ├── open-brain-mcp/            ← MCP server (the main interface)
│       │   ├── index.ts
│       │   └── deno.json
│       └── ingest-thought/            ← Slack webhook handler
│           ├── index.ts
│           └── deno.json
│
├── scripts/
│   ├── backup.sh                      ← weekly encrypted pg_dump
│   ├── migrate-evernote.ts            ← Evernote .enex → Open Brain (Phase 3)
│   └── dedupe.sql                     ← post-migration dedup query
│
└── docs/
    ├── IMPLEMENTATION.md              ← progressive build guide (start here)
    ├── ARCHITECTURE.md                ← full architecture deep-dive
    ├── CUSTOMIZATION.md               ← making it yours
    ├── SECURITY.md                    ← threat model + hardening guide
    ├── MIGRATION.md                   ← platform-specific migration playbooks
    └── TROUBLESHOOTING.md             ← common issues + fixes
```

## Customization

Open Brain is designed to be forked and personalized. The main customization surface is **`supabase/functions/_shared/brain.ts`** — it defines your categories, thought types, sensitivity levels, and the LLM extraction prompt. See [docs/CUSTOMIZATION.md](docs/CUSTOMIZATION.md) for details.

Everything that varies between deployments lives in environment variables or config. The code itself is generic infrastructure.

## Cost

| Component | Monthly Cost |
|-----------|-------------|
| Supabase (free tier) | $0 |
| Supabase (Pro — recommended) | $25 |
| OpenRouter API | ~$0.50 |
| **Total** | **$0.50 – $25.50** |

## Prior Art

Inspired by [Nate B. Jones](https://www.youtube.com/@natebenjones)'s Open Brain concept. This implementation extends his architecture with structured metadata columns, hybrid search, sensitivity tiers, asset references, and an open-source-friendly project structure.

## License

MIT — see [LICENSE](LICENSE).
