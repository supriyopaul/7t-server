# Media Server — *arr Stack on Phone

Automated media download and streaming system running on the OnePlus 7T phone server. Torrents download to temporary phone storage, auto-move to Google Drive, and stream to your TV via Jellyfin DLNA.

> **This is a self-contained module.** It lives entirely within `media-server/` and does not modify any existing phone-server scripts or configs.

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│  OnePlus 7T — Ubuntu Chroot — Docker (host networking)          │
│                                                                 │
│  Prowlarr (:9696) ──→ Radarr (:7878) ──→ qBittorrent (:8080)  │
│       │               Sonarr (:8989) ──↗         │              │
│       │                                          ↓              │
│       └── syncs indexers              downloads to /downloads   │
│                                          ↓              │       │
│                                   rclone move           │       │
│                                      ↓                  │       │
│                              ☁️ Google Drive              │       │
│                                      ↓                  │       │
│                               rclone WebDAV (:8081)     │       │
│                                      ↓                  │       │
│                              Jellyfin (:8096)           │       │
│                                      ↓                  │       │
│                              📺 TV (DLNA/Browser/App)    │       │
│                                                         │       │
│  Portal (:80) ── Landing page dashboard                 │       │
└─────────────────────────────────────────────────────────────────┘
```

---

## Quick Start

### 1. Copy files to the phone

```bash
# From your Mac
scp -r -P 8022 media-server/ u0_a250@<PHONE_IP>:~/media-server/
```

### 2. SSH in and deploy

```bash
ssh -p 8022 u0_a250@<PHONE_IP>

# Enter chroot and run setup
su -c "/data/data/com.termux/files/usr/bin/bash \
  /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh \
  bash /data/data/com.termux/files/home/media-server/scripts/setup.sh"
```

The setup script will:
1. Install rclone (ARM64)
2. Guide you through Google Drive authentication (requires `rclone authorize "drive"` on your Mac)
3. Create all directories
4. Install Docker Compose if missing
5. Pull Docker images (~3-4 GB total)
6. Deploy all containers
7. Set up cron for automatic Google Drive sync

### 3. Accessing the *arr apps
All app-to-app integrations (Prowlarr ➔ Radarr/Sonarr, Radarr ➔ qBittorrent, Sonarr ➔ qBittorrent) have been **automatically configured and linked**! You do not need to manually configure the API keys or download clients.

To log in:
1. Open the apps in your browser (see ports below).
2. For **Radarr**, **Sonarr**, and **Prowlarr**: If prompted to create an administrator account, use the values defined in your `.env` file:
   - Username: `<MEDIA_SERVER_USER>`
   - Password: `<MEDIA_SERVER_PASSWORD>`
3. For **qBittorrent**: Log in with:
   - Username: `<QBITTORRENT_USER>` (e.g. `admin`)
   - Password: `<MEDIA_SERVER_PASSWORD>`
4. For **Jellyfin**: Access `:<JELLYFIN_PORT>` and follow the setup wizard to create your streaming user account.

---

## Services

| Service | Port | Purpose | Default Credentials |
|---------|------|---------|-------------------|
| Portal | `:<PORTAL_PORT>` | Landing page dashboard | — |
| Prowlarr | `:<PROWLARR_PORT>` | Indexer manager | `<MEDIA_SERVER_USER>` / `<MEDIA_SERVER_PASSWORD>` |
| Radarr | `:<RADARR_PORT>` | Movie automation | `<MEDIA_SERVER_USER>` / `<MEDIA_SERVER_PASSWORD>` |
| Sonarr | `:<SONARR_PORT>` | TV show automation | `<MEDIA_SERVER_USER>` / `<MEDIA_SERVER_PASSWORD>` |
| qBittorrent | `:<QBITTORRENT_PORT>` | Torrent client | `<QBITTORRENT_USER>` / `<MEDIA_SERVER_PASSWORD>` |
| Jellyfin | `:<JELLYFIN_PORT>` | Media streaming + DLNA | Setup wizard on first access |
| FlareSolverr | `:<FLARESOLVERR_PORT>` | Cloudflare bypass proxy | No auth (internal only) |

---

## Google Drive Sync

Downloads are **automatically moved to Google Drive** via two mechanisms:

1. **Per-torrent hook**: `upload-on-complete.sh` runs when each torrent finishes, uploading immediately
2. **Cron fallback**: `gdrive-sync.sh` runs every 15 minutes as a safety net

Phone storage is only used temporarily for active downloads.

---

## Watching on TV

| TV Type | Method |
|---------|--------|
| Smart TV (Samsung/LG/Sony) | DLNA auto-discovery — Jellyfin appears as a source |
| Android TV / Fire Stick | Install Jellyfin app → `http://<PHONE_IP>:<JELLYFIN_PORT>` |
| Any browser | Open `http://<PHONE_IP>:<JELLYFIN_PORT>` |
| Chromecast | Cast from Jellyfin web UI or mobile app |

---

## File Structure

```
media-server/
├── .env                           # Configuration (ports, paths, credentials, GDrive)
├── docker-compose.yml             # All 7 services (including FlareSolverr)
├── README.md                      # This file
├── scripts/
│   ├── setup.sh                   # One-shot deployment (installs, configures, starts)
│   ├── start.sh                   # Boot-time startup (rclone mount + docker stack)
│   ├── configure-apps.py          # API link: Prowlarr→Radarr/Sonarr, qBittorrent client
│   ├── set-qbittorrent-password.py# Set qBittorrent password, SavePath, autorun hook
│   ├── gdrive-sync.sh             # Cron: move downloads → GDrive every 15 min
│   ├── upload-on-complete.sh      # qBit completion → immediate GDrive upload
│   └── sync-hosts.py              # Resolve torrent site IPs → /etc/hosts (DNS bypass)
└── portal/
    └── index.html                 # Landing page dashboard
```

---

## Disk Usage

| Location | Contents | Size |
|----------|----------|------|
| Phone `/downloads/` | Active downloads (temp) | Auto-cleaned |
| Phone `/srv/media-server/` | App configs + databases | ~2 GB |
| Phone `/var/cache/rclone/` | rclone VFS cache | ≤5 GB (configurable) |
| Google Drive | All completed media | Your GDrive quota |

---

## Verified Integration Status

The server configuration and integrations have been verified programmatically and are fully functional:
- **Prowlarr ➔ Radarr & Sonarr**: Connected and configured for `fullSync` of indexers.
- **Indexers Active**: YTS, The Pirate Bay, Nyaa.si, and World-torrent.
- **Download Client**: qBittorrent is linked as the download client in both Radarr and Sonarr.
- **Root Paths**: `/movies` and `/tv` are mapped and verified inside Radarr and Sonarr respectively.
- **Jellyfin**: Reachable and running successfully (v10.11.11+).
- **FlareSolverr**: Proxy registered in Prowlarr for Cloudflare-protected indexers.

---

## Common Issues & Fixes

### qBittorrent Saving to Phone Internal Storage

**Symptom**: Disk fills up; downloads go to `/config/qBittorrent/downloads` instead of `/downloads`.

**Fix**: Re-run the configuration script inside the chroot:
```bash
python3 /srv/media-server/scripts/set-qbittorrent-password.py
```
This sets `SavePath=/downloads`, enables the autorun upload hook, and updates the password — all from `.env`. This is automatically run by `setup.sh`.

### Autorun Upload Hook Not Firing

**Symptom**: Torrents complete but files stay on phone and are not uploaded to Google Drive.

**Verify** (from inside chroot):
```bash
curl -s -b /tmp/qbt.txt http://localhost:8080/api/v2/app/preferences | grep -o '"autorun_enabled":[^,]*'
```
Should return `"autorun_enabled":true`. If false, re-run `set-qbittorrent-password.py`.

### Storage Deadlock (Disk 100% Full)

If the phone is 100% full:
1. `docker stop qbittorrent`
2. `env HOME=/root rclone move "/srv/media-server/qbittorrent/qBittorrent/downloads/" "gdrive:Media/TV/"`
3. `df -h /data` — confirm space freed
4. `docker start qbittorrent` — restart stack
5. Re-run `set-qbittorrent-password.py` to ensure SavePath is correct going forward

### DNS Issues with Torrent Indexers

If indexers fail to connect, run the DNS bypass script inside the chroot:
```bash
python3 /srv/media-server/scripts/sync-hosts.py
```
This resolves torrent site domains via Google DoH and writes them to `/etc/hosts`, bypassing broken DNS resolvers.

### rclone Mount Not Active

Check from inside chroot:
```bash
mountpoint -q /srv/media && echo "Mounted" || echo "NOT mounted"
tail -50 /var/log/rclone.log
```
To remount manually:
```bash
bash /srv/media-server/scripts/start.sh
```
