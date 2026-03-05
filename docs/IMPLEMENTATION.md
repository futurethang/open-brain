# Implementation Guide

A progressive build plan for Open Brain. Each phase is self-contained — you get value at the end of every phase. Don't skip ahead; don't optimize prematurely.

> **This guide is designed to be paired with an AI coding assistant.** Each phase includes a prompt you can hand directly to Claude Code (or Cursor, etc.) to implement that phase. The prompts reference the architecture and config files in this repo so your assistant has full context.

---

## Prerequisites

- [Supabase account](https://supabase.com) (free tier works)
- [OpenRouter account](https://openrouter.ai) with $5 in credits
- [Supabase CLI](https://supabase.com/docs/guides/cli/getting-started) installed
- Node.js 18+ (for Supabase CLI)
- This repo cloned locally

### Install Supabase CLI

```bash
# Mac with Homebrew
brew install supabase/tap/supabase

# Windows with Scoop
scoop bucket add supabase https://github.com/supabase/scoop-bucket.git
scoop install supabase

# Linux or Mac without Homebrew
npm install -g supabase
```

### Credential Tracker

Copy this somewhere safe and fill in as you go:

```
=== OPEN BRAIN CREDENTIALS ===

# Supabase (Phase 0)
Project Ref:
Database Password:
Project URL:
Service Role Key:
Database Connection String:

# OpenRouter (Phase 0)
API Key:

# MCP Server (Phase 1)
Access Key:
MCP Server URL:
MCP Connection URL (with key):

# Slack (Phase 2, optional)
Workspace:
Channel ID:
Bot Token (xoxb-):
Ingest Function URL:

# Client Connections
Claude Desktop Connector URL:
Claude Code command:
ChatGPT Connector URL:
```

---

## Phase 0 — Foundation (~1 hour)

**Goal:** Database exists with schema, indexes, and search functions. You can manually insert and query thoughts.

**What you're building:** The storage layer. No UI, no MCP, just a working Postgres database with pgvector.

### Steps

1. **Create Supabase project**
   - Go to [supabase.com/dashboard](https://supabase.com/dashboard) → New Project
   - Name: `open-brain`
   - Generate a strong database password → **save to credential tracker**
   - Pick region closest to you (Seattle → `us-west-1`)
   - Wait 1-2 minutes for provisioning
   - Copy your **Project ref** from the URL: `supabase.com/dashboard/project/THIS_PART`

2. **Enable pgvector**
   - Dashboard → Database → Extensions → search "vector" → flip ON

3. **Run migrations**
   - Dashboard → SQL Editor → New Query
   - Paste and run `supabase/migrations/001_foundation.sql`
   - New Query → paste and run `supabase/migrations/002_search.sql`
   - New Query → paste and run `supabase/migrations/003_security.sql`

4. **Save connection details**
   - Dashboard → Settings (gear) → API
   - Copy **Project URL** and **Service role key** → credential tracker
   - ⚠️ Treat the service role key like a password

5. **Get OpenRouter key**
   - [openrouter.ai/keys](https://openrouter.ai/keys) → Create Key → name it `open-brain`
   - Copy to credential tracker
   - Add $5 under Credits

6. **Link Supabase CLI**
   ```bash
   supabase login
   supabase link --project-ref YOUR_PROJECT_REF
   ```

7. **Set secrets**
   ```bash
   supabase secrets set OPENROUTER_API_KEY=your-openrouter-key
   ```

### Verify

- Dashboard → Table Editor → `thoughts` table should exist with all columns
- Dashboard → Database → Functions → `match_thoughts` and `hybrid_search` should exist

### ✅ Phase 0 complete when:
You can see the thoughts table in the dashboard with all columns and indexes.

---

## Phase 1 — MCP Server (~3 hours)

**Goal:** Capture and search thoughts from Claude Desktop and Claude Code.

**What you're building:** A Supabase Edge Function that speaks MCP. This is the core interface between your brain and every AI tool.

> **Reference files for the implementing agent:**
> - `CLAUDE.md` — project context, constraints, code patterns, gotchas
> - `supabase/functions/_shared/brain.ts` — categories, types, extraction prompt, model config
> - `supabase/functions/open-brain-mcp/deno.json` — pinned dependencies
> - `supabase/migrations/001_foundation.sql` — thoughts table schema
> - `supabase/migrations/002_search.sql` — match_thoughts + hybrid_search DB functions

### Claude Code Implementation Prompt

Hand this to Claude Code with this repo as context:

````
I'm building an MCP server for my Open Brain project — a personal knowledge
system backed by Supabase Postgres + pgvector.

**Read these files first — they contain everything you need:**
- `CLAUDE.md` — project context, Deno/Supabase constraints, OpenRouter call patterns, MCP server scaffold
- `supabase/functions/_shared/brain.ts` — all categories, types, models, extraction prompt
- `supabase/migrations/001_foundation.sql` — the thoughts table schema
- `supabase/migrations/002_search.sql` — the match_thoughts and hybrid_search DB functions
- `supabase/functions/open-brain-mcp/deno.json` — pinned dependencies
- `.env.example` — environment variables

**What to build:**
Replace the placeholder at `supabase/functions/open-brain-mcp/index.ts`
with a working MCP server implementing these 6 tools:

1. `capture_thought` — accepts content + optional overrides (category,
   thought_type, sensitivity, captured_at, source). Runs embedding generation
   and metadata extraction IN PARALLEL via OpenRouter, then inserts into the
   thoughts table. Returns the created thought with extracted metadata.

2. `search_thoughts` — accepts a query string + optional filters (category,
   person, after, before, limit, threshold). Embeds the query via OpenRouter,
   then calls `match_thoughts()` DB function. Returns results ranked by
   similarity.

3. `list_recent` — returns the N most recent thoughts (by captured_at),
   with optional category and source filters. Excludes archived and private.

4. `get_thought` — retrieves a single thought by UUID.

5. `get_related` — takes a thought_id, fetches its embedding, then finds
   the N nearest neighbors (excluding itself). Uses `match_thoughts()`.

6. `get_stats` — returns counts by category and type, most mentioned people,
   most common topics, total thought count, and capture streak. Accepts an
   optional period filter (today, week, month, all).

**Technical requirements:**
- This is a Supabase Edge Function running on Deno (NOT Node.js)
- Use the dependencies pinned in deno.json: @hono/mcp, @modelcontextprotocol/sdk, hono, zod, @supabase/supabase-js
- CLAUDE.md has a scaffold pattern for the MCP server setup with Hono — follow that pattern
- If @hono/mcp's createHonoMcpServer API doesn't work as shown, fall back to StreamableHTTPServerTransport from the MCP SDK with a raw Deno.serve handler
- Auth: check for access key via `?key=` query param OR `x-brain-key` header against MCP_ACCESS_KEY env var. Return 401 if missing/wrong.
- Import config from `../_shared/brain.ts` (the Supabase Edge Functions shared code pattern)
- All OpenRouter calls use the patterns shown in CLAUDE.md
- SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are auto-available in Edge Functions
- Parallel processing: embedding and metadata extraction MUST use Promise.all
- Error resilience: if extraction fails, still store the thought with defaults — never lose content
- Parse extraction response: strip markdown fences before JSON.parse, fall back to defaults
- Sensitivity enforcement: all read operations must exclude thoughts where sensitivity = 'private'
- Deploy command: `supabase functions deploy open-brain-mcp --no-verify-jwt`
````

### Steps After Implementation

1. **Generate access key**
   ```bash
   openssl rand -hex 32
   ```
   Save to credential tracker, then:
   ```bash
   supabase secrets set MCP_ACCESS_KEY=your-64-char-hex-key
   ```

2. **Deploy**
   ```bash
   supabase functions deploy open-brain-mcp --no-verify-jwt
   ```
   Your MCP server URL:
   ```
   https://YOUR_PROJECT_REF.supabase.co/functions/v1/open-brain-mcp
   ```
   Your MCP connection URL (with auth):
   ```
   https://YOUR_PROJECT_REF.supabase.co/functions/v1/open-brain-mcp?key=YOUR_ACCESS_KEY
   ```

3. **Connect Claude Desktop**
   - Settings → Connectors → Add custom connector
   - Name: `Open Brain`
   - URL: your MCP connection URL
   - Done. No JSON files, no Node.js.

4. **Connect Claude Code**
   ```bash
   claude mcp add --transport http open-brain \
     https://YOUR_PROJECT_REF.supabase.co/functions/v1/open-brain-mcp \
     --header "x-brain-key: YOUR_ACCESS_KEY"
   ```

5. **Test end-to-end**
   In Claude Desktop:
   - "Save this thought: Had a breakthrough on the bridge section — it works if I modulate to Eb major"
   - "Search my brain for music production notes"
   - "What are my recent thoughts?"
   - "Show me stats on what I've been capturing"

### ✅ Phase 1 complete when:
You can capture a thought from Claude Desktop and search for it by meaning. **Start using this daily — aim for 5+ thoughts/day.**

---

## Phase 2 — Slack Capture (~1 hour)

**Goal:** Parallel capture path via Slack with visual confirmation replies.

**Why bother:** Slack is always open, works on mobile, and the threaded replies give you instant feedback on how metadata extraction classified your thought.

### Claude Code Implementation Prompt

````
I need a Supabase Edge Function for Slack-based thought capture.

**Context files:**
- `CLAUDE.md` — project context, OpenRouter patterns
- `supabase/functions/_shared/brain.ts` — extraction prompt, models, Slack config
- `supabase/migrations/001_foundation.sql` — thoughts schema

**What to build:**
`supabase/functions/ingest-thought/index.ts` — a Slack webhook handler.

**Flow:**
1. Receive Slack Events API webhook POST
2. Handle URL verification challenge (return `challenge` field)
3. For message events in the capture channel:
   a. Ignore bot messages, message_changed, message_deleted
   b. Extract the message text
   c. Run embedding + metadata extraction IN PARALLEL via OpenRouter
      (same pipeline as the MCP capture tool)
   d. Insert into thoughts table with source='slack'
   e. Reply in thread with confirmation using SLACK_CONFIG.confirmationTemplate

**Environment variables:**
- OPENROUTER_API_KEY — for AI calls
- SLACK_BOT_TOKEN — for posting replies (xoxb-)
- SLACK_CAPTURE_CHANNEL — channel ID to listen on
- SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY — auto-available

**Gotchas from production use:**
- Slack retries webhooks after 3 seconds. If processing takes longer
  (it often does), you get duplicates. Accept this for V1 — the
  duplicates are identical and don't affect search.
- Return 200 immediately for any event type you don't handle, or Slack
  will retry and eventually disable your endpoint.
- Check `event.channel` matches SLACK_CAPTURE_CHANNEL to ignore messages
  from other channels.
- Bot messages have `event.bot_id` — skip these to avoid infinite loops.

**Deploy:** `supabase functions deploy ingest-thought --no-verify-jwt`
````

### Steps After Implementation

1. **Set Slack secrets**
   ```bash
   supabase secrets set SLACK_BOT_TOKEN=xoxb-your-token
   supabase secrets set SLACK_CAPTURE_CHANNEL=C0your-channel-id
   ```

2. **Deploy**
   ```bash
   supabase functions deploy ingest-thought --no-verify-jwt
   ```

3. **Connect Slack Events**
   - [api.slack.com/apps](https://api.slack.com/apps) → your app → Event Subscriptions → ON
   - Request URL: `https://YOUR_PROJECT_REF.supabase.co/functions/v1/ingest-thought`
   - Wait for ✅ Verified
   - Subscribe to: `message.channels` AND `message.groups` (need both!)
   - Save Changes

4. **Test**
   Type in your capture channel:
   ```
   Had coffee with Marcus — he's thinking about moving to the platform team. Seemed frustrated with the current roadmap.
   ```
   You should get a threaded reply like:
   ```
   Captured as person — people
   People: Marcus
   Topics: platform team, roadmap, career
   Action items: Follow up with Marcus about platform team move
   ```

### ✅ Phase 2 complete when:
Slack capture works end-to-end with confirmation replies. You now have three capture paths: Claude Desktop, Claude Code, and Slack.

---

## Phase 3 — Evernote Migration (Weeks 3-4)

**Goal:** Songwriting notes and valuable Evernote content searchable in Open Brain.

### Claude Code Implementation Prompt

````
I need to migrate my Evernote export into Open Brain.

**Context files:**
- `CLAUDE.md` — project context, OpenRouter patterns
- `supabase/functions/_shared/brain.ts` — categories and extraction config
- `supabase/migrations/001_foundation.sql` — thoughts schema

**What to build:**
`scripts/migrate-evernote.ts` — a Deno/Node script that:

1. Parses an Evernote .enex export file (XML format)
2. For each note:
   a. Extract title, content (strip HTML to plain text preserving structure),
      created date, updated date, tags
   b. If content > 2000 chars AND covers multiple topics, ask the LLM
      whether to split it (and how). Execute splits if suggested.
   c. Run embedding + metadata extraction via OpenRouter
   d. Insert into thoughts with:
      - source = 'evernote'
      - source_id = the Evernote note GUID
      - captured_at = original note created date
      - metadata.original_tags = Evernote tags array
      - metadata.migrated_at = now
      - metadata.migration_batch = batch identifier
      - metadata.original_html = raw HTML content (insurance copy)
   e. Flag music-related notes for manual review (don't auto-classify,
      just add metadata.needs_review = true)

3. Music detection heuristic: flag if tags or content contain any of:
   song, lyric, chord, melody, arrangement, recording, mix, master,
   studio, guitar, bass, drums, keys, synth, vocal, bridge, verse,
   chorus, hook, tempo, BPM, Logic, Ableton, DAW, Dismal Nitch

4. Output a summary: total notes, classified breakdown, flagged for
   review count, any errors.

5. Include --dry-run flag that processes everything but doesn't insert.

6. Include --batch-size flag (default 10) to control concurrent processing.

7. Rate limit OpenRouter calls (max 10 concurrent, 1 second between batches).

**Important:** Never auto-archive or auto-delete any note. Always preserve.
If extraction fails for a note, still insert it with default metadata and
metadata.extraction_failed = true.
````

### Steps

1. Export from Evernote: File → Export All Notes → `.enex` format
2. Run dry run: `deno run scripts/migrate-evernote.ts --dry-run --input export.enex`
3. Review the summary — check music note detection accuracy
4. Run for real: `deno run scripts/migrate-evernote.ts --input export.enex`
5. Review flagged notes in Supabase dashboard (filter `metadata->needs_review = true`)
6. Run dedup check: `scripts/dedupe.sql`

### ✅ Phase 3 complete when:
All Evernote content is in Open Brain, songwriting notes are reviewed, and dedup is clean.

---

## Phase 4 — Assets, Versions, Remaining Migrations (Month 2)

**Goal:** Non-text content is findable. Other note sources are migrated. Edit history is tracked.

### Steps

1. Run migrations 004 and 005 in SQL Editor
2. Add `search_assets` tool to MCP server (similar to search_thoughts but queries the assets table)
3. Catalog Logic Pro sessions — write a script that scans a directory, generates descriptions, embeds them
4. Migrate Apple Notes, Claude memory, ChatGPT memory (see `docs/MIGRATION.md`)
5. Triage Notion — be ruthless about what's still relevant

### Claude Code Prompt for Asset Cataloging

````
I need a script to catalog my Logic Pro sessions as assets in Open Brain.

**What to build:**
`scripts/catalog-logic-sessions.ts` — scans a directory of Logic Pro
project files (.logicx) and creates asset entries.

For each .logicx found:
1. Extract the project name from the folder name
2. Generate a description by asking the LLM:
   "Generate a brief searchable description for a Logic Pro recording
   session titled '[name]'. Include likely genre, instrumentation, and
   mood based on the title. Keep it to 2-3 sentences."
3. Embed the description
4. Insert into assets table with:
   - asset_type = 'logic_session'
   - location_type = 'local_path'
   - location_uri = full path
   - file_size_bytes from filesystem
5. If a thought exists that mentions this project name, link it via thought_id

Include --dry-run and --directory flags.
````

---

## Phase 5 — Backup + Review Ritual (Month 3)

**Goal:** Automated backups running. Weekly review habit established.

### Steps

1. Set up backup script: `scripts/backup.sh` (already in repo)
   ```bash
   # Make executable
   chmod +x scripts/backup.sh

   # Test it
   SUPABASE_DB_URL="your-connection-string" ./scripts/backup.sh

   # Add to cron (runs Sunday 3am)
   crontab -e
   # Add line: 0 3 * * 0 /path/to/open-brain/scripts/backup.sh
   ```

2. Verify backup quarterly: decrypt, restore to local Postgres, count rows

3. Weekly review habit: Every Friday, ask Claude:
   ```
   Search my Open Brain for everything captured this week. Cluster by
   topic, surface any unresolved action items, find connections I might
   have missed, and identify gaps in what I'm tracking.
   ```

---

## Phase 6+ — Future Extensions

Each of these is a standalone project that plugs into existing infrastructure. Build them when you need them, not before.

| Extension | Approach | Effort |
|-----------|----------|--------|
| **Voice capture** | Whisper API → text → capture_thought | Small Edge Function |
| **Browser extension** | Web clipper → MCP capture | Chrome extension + MCP call |
| **CLI tool** | `ob capture`, `ob search`, `ob recent` | Node.js, shares config with MCP |
| **Calendar integration** | Link thoughts to Google Calendar events | MCP tool + Calendar API |
| **Automated insights** | Weekly digest Edge Function + email/Slack delivery | Scheduled Edge Function |
| **Multi-user** | Shared categories visible to wife | New RLS policies + auth |
| **Email capture** | Forward-to-capture email address | Edge Function + email parsing |
| **ChatGPT connector** | Connect ChatGPT to the same MCP server | Settings → Apps & Connectors |
| **Dashboard** | Visual exploration of thought patterns over time | React app over Supabase API |
