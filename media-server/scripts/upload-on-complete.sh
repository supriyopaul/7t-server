#!/usr/bin/env bash
# =============================================================================
# qBittorrent — Torrent Completion Hook
# =============================================================================
# Triggered by qBittorrent when a torrent finishes downloading.
# Moves the completed file/folder to Google Drive based on its category.
#
# Configure in qBittorrent Web UI:
#   Tools → Options → Downloads → "Run external program on torrent finished"
#   Command: /scripts/upload-on-complete.sh "%N" "%F" "%C"
#
# Parameters:
#   %N = Torrent name
#   %F = Content path (root path of torrent content)
#   %C = Category (e.g., "movies", "tv", "radarr", "sonarr")
# =============================================================================

set -euo pipefail

# Ensure correct HOME directory inside chroot
export HOME="/root"
TORRENT_NAME="${1:-unknown}"
CONTENT_PATH="${2:-}"
CATEGORY="${3:-uncategorized}"

CONFIG_DIR="/srv/media-server"
ENV_FILE="${CONFIG_DIR}/.env"
LOG_FILE="/var/log/upload-on-complete.log"

# Load .env
if [ -f "$ENV_FILE" ]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
fi

GDRIVE_REMOTE="${GDRIVE_REMOTE:-gdrive}"
GDRIVE_MEDIA_PATH="${GDRIVE_MEDIA_PATH:-Media}"

TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')

echo "[${TIMESTAMP}] Torrent completed: ${TORRENT_NAME}" >> "$LOG_FILE"
echo "[${TIMESTAMP}]   Content path: ${CONTENT_PATH}" >> "$LOG_FILE"
echo "[${TIMESTAMP}]   Category: ${CATEGORY}" >> "$LOG_FILE"

# Validate content path exists
if [ -z "$CONTENT_PATH" ] || [ ! -e "$CONTENT_PATH" ]; then
    echo "[${TIMESTAMP}]   ERROR: Content path does not exist: ${CONTENT_PATH}" >> "$LOG_FILE"
    exit 1
fi

# Check rclone
if ! command -v rclone &>/dev/null; then
    echo "[${TIMESTAMP}]   ERROR: rclone not found" >> "$LOG_FILE"
    exit 1
fi

# Map category to Google Drive folder
GDRIVE_FOLDER=""
case "${CATEGORY,,}" in
    movie*|radarr*)
        GDRIVE_FOLDER="${GDRIVE_MEDIA_PATH}/Movies"
        ;;
    tv*|sonarr*|series*)
        GDRIVE_FOLDER="${GDRIVE_MEDIA_PATH}/TV"
        ;;
    *)
        GDRIVE_FOLDER="${GDRIVE_MEDIA_PATH}/Other"
        ;;
esac

echo "[${TIMESTAMP}]   Uploading to: ${GDRIVE_REMOTE}:${GDRIVE_FOLDER}/" >> "$LOG_FILE"

# Move to Google Drive
# Using rclone move: uploads then deletes the local copy to free phone storage
if [ -d "$CONTENT_PATH" ]; then
    # It's a directory (multi-file torrent)
    rclone move "$CONTENT_PATH" "${GDRIVE_REMOTE}:${GDRIVE_FOLDER}/${TORRENT_NAME}" \
        --transfers 2 \
        --checkers 4 \
        --log-file "$LOG_FILE" \
        --log-level INFO \
        --stats 0 \
        2>&1

    # Remove empty directory after move
    rmdir "$CONTENT_PATH" 2>/dev/null || true
else
    # It's a single file
    PARENT_DIR=$(dirname "$CONTENT_PATH")
    rclone move "$CONTENT_PATH" "${GDRIVE_REMOTE}:${GDRIVE_FOLDER}/" \
        --transfers 2 \
        --log-file "$LOG_FILE" \
        --log-level INFO \
        --stats 0 \
        2>&1
fi

echo "[${TIMESTAMP}]   ✓ Upload complete: ${TORRENT_NAME}" >> "$LOG_FILE"
