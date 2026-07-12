#!/usr/bin/env bash
# =============================================================================
# Media Server — Boot-Time Startup Script
# =============================================================================
# Starts rclone WebDAV server and Docker Compose media stack.
# Called on phone boot. Add to ~/.termux/boot/start-chroot:
#
#   su -c "bash $HOME/scripts/chroot-ubuntu.sh bash /srv/media-server/scripts/start.sh"
#
# Can also be run manually inside the chroot:
#   bash /srv/media-server/scripts/start.sh
# =============================================================================

set -euo pipefail

# Ensure correct HOME directory inside chroot
export HOME="/root"
CONFIG_DIR="/srv/media-server"
ENV_FILE="${CONFIG_DIR}/.env"
LOG_DIR="/var/log"

# Load .env
if [ -f "$ENV_FILE" ]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
fi

GDRIVE_REMOTE="${GDRIVE_REMOTE:-gdrive}"
GDRIVE_MEDIA_PATH="${GDRIVE_MEDIA_PATH:-Media}"
RCLONE_CACHE_SIZE="${RCLONE_CACHE_SIZE:-5G}"
RCLONE_WEBDAV_PORT="${RCLONE_WEBDAV_PORT:-8081}"
MEDIA_DIR="${MEDIA_DIR:-/srv/media}"

echo "[media-server] Starting media server stack..."

# =============================================================================
# 1. Start rclone WebDAV server (Google Drive → local WebDAV endpoint)
# =============================================================================
if command -v rclone &>/dev/null; then
    RCLONE_CONFIG="/root/.config/rclone/rclone.conf"
    if [ -f "$RCLONE_CONFIG" ] && rclone listremotes 2>/dev/null | grep -q "^${GDRIVE_REMOTE}:"; then

        if pgrep -f "rclone mount ${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}" >/dev/null 2>&1; then
            echo "[media-server] rclone Google Drive mount already active."
        else
            echo "[media-server] Mounting Google Drive → ${MEDIA_DIR}..."

            mkdir -p /var/cache/rclone "${MEDIA_DIR}"

            # Unmount first if anything is hung or mounted
            fusermount3 -u "${MEDIA_DIR}" >/dev/null 2>&1 || true

            nohup rclone mount "${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}" "${MEDIA_DIR}" \
                --vfs-cache-mode full \
                --cache-dir /var/cache/rclone \
                --vfs-cache-max-size "${RCLONE_CACHE_SIZE}" \
                --vfs-cache-max-age 72h \
                --allow-other \
                --allow-non-empty \
                --dir-cache-time 168h \
                --buffer-size 64M \
                --vfs-read-chunk-size 32M \
                --vfs-read-chunk-size-limit 256M \
                --vfs-read-ahead 128M \
                --log-file "${LOG_DIR}/rclone.log" \
                --log-level INFO \
                >/dev/null 2>&1 &

            # Wait for the mount to become active
            for i in $(seq 1 10); do
                if mountpoint -q "${MEDIA_DIR}" 2>/dev/null; then
                    echo "[media-server] Google Drive successfully mounted at ${MEDIA_DIR}"
                    break
                fi
                sleep 1
            done
        fi
    else
        echo "[media-server] rclone not configured. Run setup.sh first."
    fi
else
    echo "[media-server] rclone not installed. Run setup.sh first."
fi

# =============================================================================
# 2. Start Docker Compose stack
# =============================================================================
COMPOSE_FILE="${CONFIG_DIR}/docker-compose.yml"

if [ -f "$COMPOSE_FILE" ]; then
    echo "[media-server] Starting Docker Compose stack..."

    COMPOSE_CMD=""
    if docker compose version >/dev/null 2>&1; then
        COMPOSE_CMD="docker compose"
    elif command -v docker-compose &>/dev/null; then
        COMPOSE_CMD="docker-compose"
    else
        echo "[media-server] docker-compose not found!"
        exit 1
    fi

    cd "${CONFIG_DIR}"
    ${COMPOSE_CMD} --env-file "${CONFIG_DIR}/.env" -f "$COMPOSE_FILE" up -d

    echo "[media-server] Docker stack started."
else
    echo "[media-server] docker-compose.yml not found at ${COMPOSE_FILE}. Run setup.sh first."
fi

# =============================================================================
# 3. Start cron daemon (for periodic Google Drive sync)
# =============================================================================
if command -v cron &>/dev/null || command -v crond &>/dev/null; then
    if ! pgrep -x cron >/dev/null 2>&1 && ! pgrep -x crond >/dev/null 2>&1; then
        echo "[media-server] Starting cron daemon..."
        service cron start 2>/dev/null || cron 2>/dev/null || crond 2>/dev/null || true
    fi
fi

# =============================================================================
# Summary
# =============================================================================
echo ""
echo "[media-server] ✅ All services started."
echo "[media-server] Containers:"
docker ps --format "  {{.Names}}: {{.Status}}" 2>/dev/null || true
echo ""
