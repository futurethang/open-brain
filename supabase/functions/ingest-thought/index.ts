/**
 * Open Brain — Slack Capture (Ingest Thought)
 *
 * Receives Slack Events API webhooks, processes messages from the
 * capture channel, embeds + classifies them, stores in the database,
 * and replies with a confirmation thread.
 *
 * See docs/IMPLEMENTATION.md Phase 2 for the full implementation prompt.
 *
 * Deploy: supabase functions deploy ingest-thought --no-verify-jwt
 */

// TODO: Implement in Phase 2
// See docs/IMPLEMENTATION.md for the Claude Code prompt that builds this.

export default {
  fetch: () =>
    new Response(
      "Open Brain Slack capture — not yet implemented. See docs/IMPLEMENTATION.md Phase 2.",
      { status: 501 }
    ),
};
