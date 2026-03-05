/**
 * Open Brain — MCP Server
 *
 * This is the main interface between your AI tools and your brain.
 * Implements 6 MCP tools: capture_thought, search_thoughts, list_recent,
 * get_thought, get_related, get_stats.
 *
 * See docs/IMPLEMENTATION.md Phase 1 for the full implementation prompt.
 *
 * Deploy: supabase functions deploy open-brain-mcp --no-verify-jwt
 */

// TODO: Implement in Phase 1
// See CLAUDE.md for project context, code patterns, and MCP server scaffold.
// See docs/IMPLEMENTATION.md Phase 1 for the full implementation prompt.
//
// Architecture:
// - Hono HTTP server with MCP protocol via @hono/mcp
// - Auth: x-brain-key header or ?key= query param
// - All AI calls via OpenRouter (OPENROUTER_API_KEY env var)
// - All DB access via Supabase client (auto-available env vars)
// - Config imported from ../_shared/brain.ts

export default {
  fetch: () =>
    new Response(
      "Open Brain MCP server — not yet implemented. See docs/IMPLEMENTATION.md Phase 1.",
      { status: 501 }
    ),
};
