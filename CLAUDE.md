# CLAUDE.md — Project Context for AI Coding Agents

## What This Project Is

Open Brain is a personal knowledge system backed by Supabase Postgres + pgvector, accessible to any AI tool via MCP (Model Context Protocol). It consists of:

1. **A Postgres database** on Supabase with vector embeddings for semantic search
2. **An MCP server** (Supabase Edge Function) that AI tools connect to for read/write access
3. **A Slack capture function** (Supabase Edge Function) for typing thoughts into a Slack channel
4. **Migration scripts** for importing notes from Evernote, Apple Notes, etc.

## Project Structure

```
open-brain/
├── CLAUDE.md                              ← you are here
├── README.md
├── .env.example                           ← all environment variables documented
├── supabase/
│   ├── config.toml                        ← Supabase project config
│   ├── functions/
│   │   ├── _shared/
│   │   │   └── brain.ts                   ← ALL config lives here (categories, models, prompts)
│   │   ├── open-brain-mcp/
│   │   │   ├── index.ts                   ← MCP server (Phase 1 implementation)
│   │   │   └── deno.json                  ← dependencies for this function
│   │   └── ingest-thought/
│   │       ├── index.ts                   ← Slack webhook handler (Phase 2)
│   │       └── deno.json
│   └── migrations/
│       ├── 001_foundation.sql             ← thoughts table + indexes
│       ├── 002_search.sql                 ← match_thoughts + hybrid_search functions
│       ├── 003_security.sql               ← RLS policies
│       ├── 004_versions.sql               ← edit history (Phase 4)
│       └── 005_assets.sql                 ← non-text content refs (Phase 4)
├── scripts/
│   ├── backup.sh
│   └── dedupe.sql
└── docs/
    ├── IMPLEMENTATION.md                  ← progressive build guide with prompts
    ├── ARCHITECTURE.md
    ├── CUSTOMIZATION.md
    ├── SECURITY.md
    ├── MIGRATION.md
    └── TROUBLESHOOTING.md
```

## Technical Constraints

### Supabase Edge Functions run on Deno
- TypeScript with Deno runtime, NOT Node.js
- Imports use URL specifiers or npm: prefixes (defined in each function's deno.json)
- `Deno.env.get("VAR_NAME")` for environment variables
- `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are auto-available (don't set them as secrets)
- Other secrets set via: `supabase secrets set KEY=value`

### Shared code pattern
- Cross-function shared code lives in `supabase/functions/_shared/`
- Import pattern: `import { thing } from "../_shared/brain.ts";`
- The `_shared` directory is NOT deployed as its own function

### Edge Function entry point
Each function exports a default Deno.serve-compatible handler:
```typescript
Deno.serve(async (req: Request) => {
  // handle request
  return new Response(JSON.stringify(result), {
    headers: { "Content-Type": "application/json" },
  });
});
```

### Deploy commands
```bash
supabase functions deploy open-brain-mcp --no-verify-jwt
supabase functions deploy ingest-thought --no-verify-jwt
```
The `--no-verify-jwt` flag is required because these functions handle their own auth (MCP access key / Slack verification).

## Database Schema

The `thoughts` table (see `supabase/migrations/001_foundation.sql`) has these key columns:
- `id` UUID (primary key)
- `content` TEXT (the thought)
- `embedding` VECTOR(1536) (for semantic search)
- `title`, `summary` TEXT (AI-generated)
- `thought_type` TEXT (note, decision, idea, reflection, meeting, person, project, reference)
- `category` TEXT (configurable in _shared/brain.ts)
- `people` TEXT[] (GIN-indexed array)
- `topics` TEXT[] (GIN-indexed array)
- `action_items` JSONB
- `source` TEXT (claude, slack, chatgpt, evernote, etc.)
- `sensitivity` TEXT (normal, sensitive, private)
- `metadata` JSONB (flexible catch-all)
- `captured_at`, `created_at`, `updated_at` TIMESTAMPTZ
- `archived_at` TIMESTAMPTZ (soft delete, NULL = active)

Two database functions exist for search:
- `match_thoughts(query_embedding, match_count, match_threshold)` — simple semantic search
- `hybrid_search(query_embedding, query_text, ...)` — semantic + keyword blend with filters

## AI Calls via OpenRouter

All LLM and embedding calls go through OpenRouter (one API key, any model):

```typescript
// Embedding
const embeddingResponse = await fetch("https://openrouter.ai/api/v1/embeddings", {
  method: "POST",
  headers: {
    "Authorization": `Bearer ${Deno.env.get("OPENROUTER_API_KEY")}`,
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    model: "openai/text-embedding-3-small",
    input: textToEmbed,
  }),
});
const { data } = await embeddingResponse.json();
const embedding = data[0].embedding; // number[1536]

// Chat completion (for metadata extraction)
const extractionResponse = await fetch("https://openrouter.ai/api/v1/chat/completions", {
  method: "POST",
  headers: {
    "Authorization": `Bearer ${Deno.env.get("OPENROUTER_API_KEY")}`,
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    model: "openai/gpt-4o-mini",
    messages: [
      { role: "system", content: extractionSystemPrompt },
      { role: "user", content: thoughtContent },
    ],
    max_tokens: 500,
  }),
});
const completion = await extractionResponse.json();
const metadataJson = completion.choices[0].message.content;
// IMPORTANT: Strip markdown fences before parsing — LLM may wrap in ```json
const cleaned = metadataJson.replace(/```json\n?|```\n?/g, "").trim();
const metadata = JSON.parse(cleaned);
```

## MCP Server Pattern

The MCP server uses Hono for HTTP routing and @hono/mcp for MCP protocol handling. Here is the scaffold pattern:

```typescript
import { Hono } from "hono";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { createHonoMcpServer } from "@hono/mcp";
import { z } from "zod";
import { createClient } from "@supabase/supabase-js";

// Auth middleware
function validateKey(req: Request): boolean {
  const url = new URL(req.url);
  const keyFromParam = url.searchParams.get("key");
  const keyFromHeader = req.headers.get("x-brain-key");
  const expected = Deno.env.get("MCP_ACCESS_KEY");
  return (keyFromParam === expected) || (keyFromHeader === expected);
}

// Create MCP server with tool definitions
function createBrainMcpServer() {
  const server = new McpServer({ name: "open-brain", version: "1.0.0" });

  server.tool("search_thoughts", "Search by meaning", {
    query: z.string().describe("What to search for"),
    limit: z.number().optional().describe("Max results"),
    // ... more params
  }, async (params) => {
    // 1. Embed the query
    // 2. Call match_thoughts() via Supabase RPC
    // 3. Return formatted results
    return { content: [{ type: "text", text: JSON.stringify(results) }] };
  });

  // ... more tools

  return server;
}

// Wire up with Hono
const app = new Hono();
const { handler } = createHonoMcpServer(createBrainMcpServer);

app.all("/", async (c) => {
  if (!validateKey(c.req.raw)) {
    return c.json({ error: "Unauthorized" }, 401);
  }
  return handler(c);
});

Deno.serve(app.fetch);
```

**IMPORTANT:** The exact `createHonoMcpServer` API may differ from above — consult the @hono/mcp package source if the pattern doesn't compile. The key concepts are:
1. Create an McpServer instance from the SDK
2. Register tools with `.tool(name, description, schema, handler)`
3. Bridge to Hono's HTTP handling
4. Auth check happens before MCP handler runs

If @hono/mcp proves difficult, a fallback approach is to use `StreamableHTTPServerTransport` from the MCP SDK directly with a standard Deno HTTP handler (no Hono needed).

## Key Design Principles

1. **Never lose content.** If metadata extraction fails, store the thought with defaults.
2. **Parallel processing.** Embedding and metadata extraction run via `Promise.all`, not sequentially.
3. **Sensitivity enforcement.** All read operations exclude `private` thoughts. The `match_thoughts` DB function does this, but `list_recent` and `get_thought` need explicit WHERE clauses too.
4. **Config-driven.** Categories, types, models, and the extraction prompt all come from `_shared/brain.ts`. Don't hardcode these values in the Edge Functions.

## Common Gotchas

- Supabase RPC calls return `{ data, error }` — always check error
- OpenRouter embedding response shape: `{ data: [{ embedding: number[] }] }`
- OpenRouter chat response shape: `{ choices: [{ message: { content: string } }] }`
- The LLM extraction response may be wrapped in markdown fences — always strip before JSON.parse
- `VECTOR(1536)` in Postgres accepts a JSON array of numbers — pass the embedding array directly
- Supabase `insert()` returns the inserted row if you chain `.select().single()`
