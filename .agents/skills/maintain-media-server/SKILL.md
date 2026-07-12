---
name: maintain-media-server
description: Use when managing, maintaining, debugging, restarting, configuring, or updating the rooted Android OnePlus 7T media server stack (Portal, Prowlarr, Radarr, Sonarr, qBittorrent, FlareSolverr, Jellyfin, and rclone mounts).
---

# OnePlus 7T Media Server Maintenance Guide

This skill provides step-by-step guidance on how the OnePlus 7T headless media server stack is designed, configured, and maintained, along with critical recovery steps for common failures (like storage space exhaustion).

---

## 1. System Architecture

The server runs on a rooted **OnePlus 7T** (HD1901) running OxygenOS (Android 12) with the following layers:
1.  **Termux Environment**: Host environment handling SSH daemon (`sshd` on port `8022`) and starting the chroot on system boot.
2.  **Ubuntu Chroot**: Located at `/data/data/com.termux/files/usr/var/lib/proot-distro/containers/ubuntu/rootfs`. This is the execution target for all media services.
3.  **Docker & Docker Compose**: Runs inside the chroot, managing containerized services with `network_mode: host` to bypass Android network restrictions.
4.  **Google Drive FUSE Mount**: The Google Drive remote (`gdrive:Media`) is mounted directly on `/srv/media` inside the chroot using `rclone mount`. FUSE helper `fuse3` is installed inside Ubuntu to enable this.

---

## 2. Configuration & Single Source of Truth

To ensure security and flexibility, **never hardcode passwords, IP addresses, or API keys** in scripts or documentation.
*   **Env File**: All parameters must be read from `/srv/media-server/.env` inside the chroot.
*   **IP Addresses**: Use the variable `PHONE_IP` from `.env`. Never hardcode raw IP addresses.
*   **Passwords & Users**: Use `MEDIA_SERVER_PASSWORD`, `MEDIA_SERVER_USER`, and `QBITTORRENT_USER` from `.env`. **Never hardcode these values** in scripts, docs, or this skill file.

### Service Port Map:
*   **Portal (Dashboard)**: `:80`
*   **Prowlarr**: `:9696`
*   **Radarr**: `:7878`
*   **Sonarr**: `:8989`
*   **qBittorrent**: `:8080`
*   **Jellyfin**: `:8096`

---

## 3. Storage Deadlocks (Crucial Operational Knowledge)

Because the phone has limited local storage (`/data` partition), downloads are designed to be temporary. The final storage is Google Drive.

### The Problem:
*   If qBittorrent saves files in `/config` or inside its internal profile path (e.g. `/srv/media-server/qbittorrent/qBittorrent/downloads/`), it writes directly to the phone's internal memory.
*   If the phone's storage reaches **100% capacity (0 bytes free)**, the Docker daemon (and runc/containerd) will crash or refuse to launch shim tasks, returning `no space left on device`.
*   You cannot restart containers or create local rclone VFS caches when in this state.

### The Resolution (Deadlock Breaker):
If the disk is 100% full:
1.  **Stop qBittorrent**: Run `docker stop qbittorrent` to release file handles.
2.  **Identify & Move files**: Locate the downloaded media files inside the configuration directory and use `rclone move` to upload them directly to Google Drive (which does not use local disk cache).
    ```bash
    # Move TV Shows
    env HOME=/root rclone move "/srv/media-server/qbittorrent/qBittorrent/downloads/" "gdrive:Media/TV/"
    ```
3.  **Confirm Reclaimed Space**: Run `df -h /data` to verify that space has been freed.
4.  **Restart Services**: Run `docker start qbittorrent` and restart any unhealthy containers (like `jellyfin`).
5.  **Verify qBittorrent SavePath**: Ensure that `Downloads\SavePath` in `qBittorrent.conf` is set to `/downloads` so future downloads go to the monitored `/downloads` directory rather than the config folder.

---

## 4. Google Drive Mount & Jellyfin Syncing

*   **Rclone Config Path**: `/root/.config/rclone/rclone.conf` (set via `RCLONE_CONFIG_PATH` in `.env`).
*   **Rclone Mount Command**: The mount is started in `start.sh` using FUSE (`rclone mount`), not WebDAV:
    ```bash
    nohup rclone mount "gdrive:Media" "/srv/media" \
        --vfs-cache-mode full \
        --cache-dir /var/cache/rclone \
        --vfs-cache-max-size 5G \
        --vfs-cache-max-age 72h \
        --allow-other \
        --allow-non-empty \
        ...
    ```
*   **Jellyfin Library Scanning**: Because `rclone mount` is a FUSE filesystem, it does **not** support standard Linux `inotify` directory change notifications. Jellyfin will not automatically detect newly uploaded movies or TV shows.
    *   **Action**: Users must trigger a manual scan in the Jellyfin web UI under **Dashboard ➔ Libraries ➔ Scan Library Files**, or configure a scheduled task in Jellyfin to run library scans periodically (e.g., every 30 minutes).

---

## 5. qBittorrent Configuration Checks

After setup, verify these settings are correct:

*   **SavePath**: Must be `/downloads` (mapped to `DOWNLOADS_DIR`). If it shows `/config/qBittorrent/downloads`, run `set-qbittorrent-password.py` to fix it.
    ```bash
    python3 /srv/media-server/scripts/set-qbittorrent-password.py
    ```
*   **Autorun Hook**: `AutoRun\enabled` must be `true` and `AutoRun\Program` must point to `upload-on-complete.sh`. The script above sets this automatically.
*   **Verify via API** (from inside chroot):
    ```bash
    # Login
    curl -s -c /tmp/qbt.txt -X POST http://localhost:8080/api/v2/auth/login \
      -d "username=$(grep QBITTORRENT_USER /srv/media-server/.env | cut -d= -f2)&password=$(grep MEDIA_SERVER_PASSWORD /srv/media-server/.env | cut -d= -f2)"
    # Check save_path
    curl -s -b /tmp/qbt.txt http://localhost:8080/api/v2/app/preferences | grep -o '"save_path":"[^"]*"'
    ```

---

## 6. Startup & Maintenance Commands

All maintenance commands must be run within the Ubuntu chroot namespace.

*   **Enter Chroot**:
    ```bash
    su -c "sh /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh"
    ```
*   **Start Stack (Mount + Docker)**:
    ```bash
    bash /srv/media-server/scripts/start.sh
    ```
*   **Monitor Mount Logs**:
    ```bash
    tail -f /var/log/rclone.log
    ```
*   **Monitor Docker Status**:
    ```bash
    docker ps -a
    ```
