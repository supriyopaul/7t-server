#!/usr/bin/env bash
# =============================================================================
# Google Drive Sync — Cron Job
# =============================================================================
# Moves completed downloads to Google Drive and cleans up local storage.
# Runs every 15 minutes via cron (set up by setup.sh).
#
# Crontab entry:
#   */15 * * * * /srv/media-server/scripts/gdrive-sync.sh >> /var/log/gdrive-sync-cron.log 2>&1
# =============================================================================

set -euo pipefail

# Ensure correct HOME directory inside chroot
export HOME="/root"
CONFIG_DIR="/srv/media-server"
ENV_FILE="${CONFIG_DIR}/.env"
LOG_FILE="/var/log/gdrive-sync.log"

# Load .env
if [ -f "$ENV_FILE" ]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
fi

GDRIVE_REMOTE="${GDRIVE_REMOTE:-gdrive}"
GDRIVE_MEDIA_PATH="${GDRIVE_MEDIA_PATH:-Media}"
DOWNLOADS_DIR="${DOWNLOADS_DIR:-/downloads}"
COMPLETE_DIR="${DOWNLOADS_DIR}/complete"

TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')

# Check if rclone is available
if ! command -v rclone &>/dev/null; then
    echo "[${TIMESTAMP}] rclone not found. Skipping sync." >> "$LOG_FILE"
    exit 0
fi

# Check if rclone config exists
if ! rclone listremotes 2>/dev/null | grep -q "^${GDRIVE_REMOTE}:"; then
    echo "[${TIMESTAMP}] rclone remote '${GDRIVE_REMOTE}' not configured. Skipping." >> "$LOG_FILE"
    exit 0
fi

# --- Sync completed movies ---
MOVIES_DIR="${COMPLETE_DIR}/movies"
if [ -d "$MOVIES_DIR" ] && [ "$(ls -A "$MOVIES_DIR" 2>/dev/null)" ]; then
    echo "[${TIMESTAMP}] Syncing movies to Google Drive..." >> "$LOG_FILE"
    rclone move "$MOVIES_DIR" "${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}/Movies" \
        --min-age 10m \
        --transfers 2 \
        --checkers 4 \
        --log-file "$LOG_FILE" \
        --log-level INFO \
        --stats 0 \
        2>&1 || true
fi

# --- Sync completed TV shows ---
TV_DIR="${COMPLETE_DIR}/tv"
if [ -d "$TV_DIR" ] && [ "$(ls -A "$TV_DIR" 2>/dev/null)" ]; then
    echo "[${TIMESTAMP}] Syncing TV shows to Google Drive..." >> "$LOG_FILE"
    rclone move "$TV_DIR" "${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}/TV" \
        --min-age 10m \
        --transfers 2 \
        --checkers 4 \
        --log-file "$LOG_FILE" \
        --log-level INFO \
        --stats 0 \
        2>&1 || true
fi

# --- Sync any uncategorized completed downloads ---
if [ -d "$COMPLETE_DIR" ] && [ "$(find "$COMPLETE_DIR" -maxdepth 1 -type f 2>/dev/null)" ]; then
    echo "[${TIMESTAMP}] Syncing uncategorized files to Google Drive..." >> "$LOG_FILE"
    rclone move "$COMPLETE_DIR" "${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}" \
        --min-age 10m \
        --transfers 2 \
        --max-depth 1 \
        --log-file "$LOG_FILE" \
        --log-level INFO \
        --stats 0 \
        2>&1 || true
fi

# --- Clean up empty directories ---
find "$COMPLETE_DIR" -mindepth 1 -type d -empty -delete 2>/dev/null || true

# --- Sync local media index from Google Drive is no longer needed ---
# Since we are using a direct 'rclone mount' on /srv/media,
# all Google Drive content is mounted on-demand directly.
echo "[${TIMESTAMP}] Sync cycle complete. Direct mount is active." >> "$LOG_FILE"
