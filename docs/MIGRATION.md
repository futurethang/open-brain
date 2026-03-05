# Migration Guide

Platform-specific playbooks for importing existing notes into Open Brain.

## General Principles

1. **Don't let migration block daily use.** Start capturing new thoughts immediately. Migrate legacy content in parallel.
2. **Never auto-delete.** Migrated content gets `archived_at` set only if you explicitly mark it stale during review.
3. **Preserve provenance.** Every migrated thought tracks `source`, `source_id`, `captured_at` (original date), and `metadata.migrated_at`.
4. **Review music content manually.** Auto-classification is good enough for most notes. Songwriting/production notes deserve human review.
5. **Dedup after, not during.** Import everything first. Run `scripts/dedupe.sql` after all sources are migrated.

## Evernote

**Priority: HIGH** — likely contains irreplaceable songwriting notes.

### Export

File → Export All Notes → choose `.enex` format. This produces an XML file with all notes, metadata, and embedded resources.

### What the Migration Script Does

See `docs/IMPLEMENTATION.md` Phase 3 for the full Claude Code prompt. The script:

1. Parses `.enex` XML
2. Strips HTML to structured plain text
3. Asks the LLM whether long notes should be split
4. Runs embedding + metadata extraction
5. Flags music-related notes for manual review
6. Preserves original HTML in `metadata.original_html`

### Music Detection

Notes are flagged for review if content or tags contain: song, lyric, chord, melody, arrangement, recording, mix, master, studio, guitar, bass, drums, keys, synth, vocal, bridge, verse, chorus, hook, tempo, BPM, Logic, Ableton, DAW, Dismal Nitch.

Flagged notes get `metadata.needs_review = true`. Review them in the Supabase dashboard using the filter.

### Post-Migration

```sql
-- Count by source
SELECT source, COUNT(*) FROM thoughts GROUP BY source;

-- Find music notes pending review
SELECT id, title, LEFT(content, 200)
FROM thoughts
WHERE source = 'evernote'
  AND metadata->>'needs_review' = 'true';
```

## Apple Notes

**Priority: MEDIUM** — current capture tool, has recent context.

### Export Options

Apple Notes has no official export API. Options from most to least automated:

1. **apple-notes-export** (open-source tool): Exports to HTML/Markdown. Search GitHub for current versions.
2. **Shortcuts app**: Build a shortcut that reads each note and exports to a file. Works but manual.
3. **Copy-paste**: For a small number of recent important notes, just paste them into Open Brain via MCP capture.

### Migration Approach

For options 1-2, the pipeline is the same as Evernote: parse → classify → embed → store with `source = 'apple_notes'`.

For option 3 (manual), just capture each note naturally via Claude or Slack. This is fine if you have fewer than ~50 notes worth migrating.

## Claude Memory

**Priority: MEDIUM** — contains accumulated context about you.

### Extraction

In a Claude conversation, use this prompt:

```
I'm migrating to a personal knowledge system called Open Brain. Please
export everything you remember about me — every memory, preference,
project, person, and pattern you've stored.

Format each as a separate item with:
- The content/fact
- Suggested category (music, career, home, art, reading, travel, people,
  journal, finance, health, cooking, tech)
- Any people mentioned
- Approximate date you learned this (if you know)

Be comprehensive — I'd rather have too much than miss something.
```

### Import

If your MCP server is connected to Claude, you can ask Claude to capture each extracted memory directly:

```
Now capture each of these into Open Brain using the capture_thought tool.
Set source to "claude" for each one. Use sensitivity "sensitive" for
career and finance items.
```

## ChatGPT Memory

**Priority: MEDIUM** — similar to Claude Memory.

### Extraction

Same approach. In ChatGPT:

```
Export everything you have in your memory about me. Format each fact
as a separate item with the content, a category, any people mentioned,
and when you learned it.
```

### Import

If ChatGPT supports your MCP server, capture directly. Otherwise, paste the extracted items into Claude (which does have MCP access) and have it capture them with `source = "chatgpt"`.

## Notion

**Priority: LOW** — likely messy, much may be stale.

### Triage First

Before migrating, do a quick audit. Notion workspaces accumulate cruft. Ask yourself: "If this note disappeared, would I notice within a month?" If no, skip it.

### Export

Settings → Export all workspace content → Markdown & CSV format.

This produces:
- Regular pages as Markdown files
- Database pages as CSV files
- Nested pages as nested directories

### Migration Approach

1. Review the export directory structure
2. Identify folders/databases worth migrating
3. For each worth-migrating page/row:
   - Parse Markdown/CSV
   - Run through the standard pipeline (embed + classify)
   - Store with `source = 'notion'`
4. For database exports (CSV), each row becomes a separate thought

### Notion Gotchas

- Notion's Markdown export loses some formatting (toggles, callouts, databases render oddly)
- Linked databases export as separate files — you may get duplicates
- Page titles become filenames — use them as the thought title

## Deduplication

After all migrations complete, run `scripts/dedupe.sql` in the Supabase SQL Editor. This finds thoughts with > 95% embedding similarity across different sources.

**Review, don't auto-delete.** Options for each duplicate pair:
- **Keep both** — if they have meaningfully different metadata
- **Merge** — combine metadata from both into one, archive the other
- **Archive one** — set `archived_at = NOW()` on the less useful version

```sql
-- Archive a specific thought (soft delete)
UPDATE thoughts SET archived_at = NOW() WHERE id = 'uuid-here';
```
