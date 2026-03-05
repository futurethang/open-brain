# Security Guide

Open Brain stores sensitive personal information: career considerations, financial thinking, relationship notes, unpublished creative work. Treat security seriously even though it's a personal project.

## Threat Model

| Threat | Likelihood | Impact | Mitigation |
|--------|-----------|--------|------------|
| Supabase infrastructure breach | Low | High | RLS, encryption at rest (Supabase default) |
| MCP access key leaked | Medium | High | 64-char random hex, rotatable, key-per-client possible |
| AI tool retains your thoughts | Medium | Medium | Sensitivity tiers exclude private content |
| Accidental oversharing via AI | Medium | Low-Med | Sensitivity filtering on every query |
| Your device compromised | Low | High | No DB credentials on client machines (hosted MCP) |
| Slack workspace compromised | Low | Medium | Private channel, workspace-level access |
| Backup file accessed | Low | High | GPG encryption on all backups |

## Security Layers

### 1. Supabase Row-Level Security

RLS is enabled on all tables. The default policy restricts access to the `service_role` — only your Edge Functions can read/write.

Even if someone obtains your Supabase `anon` key (which is public by design), they cannot access thoughts.

### 2. MCP Access Key

The MCP server checks for a 64-character hex access key on every request. Two delivery methods:

- **Query parameter:** `?key=your-key` (easiest for most clients)
- **Header:** `x-brain-key: your-key` (more secure, used by Claude Code)

Generate with: `openssl rand -hex 32`

**Rotation:** Generate a new key, update the Supabase secret and all client configs. Old key is immediately invalid.

### 3. Sensitivity Tiers

Every thought has a `sensitivity` level. This is the most practical security control — it determines what your AI tools can see.

| Level | MCP Visibility | Use For |
|-------|---------------|---------|
| `normal` | All queries | General notes, ideas, music, art, reading |
| `sensitive` | Targeted queries only | Career frustrations, financial details, relationship dynamics |
| `private` | Never returned | Deeply personal journal entries, health specifics, anything you don't want any AI processing |

**Enforcement:** The `match_thoughts()` database function excludes `private` automatically. `sensitive` thoughts are included when filters target their category but excluded from broad "what have I been thinking about?" queries.

**Setting sensitivity:** Include `sensitivity: "sensitive"` or `sensitivity: "private"` when capturing. You can also update existing thoughts in the Supabase dashboard.

### 4. Hosted MCP = No Local Credentials

Because the MCP server runs on Supabase, your database credentials (service role key) never leave Supabase's infrastructure. Client machines only have the MCP access key, which has no direct database access.

## What NOT to Store

Even with these protections, avoid storing:
- Passwords, API keys, or authentication tokens
- Social Security numbers, bank account numbers
- Information that would cause serious harm if leaked

These should never be in a knowledge system — they're operational secrets, not thoughts.

## Hardening Checklist

- [ ] RLS enabled on all tables (migrations 003 handles this)
- [ ] MCP access key is 64+ characters of random hex
- [ ] Service role key is not committed to any repo
- [ ] `.env` is in `.gitignore`
- [ ] Slack capture channel is private
- [ ] Backups are GPG-encrypted
- [ ] Supabase dashboard uses strong password + 2FA
- [ ] OpenRouter account has spending limits set

## If Something Goes Wrong

**MCP key leaked:**
1. Generate new key: `openssl rand -hex 32`
2. Update secret: `supabase secrets set MCP_ACCESS_KEY=new-key`
3. Update all client configs
4. Old key is immediately invalid

**Supabase credentials leaked:**
1. Rotate service role key in Supabase dashboard (Settings → API)
2. Edge Functions automatically use the new key
3. Audit the `thoughts` table for any unexpected entries

**Suspicious entries in the database:**
1. Check `created_at` timestamps and `source` fields
2. Delete suspicious entries
3. Rotate all keys as a precaution
