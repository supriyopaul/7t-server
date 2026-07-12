#!/usr/bin/env bash
# =============================================================================
# Media Server — One-Shot Setup Script
# =============================================================================
# Installs rclone, authenticates Google Drive, creates all directories,
# installs docker-compose, deploys the full *arr stack.
#
# Run inside the Ubuntu chroot as root:
#   bash /srv/media-server/scripts/setup.sh
#
# Or from Termux:
#   su -c "bash $HOME/scripts/chroot-ubuntu.sh bash /srv/media-server/scripts/setup.sh"
# =============================================================================

set -euo pipefail

# Ensure correct HOME directory inside chroot
export HOME="/root"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="${PROJECT_DIR}/.env"

# Load .env if it exists
if [ -f "$ENV_FILE" ]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
fi

# Defaults (can be overridden via .env)
GDRIVE_REMOTE="${GDRIVE_REMOTE:-gdrive}"
GDRIVE_MEDIA_PATH="${GDRIVE_MEDIA_PATH:-Media}"
RCLONE_CACHE_SIZE="${RCLONE_CACHE_SIZE:-5G}"
RCLONE_WEBDAV_PORT="${RCLONE_WEBDAV_PORT:-8081}"
DOWNLOADS_DIR="${DOWNLOADS_DIR:-/downloads}"
MEDIA_DIR="${MEDIA_DIR:-/srv/media}"
CONFIG_DIR="${CONFIG_DIR:-/srv/media-server}"

RCLONE_VERSION="v1.68.2"
RCLONE_ARCH="linux-arm64"

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   📡 Media Server — Setup                    ║"
echo "║   Prowlarr + Radarr + Sonarr + qBittorrent   ║"
echo "║   + Jellyfin + Google Drive                   ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

# =============================================================================
# Step 1: Install rclone
# =============================================================================
echo "━━━ Step 1/7: Install rclone ━━━"

if command -v rclone &>/dev/null; then
    echo "[✓] rclone already installed: $(rclone --version | head -1)"
else
    echo "[*] Installing rclone ${RCLONE_VERSION}..."

    apt-get update -qq && apt-get install -y -qq curl unzip ca-certificates >/dev/null 2>&1 || true

    TEMP_DIR=$(mktemp -d)
    cd "$TEMP_DIR"

    RCLONE_ZIP="rclone-${RCLONE_VERSION}-${RCLONE_ARCH}.zip"
    curl -fsSL "https://downloads.rclone.org/${RCLONE_VERSION}/${RCLONE_ZIP}" -o "$RCLONE_ZIP"
    unzip -q "$RCLONE_ZIP"
    cp "rclone-${RCLONE_VERSION}-${RCLONE_ARCH}/rclone" /usr/local/bin/rclone
    chmod +x /usr/local/bin/rclone

    cd /
    rm -rf "$TEMP_DIR"
    echo "[✓] rclone installed: $(rclone --version | head -1)"
fi

# =============================================================================
# Step 2: Google Drive Authentication
# =============================================================================
echo ""
echo "━━━ Step 2/7: Google Drive Authentication ━━━"

RCLONE_CONFIG="/root/.config/rclone/rclone.conf"
HOST_CONFIG="/data/data/com.termux/files/home/rclone.conf.host"

if [ ! -f "$RCLONE_CONFIG" ] && [ -f "$HOST_CONFIG" ]; then
    echo "[*] Found pre-configured rclone config from host Mac. Importing..."
    mkdir -p "$(dirname "$RCLONE_CONFIG")"
    cp "$HOST_CONFIG" "$RCLONE_CONFIG"
    echo "[✓] Config imported successfully."
fi

if [ -f "$RCLONE_CONFIG" ] && grep -q "\[${GDRIVE_REMOTE}\]" "$RCLONE_CONFIG"; then
    echo "[✓] Google Drive remote '${GDRIVE_REMOTE}' already configured."

    echo "    Testing connection..."
    if rclone lsd "${GDRIVE_REMOTE}:" --max-depth 1 2>/dev/null; then
        echo "[✓] Connection successful!"
    else
        echo "[!] Connection failed. Re-authenticate with: rclone config reconnect ${GDRIVE_REMOTE}:"
    fi
else
    echo ""
    echo "┌────────────────────────────────────────────┐"
    echo "│  Google Drive OAuth — Headless Setup       │"
    echo "├────────────────────────────────────────────┤"
    echo "│                                            │"
    echo "│  Since this phone has no browser, you      │"
    echo "│  need to authorize from your Mac/laptop:   │"
    echo "│                                            │"
    echo "│  1. On your Mac, run:                      │"
    echo "│     rclone authorize \"drive\"               │"
    echo "│     (install with: brew install rclone)     │"
    echo "│                                            │"
    echo "│  2. A browser opens — log into Google      │"
    echo "│  3. Copy the token JSON that rclone prints │"
    echo "│  4. Come back here and paste it when asked │"
    echo "│                                            │"
    echo "└────────────────────────────────────────────┘"
    echo ""
    echo "Starting interactive rclone config..."
    echo "  → Name: ${GDRIVE_REMOTE}"
    echo "  → Storage type: drive"
    echo "  → Scope: 1 (Full access)"
    echo "  → Auto config: No"
    echo ""

    mkdir -p "$(dirname "$RCLONE_CONFIG")"
    rclone config
fi

# =============================================================================
# Step 3: Create Google Drive folder structure
# =============================================================================
echo ""
echo "━━━ Step 3/7: Google Drive Folders ━━━"

if rclone lsd "${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}" 2>/dev/null; then
    echo "[✓] '${GDRIVE_MEDIA_PATH}' folder exists on Google Drive:"
    rclone lsd "${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}" --max-depth 1 2>/dev/null | head -10 || true
else
    echo "[*] Creating folder structure on Google Drive..."
    rclone mkdir "${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}/Movies" 2>/dev/null || true
    rclone mkdir "${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}/TV" 2>/dev/null || true
    echo "[✓] Created ${GDRIVE_REMOTE}:${GDRIVE_MEDIA_PATH}/{Movies,TV}"
fi

# =============================================================================
# Step 4: Create local directory structure
# =============================================================================
echo ""
echo "━━━ Step 4/7: Local Directories ━━━"

# Download directories (temporary, auto-cleaned)
mkdir -p "${DOWNLOADS_DIR}/complete/movies"
mkdir -p "${DOWNLOADS_DIR}/complete/tv"
mkdir -p "${DOWNLOADS_DIR}/incomplete"

# Media directories (synced from Google Drive for Jellyfin)
mkdir -p "${MEDIA_DIR}/Movies"
mkdir -p "${MEDIA_DIR}/TV"

# Service config directories
mkdir -p "${CONFIG_DIR}/prowlarr"
mkdir -p "${CONFIG_DIR}/radarr"
mkdir -p "${CONFIG_DIR}/sonarr"
mkdir -p "${CONFIG_DIR}/qbittorrent"
mkdir -p "${CONFIG_DIR}/jellyfin/config"
mkdir -p "${CONFIG_DIR}/jellyfin/cache"
mkdir -p "${CONFIG_DIR}/portal"
mkdir -p "${CONFIG_DIR}/scripts"

# rclone cache
mkdir -p /var/cache/rclone

echo "[✓] Directories created:"
echo "    Downloads: ${DOWNLOADS_DIR}/{complete,incomplete}"
echo "    Media:     ${MEDIA_DIR}/{Movies,TV}"
echo "    Configs:   ${CONFIG_DIR}/{prowlarr,radarr,sonarr,...}"

# =============================================================================
# Step 5: Install Docker Compose (if missing)
# =============================================================================
echo ""
echo "━━━ Step 5/7: Docker Compose ━━━"

COMPOSE_CMD=""
if docker compose version >/dev/null 2>&1; then
    COMPOSE_CMD="docker compose"
    echo "[✓] Docker Compose (plugin): $(docker compose version --short 2>/dev/null || echo 'available')"
elif command -v docker-compose &>/dev/null; then
    COMPOSE_CMD="docker-compose"
    echo "[✓] Docker Compose (standalone): $(docker-compose --version)"
else
    echo "[*] Installing Docker Compose..."
    COMPOSE_VERSION="v2.29.1"
    curl -fsSL "https://github.com/docker/compose/releases/download/${COMPOSE_VERSION}/docker-compose-linux-aarch64" \
        -o /usr/local/bin/docker-compose
    chmod +x /usr/local/bin/docker-compose
    COMPOSE_CMD="docker-compose"
    echo "[✓] Installed: $(docker-compose --version)"
fi

# =============================================================================
# Step 6: Copy files into the chroot
# =============================================================================
echo ""
echo "━━━ Step 6/7: Deploy Configuration ━━━"

# Copy docker-compose.yml
if [ -f "${PROJECT_DIR}/docker-compose.yml" ] && [ "$(readlink -f "${PROJECT_DIR}/docker-compose.yml")" != "$(readlink -f "${CONFIG_DIR}/docker-compose.yml")" ]; then
    cp "${PROJECT_DIR}/docker-compose.yml" "${CONFIG_DIR}/docker-compose.yml"
fi
echo "[✓] docker-compose.yml in place."

# Copy .env
if [ -f "${PROJECT_DIR}/.env" ] && [ "$(readlink -f "${PROJECT_DIR}/.env")" != "$(readlink -f "${CONFIG_DIR}/.env")" ]; then
    cp "${PROJECT_DIR}/.env" "${CONFIG_DIR}/.env"
fi
echo "[✓] .env in place."

# Copy scripts
for script in start.sh gdrive-sync.sh upload-on-complete.sh; do
    if [ -f "${SCRIPT_DIR}/${script}" ]; then
        if [ "$(readlink -f "${SCRIPT_DIR}/${script}")" != "$(readlink -f "${CONFIG_DIR}/scripts/${script}")" ]; then
            cp "${SCRIPT_DIR}/${script}" "${CONFIG_DIR}/scripts/${script}"
        fi
        chmod +x "${CONFIG_DIR}/scripts/${script}"
        echo "[✓] ${script} is ready."
    fi
done

# Copy portal
if [ -f "${PROJECT_DIR}/portal/index.html" ]; then
    if [ "$(readlink -f "${PROJECT_DIR}/portal/index.html")" != "$(readlink -f "${CONFIG_DIR}/portal/index.html")" ]; then
        cp "${PROJECT_DIR}/portal/index.html" "${CONFIG_DIR}/portal/index.html"
    fi
    echo "[✓] portal/index.html in place."
fi

# =============================================================================
# Step 7: Pull images and start the stack
# =============================================================================
echo ""
echo "━━━ Step 7/7: Deploy Stack ━━━"

cd "${CONFIG_DIR}"

echo "[*] Pulling Docker images (this takes a while on first run)..."
echo ""
${COMPOSE_CMD} --env-file "${CONFIG_DIR}/.env" -f "${CONFIG_DIR}/docker-compose.yml" pull

echo ""
echo "[*] Starting all services..."
${COMPOSE_CMD} --env-file "${CONFIG_DIR}/.env" -f "${CONFIG_DIR}/docker-compose.yml" up -d

echo ""
echo "[*] Waiting for services to initialize (30 seconds)..."
sleep 30

# =============================================================================
# Step 8: Configure app integrations (API links, qBittorrent settings)
# =============================================================================
echo ""
echo "━━━ Step 8/9: Configure App Integrations ━━━"

# Set qBittorrent password, save path, and autorun hook from .env
if [ -f "${SCRIPT_DIR}/set-qbittorrent-password.py" ]; then
    echo "[*] Configuring qBittorrent..."
    python3 "${SCRIPT_DIR}/set-qbittorrent-password.py" && echo "[✓] qBittorrent configured." || echo "[!] qBittorrent config failed — run manually."
fi

# Link Prowlarr → Radarr/Sonarr, add qBittorrent as download client
if [ -f "${SCRIPT_DIR}/configure-apps.py" ]; then
    echo "[*] Linking *arr apps (Prowlarr → Radarr/Sonarr, download clients)..."
    python3 "${SCRIPT_DIR}/configure-apps.py" && echo "[✓] App integrations configured." || echo "[!] App config failed — run manually."
fi

# =============================================================================
# Step 8: Setup cron for Google Drive sync
# =============================================================================
echo ""
echo "━━━ Bonus: Setting up Google Drive sync cron ━━━"

# Install cron if not present
if ! command -v crontab &>/dev/null; then
    apt-get install -y -qq cron >/dev/null 2>&1 || true
fi

# Add cron job (every 15 minutes)
CRON_LINE="*/15 * * * * ${CONFIG_DIR}/scripts/gdrive-sync.sh >> /var/log/gdrive-sync-cron.log 2>&1"
if crontab -l 2>/dev/null | grep -q "gdrive-sync.sh"; then
    echo "[✓] Cron job already exists"
else
    (crontab -l 2>/dev/null; echo "$CRON_LINE") | crontab -
    echo "[✓] Cron job added: gdrive-sync.sh every 15 minutes"
fi

# Start cron daemon if not running
if ! pgrep -x cron >/dev/null 2>&1; then
    service cron start 2>/dev/null || cron 2>/dev/null || true
fi

# =============================================================================
# Final Summary
# =============================================================================
echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   ✅ Media Server Setup Complete!             ║"
echo "╚══════════════════════════════════════════════╝"
echo ""

echo "Service Status:"
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Image}}" 2>/dev/null || docker ps

IP="${PHONE_IP:-$(hostname -I | awk '{print $1}' 2>/dev/null || echo "127.0.0.1")}"
echo ""
echo "┌────────────────────────────────────────────┐"
echo "│  Access URLs                               │"
echo "├────────────────────────────────────────────┤"
echo "│  🏠 Portal:      http://${IP}              │"
echo "│  🔍 Prowlarr:    http://${IP}:${PROWLARR_PORT:-9696}         │"
echo "│  🎬 Radarr:      http://${IP}:${RADARR_PORT:-7878}         │"
echo "│  📺 Sonarr:      http://${IP}:${SONARR_PORT:-8989}         │"
echo "│  ⬇️  qBittorrent: http://${IP}:${QBITTORRENT_PORT:-8080}         │"
echo "│  📡 Jellyfin:    http://${IP}:${JELLYFIN_PORT:-8096}         │"
echo "└────────────────────────────────────────────┘"
echo ""
echo "Next steps:"
echo "  1. Open Prowlarr (:9696) → Add indexers"
echo "  2. Open Radarr (:7878) → Settings → Add qBittorrent as download client"
echo "  3. Open Sonarr (:8989) → Settings → Add qBittorrent as download client"
echo "  4. Open Prowlarr → Settings → Apps → Add Radarr + Sonarr"
echo "  5. Open qBittorrent (:8080) → Settings → Downloads → Run on completion:"
echo "     /scripts/upload-on-complete.sh \"%N\" \"%F\" \"%C\""
echo "  6. Open Jellyfin (:8096) → Add libraries (Movies, TV)"
echo "  7. Install Jellyfin DLNA plugin for TV streaming"
echo ""
echo "Auto-start on boot:"
echo "  Add this line to ~/.termux/boot/start-chroot:"
echo "  su -c \"bash \$HOME/scripts/chroot-ubuntu.sh bash /srv/media-server/scripts/start.sh\""
echo ""
