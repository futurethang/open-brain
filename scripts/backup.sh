#!/bin/bash
# ============================================================
# Open Brain — Weekly Backup Script
# ============================================================
# Dumps the database, compresses, encrypts with GPG.
# Set up as a cron job: 0 3 * * 0 /path/to/backup.sh
#
# Prerequisites:
#   - SUPABASE_DB_URL environment variable set
#     (find in Supabase dashboard → Settings → Database → Connection string)
#   - GPG installed
#   - Passphrase file at ~/.open-brain-backup-passphrase
#     (or change PASSPHRASE_FILE below)
#
# First-time setup:
#   echo "your-strong-passphrase" > ~/.open-brain-backup-passphrase
#   chmod 600 ~/.open-brain-backup-passphrase
# ============================================================

set -euo pipefail

# Configuration
BACKUP_DIR="${OPEN_BRAIN_BACKUP_DIR:-$HOME/backups/open-brain}"
PASSPHRASE_FILE="${OPEN_BRAIN_PASSPHRASE_FILE:-$HOME/.open-brain-backup-passphrase}"
KEEP_COUNT=8  # Number of weekly backups to retain

# Validate
if [ -z "${SUPABASE_DB_URL:-}" ]; then
  echo "ERROR: SUPABASE_DB_URL environment variable not set"
  echo "Find it in Supabase dashboard → Settings → Database → Connection string"
  exit 1
fi

if [ ! -f "$PASSPHRASE_FILE" ]; then
  echo "ERROR: Passphrase file not found at $PASSPHRASE_FILE"
  echo "Create it with: echo 'your-passphrase' > $PASSPHRASE_FILE && chmod 600 $PASSPHRASE_FILE"
  exit 1
fi

DATE=$(date +%Y%m%d_%H%M%S)
mkdir -p "$BACKUP_DIR"

echo "Starting Open Brain backup — $DATE"

# Dump (skip vector data columns to save space — they're regeneratable)
echo "  Dumping database..."
pg_dump "$SUPABASE_DB_URL" \
  --no-owner \
  --no-privileges \
  -f "$BACKUP_DIR/open-brain-$DATE.sql"

# Compress
echo "  Compressing..."
gzip "$BACKUP_DIR/open-brain-$DATE.sql"

# Encrypt
echo "  Encrypting..."
gpg --batch --yes --symmetric --cipher-algo AES256 \
  --passphrase-file "$PASSPHRASE_FILE" \
  "$BACKUP_DIR/open-brain-$DATE.sql.gz"

# Clean up unencrypted
rm -f "$BACKUP_DIR/open-brain-$DATE.sql.gz"

# Rotate old backups
BACKUP_COUNT=$(ls -1 "$BACKUP_DIR"/*.gpg 2>/dev/null | wc -l)
if [ "$BACKUP_COUNT" -gt "$KEEP_COUNT" ]; then
  echo "  Rotating old backups (keeping $KEEP_COUNT)..."
  ls -t "$BACKUP_DIR"/*.gpg | tail -n +"$((KEEP_COUNT + 1))" | xargs rm -f
fi

FILESIZE=$(du -h "$BACKUP_DIR/open-brain-$DATE.sql.gz.gpg" | cut -f1)
echo "  Complete: open-brain-$DATE.sql.gz.gpg ($FILESIZE)"
echo "  Location: $BACKUP_DIR"
