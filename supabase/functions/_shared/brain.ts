/**
 * Open Brain — Configuration
 *
 * Location: supabase/functions/_shared/brain.ts
 *
 * This is the primary customization surface. Fork this file to make
 * Open Brain fit your life. Everything here flows into the MCP server
 * and Slack capture function.
 *
 * Both Edge Functions import from here:
 *   import { CATEGORIES, AI_CONFIG, ... } from "../_shared/brain.ts";
 *
 * After editing, redeploy your Edge Functions:
 *   supabase functions deploy open-brain-mcp --no-verify-jwt
 *   supabase functions deploy ingest-thought --no-verify-jwt
 */

// ============================================================
// CATEGORIES
// ============================================================
// These are the buckets your thoughts get sorted into.
// Add, remove, or rename freely — they're just strings in the DB.
// The extraction prompt (below) uses these as options for the LLM.

export const CATEGORIES = [
  "music",        // songwriting, production, arrangement, gear
  "career",       // professional growth, work ideas, industry trends
  "home",         // improvement projects, maintenance, contractor notes
  "art",          // generative art, visual projects, techniques
  "reading",      // book notes, article reactions, quotes
  "travel",       // trip planning, destination ideas, travel logs
  "people",       // relationship notes, context about others
  "journal",      // daily reflections, personal processing
  "finance",      // financial thinking, investments, budgeting
  "health",       // fitness, nutrition, medical, mental health
  "cooking",      // recipes, techniques, meal planning
  "tech",         // tools, frameworks, dev techniques (non-work)
] as const;

export type Category = (typeof CATEGORIES)[number];

// ============================================================
// THOUGHT TYPES
// ============================================================
// How the thought functions — what kind of mental artifact is it?

export const THOUGHT_TYPES = [
  "note",         // general observation or information
  "decision",     // a choice made, with reasoning
  "idea",         // something to explore later
  "reflection",   // processing an experience or feeling
  "meeting",      // notes from a conversation or meeting
  "person",       // context about a specific person
  "project",      // status update or planning for a project
  "reference",    // factual info to look up later
] as const;

export type ThoughtType = (typeof THOUGHT_TYPES)[number];

// ============================================================
// SENSITIVITY LEVELS
// ============================================================
// Controls MCP visibility. Enforced at the database level.
//
//   normal    → fully visible to all MCP queries
//   sensitive → excluded from broad searches, visible in targeted queries
//   private   → never returned via MCP (dashboard-only access)

export const SENSITIVITY_LEVELS = ["normal", "sensitive", "private"] as const;

export type Sensitivity = (typeof SENSITIVITY_LEVELS)[number];

// ============================================================
// CAPTURE SOURCES
// ============================================================
// Where thoughts come from. Used for filtering and migration tracking.

export const SOURCES = [
  "manual",       // typed directly into DB or CLI
  "slack",        // via Slack capture channel
  "claude",       // via Claude Desktop MCP
  "chatgpt",      // via ChatGPT MCP
  "claude_code",  // via Claude Code MCP
  "cursor",       // via Cursor MCP
  "voice",        // transcribed voice memo
  "email",        // captured from email
  "web",          // web clipper / browser extension
  "evernote",     // migrated from Evernote
  "notion",       // migrated from Notion
  "apple_notes",  // migrated from Apple Notes
] as const;

export type Source = (typeof SOURCES)[number];

// ============================================================
// AI MODEL CONFIGURATION
// ============================================================
// All models accessed via OpenRouter. Change the model ID to swap.
// Browse available models: https://openrouter.ai/models
//
// IMPORTANT: If you change EMBEDDING_MODEL to one with different
// dimensions, you must:
//   1. Update EMBEDDING_DIMENSIONS
//   2. Update the VECTOR column size in the DB schema
//   3. Re-embed all existing thoughts (run scripts/re-embed.ts)

export const AI_CONFIG = {
  // Embedding model — converts text to vector representation
  embedding: {
    model: Deno.env.get("EMBEDDING_MODEL") || "openai/text-embedding-3-small",
    dimensions: parseInt(Deno.env.get("EMBEDDING_DIMENSIONS") || "1536"),
  },

  // Extraction model — classifies thoughts and extracts metadata
  extraction: {
    model: Deno.env.get("EXTRACTION_MODEL") || "openai/gpt-4o-mini",
    maxTokens: 500,
  },

  // OpenRouter base URL
  baseUrl: "https://openrouter.ai/api/v1",
} as const;

// ============================================================
// METADATA EXTRACTION PROMPT
// ============================================================
// This prompt runs at ingest time on every captured thought.
// It's the most impactful thing to customize — tune it to match
// the kinds of thoughts you actually capture.
//
// The categories and types arrays are interpolated automatically
// so they stay in sync with the config above.

export function getExtractionPrompt(): string {
  return `You are a metadata extraction engine for a personal knowledge base.
Given a thought/note, extract the following as JSON:

{
  "title": "Brief title (5-8 words max)",
  "summary": "One-sentence summary",
  "thought_type": one of: ${THOUGHT_TYPES.map((t) => `"${t}"`).join(", ")},
  "category": one of: ${CATEGORIES.map((c) => `"${c}"`).join(", ")}, or null if unclear,
  "people": ["array", "of", "names", "mentioned"],
  "topics": ["array", "of", "key", "topics"],
  "action_items": [{"text": "action item description", "done": false}]
}

Rules:
- Extract ONLY what is explicitly present. Do not infer or fabricate.
- people: First names only unless last name is mentioned.
- topics: 2-5 key themes. Be specific, not generic.
- action_items: Only if the thought contains clear next steps or to-dos.
- If nothing fits a field, use null or empty array.
- Respond with ONLY the JSON object. No markdown fences, no explanation.`;
}

// ============================================================
// SEARCH DEFAULTS
// ============================================================

export const SEARCH_DEFAULTS = {
  /** Default number of results for search queries */
  limit: 10,
  /** Maximum results allowed per query */
  maxLimit: 50,
  /** Minimum similarity score (0-1) for semantic search */
  threshold: 0.5,
  /** Weight for semantic similarity in hybrid search (0-1) */
  semanticWeight: 0.7,
  /** Weight for keyword match in hybrid search (0-1, must sum to 1 with above) */
  keywordWeight: 0.3,
} as const;

// ============================================================
// SLACK CONFIGURATION
// ============================================================

export const SLACK_CONFIG = {
  /** How to format the confirmation reply in Slack */
  confirmationTemplate: (metadata: {
    thought_type: string;
    category: string | null;
    people: string[];
    topics: string[];
    action_items: Array<{ text: string }>;
  }) => {
    const parts = [
      `Captured as *${metadata.thought_type}*${metadata.category ? ` — ${metadata.category}` : ""}`,
    ];
    if (metadata.people.length > 0) {
      parts.push(`People: ${metadata.people.join(", ")}`);
    }
    if (metadata.topics.length > 0) {
      parts.push(`Topics: ${metadata.topics.join(", ")}`);
    }
    if (metadata.action_items.length > 0) {
      parts.push(
        `Action items: ${metadata.action_items.map((a) => a.text).join("; ")}`
      );
    }
    return parts.join("\n");
  },
} as const;
