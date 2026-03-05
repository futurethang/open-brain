# Customization Guide

Open Brain is designed to be forked and personalized. This guide covers what to customize, where to find it, and what to watch out for.

## The Configuration Surface

Almost everything you'd want to change lives in one file: **`supabase/functions/_shared/brain.ts`**. It exports:

| Export | What it controls | Safe to change anytime? |
|--------|-----------------|------------------------|
| `CATEGORIES` | The buckets thoughts sort into | ✅ Yes — add/remove freely |
| `THOUGHT_TYPES` | What kind of mental artifact | ✅ Yes — add/remove freely |
| `SENSITIVITY_LEVELS` | Access tiers | ⚠️ Don't remove existing levels |
| `SOURCES` | Where thoughts come from | ✅ Yes — add new sources freely |
| `AI_CONFIG` | Embedding + extraction models | ⚠️ See model swapping below |
| `getExtractionPrompt()` | How the LLM classifies thoughts | ✅ Yes — tune aggressively |
| `SEARCH_DEFAULTS` | Thresholds, weights, limits | ✅ Yes |
| `SLACK_CONFIG` | Confirmation message format | ✅ Yes |

After editing `supabase/functions/_shared/brain.ts`, redeploy:
```bash
supabase functions deploy open-brain-mcp --no-verify-jwt
supabase functions deploy ingest-thought --no-verify-jwt  # if using Slack
```

## Categories

Add categories that match your life. Some examples for different people:

**Software engineer:**
```typescript
export const CATEGORIES = [
  "architecture",  "debugging",  "code_review",
  "team",  "career",  "learning",  "side_project",
] as const;
```

**Musician/Producer:**
```typescript
export const CATEGORIES = [
  "songwriting",  "production",  "arrangement",  "mixing",
  "gear",  "collaboration",  "music_business",  "inspiration",
] as const;
```

**Founder:**
```typescript
export const CATEGORIES = [
  "product",  "fundraising",  "hiring",  "culture",
  "customers",  "metrics",  "strategy",  "legal",
] as const;
```

Categories are just strings stored in a TEXT column. There's no enum constraint in the database — if the LLM produces a category not in your list, it still stores fine. The list is guidance for the extraction prompt, not a hard limit.

## Extraction Prompt Tuning

The extraction prompt in `getExtractionPrompt()` is the highest-impact thing to customize. It runs on every single thought you capture. A few patterns that improve quality:

**Add examples for your domain:**
```
For music-related thoughts, use category "music" and be specific with topics.
Example: "Tried doubling the guitar in the chorus of Floating Apart — sounds
too thick, might work if I roll off below 200Hz"
→ category: "music", topics: ["arrangement", "EQ", "Floating Apart"],
  thought_type: "note"
```

**Clarify ambiguous cases:**
```
If a thought mentions both a person AND a decision, prefer thought_type "decision"
over "person". Use "person" only when the primary purpose is recording context
about someone.
```

**Add people you mention often:**
```
Common people: Sarah (wife), Marcus (colleague), Jamie (manager).
Always extract these names when mentioned, even casually.
```

## Swapping AI Models

All models are accessed via OpenRouter. To swap:

1. Browse [openrouter.ai/models](https://openrouter.ai/models)
2. Update the model string in `.env` or `supabase/functions/_shared/brain.ts`
3. Redeploy Edge Functions

**Swapping extraction model** (e.g., to Claude Haiku):
```bash
supabase secrets set EXTRACTION_MODEL=anthropic/claude-3.5-haiku
```
No other changes needed. The extraction prompt is model-agnostic.

**Swapping embedding model** — this is the one that requires care:

If the new model has the **same dimensions** (1536), just change the model string. Done.

If the new model has **different dimensions** (e.g., 3072 for text-embedding-3-large):
1. Update `EMBEDDING_DIMENSIONS` in config
2. Alter the database column: `ALTER TABLE thoughts ALTER COLUMN embedding TYPE VECTOR(3072);`
3. Drop and recreate the vector index with new dimensions
4. **Re-embed every existing thought** (run `scripts/re-embed.ts`)
5. If using assets, do the same for `assets.description_embedding`

This is why we default to 1536 — it's the most common dimension and avoids this migration for the most likely model swaps.

## Schema Extensions

The `metadata JSONB` column is your escape hatch. Use it for any per-thought data that doesn't deserve its own column yet.

**Pattern:** Start in metadata. If you find yourself filtering on it frequently, promote to a real column.

```sql
-- Example: you've been tracking "project_name" in metadata for a month
-- and want proper indexing. Promote it:
ALTER TABLE thoughts ADD COLUMN project_name TEXT;
UPDATE thoughts SET project_name = metadata->>'project_name'
  WHERE metadata->>'project_name' IS NOT NULL;
CREATE INDEX thoughts_project_idx ON thoughts (project_name);
```

## Adding MCP Tools

To add a new tool to the MCP server:

1. Define the tool spec (name, description, input schema) following the pattern of existing tools
2. Implement the handler
3. Register it in the MCP server setup
4. Redeploy

Example additions people have found useful:
- `update_thought` — edit content or metadata of an existing thought
- `archive_thought` — soft-delete a thought
- `search_assets` — find non-text content by description
- `bulk_capture` — capture multiple thoughts in one call (useful for migration)
- `get_action_items` — retrieve all undone action items across thoughts

## Adding Capture Sources

Every capture source follows the same pattern:

1. Receive content from somewhere (webhook, API call, CLI input, etc.)
2. Run the shared processing pipeline (embed + extract metadata in parallel)
3. Insert into thoughts with the appropriate `source` value
4. Return confirmation

The processing pipeline should be extracted into a shared module that both the MCP server and Slack handler import. This way, adding a new capture source is just writing the input adapter — the processing is already done.

## Open-Source Considerations

If you're sharing this with others:

- **Don't commit `.env`** — it's in `.gitignore` for a reason
- **Keep `supabase/functions/_shared/brain.ts` as a template** — document which parts to personalize
- **Use environment variables for secrets** — never hardcode keys
- **Document your schema changes** — if you add columns, add a migration file
- **Prefix custom migrations** with numbers higher than the base set (e.g., `100_my_custom.sql`)
