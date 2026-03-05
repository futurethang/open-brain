# Troubleshooting

Common issues and fixes, organized by phase. If nothing here helps, Supabase has a built-in AI assistant (chat icon, bottom-right of dashboard) that can diagnose Supabase-specific issues.

## Phase 0 — Database

**pgvector extension won't enable:**
Check that your Supabase project has finished provisioning (1-2 min after creation). Try refreshing the Extensions page.

**Migration SQL errors:**
Run each migration file separately in SQL Editor (not all at once). If a specific statement fails, paste the error into the Supabase AI assistant.

**IVFFlat index creation fails:**
The IVFFlat index requires at least some data to build properly. If you're running on an empty table, this is fine — the index will work once data exists. Alternatively, use HNSW: `USING hnsw (embedding vector_cosine_ops)` which doesn't require data at creation time.

## Phase 1 — MCP Server

**Claude Desktop tools don't appear:**
- Verify you added the connector in Settings → Connectors (not via JSON config file)
- Check the connector is enabled for the current conversation (click "+" → Connectors → toggle ON)
- Try removing and re-adding the connector
- Make sure the URL includes `?key=` with your actual access key

**401 errors from MCP server:**
- The access key doesn't match. Compare the `?key=` value in your URL with the secret:
  ```bash
  supabase secrets list
  ```
- If using header auth (Claude Code), verify: `x-brain-key` (lowercase, with dash)

**Search returns no results:**
- Did you capture any thoughts first? Check the thoughts table in Supabase dashboard
- Try lowering the threshold: ask the AI to "search with threshold 0.3"
- Check Edge Function logs: Dashboard → Edge Functions → open-brain-mcp → Logs

**First request is slow (3-5 seconds):**
Normal — Edge Functions cold start. Subsequent requests are faster. If consistently slow, check your Supabase project region.

**Capture succeeds but metadata is wrong:**
Expected — the LLM is making its best guess. The embedding handles retrieval regardless. Tune the extraction prompt in `supabase/functions/_shared/brain.ts` if a pattern of misclassification emerges.

**OpenRouter errors:**
- Check your API key: `supabase secrets list` should show `OPENROUTER_API_KEY`
- Check credits: [openrouter.ai/account](https://openrouter.ai/account)
- Check model availability: [openrouter.ai/models](https://openrouter.ai/models)

## Phase 2 — Slack

**"Request URL not verified" when setting up Event Subscriptions:**
Your Edge Function isn't deployed or isn't returning the URL verification challenge correctly. Check:
```bash
supabase functions deploy ingest-thought --no-verify-jwt
```
Then verify in logs that the function is receiving requests.

**Messages aren't triggering the function:**
- Event Subscriptions must have BOTH `message.channels` AND `message.groups` (public vs. private channels use different event types)
- The app must be invited to the channel: `/invite @Open Brain`
- Channel ID in secrets must match the actual channel

**Duplicate entries:**
Slack retries webhooks after 3 seconds. If processing exceeds this (common on first call due to cold start), you get duplicates. These are harmless for search. Clean up manually in Table Editor if they bother you.

**No confirmation reply:**
- Check SLACK_BOT_TOKEN is correct and starts with `xoxb-`
- Verify `chat:write` scope was added to the app
- If you added scopes after installing, reinstall the app

**Function runs but nothing in database:**
Check Edge Function logs for errors. Most likely: OpenRouter key wrong/no credits, or the function is processing a different event type than expected.

## General

**How do I see Edge Function logs?**
Dashboard → Edge Functions → select function → Logs tab. Logs show the last few hours of invocations, including errors and console output.

**How do I update a deployed function?**
Edit the code locally, then:
```bash
supabase functions deploy function-name --no-verify-jwt
```

**How do I check what secrets are set?**
```bash
supabase secrets list
```
(This shows names only, not values — you can't retrieve secret values after setting them.)

**How do I rotate the MCP access key?**
```bash
openssl rand -hex 32  # generate new key
supabase secrets set MCP_ACCESS_KEY=new-key
# Update all client configs with the new key
```

**Database is paused (free tier):**
Supabase free tier pauses projects after 1 week of inactivity. Visit the dashboard to unpause. If this keeps happening, upgrade to Pro ($25/mo) — it's worth it for brain infrastructure.
