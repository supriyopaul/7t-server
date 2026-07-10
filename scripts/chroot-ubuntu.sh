#!/usr/bin/env bash
# Script to mount and enter the Ubuntu chroot environment with root privileges.
# Location on phone: /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh

set -euo pipefail

CHROOT_DIR="/data/data/com.termux/files/usr/var/lib/proot-distro/containers/ubuntu/rootfs"

# Function to check if a directory is already a mount point (handles bind mounts correctly)
is_mounted() {
    local target="$1"
    local abs_target
    abs_target=$(readlink -f "$target" 2>/dev/null || echo "$target")
    # Search for the exact mount point in /proc/self/mountinfo
    grep -q " $abs_target " /proc/self/mountinfo 2>/dev/null
}

# Function to mount a filesystem if it is not already mounted
mount_if_not() {
    local source="$1"
    local target="$2"
    local type="$3"
    local options="${4:-}"
    
    if ! is_mounted "$target"; then
        echo "[*] Mounting $target..."
        if [ -n "$options" ]; then
            mount -t "$type" -o "$options" "$source" "$target"
        else
            mount -t "$type" "$source" "$target"
        fi
    fi
}

# Function to bind mount if it is not already mounted
bind_mount_if_not() {
    local source="$1"
    local target="$2"
    
    if ! is_mounted "$target"; then
        echo "[*] Bind mounting $source to $target..."
        mount --bind "$source" "$target"
    fi
}

# Function to recursively bind mount if it is not already mounted
rbind_mount_if_not() {
    local source="$1"
    local target="$2"
    
    if ! is_mounted "$target"; then
        echo "[*] Recursively bind mounting $source to $target..."
        mount --rbind "$source" "$target"
    fi
}

# We must be root to mount these
if [ "$(id -u)" -ne 0 ]; then
    echo "[-] Error: This script must be run as root (su)."
    exit 1
fi

# Ensure chroot folder exists
if [ ! -d "$CHROOT_DIR" ]; then
    echo "[-] Error: Ubuntu rootfs directory does not exist at $CHROOT_DIR"
    echo "    Please run 'proot-distro install ubuntu' inside Termux first."
    exit 1
fi

# Ensure the chroot rootfs directory itself is a mount point (required for containerd mount info resolution)
bind_mount_if_not "$CHROOT_DIR" "$CHROOT_DIR"

# Create target mount points inside the chroot if they don't exist
mkdir -p "$CHROOT_DIR/proc" "$CHROOT_DIR/sys" "$CHROOT_DIR/dev"

# Mount base filesystems
mount_if_not proc "$CHROOT_DIR/proc" proc
mount_if_not sysfs "$CHROOT_DIR/sys" sysfs
bind_mount_if_not /dev "$CHROOT_DIR/dev"

# Ensure host cgroups are recursively bind-mounted inside the chroot (crucial for Docker containerd runtime)
mkdir -p "$CHROOT_DIR/sys/fs/cgroup"
rbind_mount_if_not /sys/fs/cgroup "$CHROOT_DIR/sys/fs/cgroup"

# Now that /dev is bind-mounted, ensure /dev/pts and /dev/shm exist on the host/chroot
mkdir -p /dev/pts /dev/shm

# Mount sub-filesystems
mount_if_not devpts "$CHROOT_DIR/dev/pts" devpts
mount_if_not tmpfs "$CHROOT_DIR/dev/shm" tmpfs

# Ensure correct DNS inside the chroot by copying host resolv.conf
if [ -f /etc/resolv.conf ]; then
    cp /etc/resolv.conf "$CHROOT_DIR/etc/resolv.conf"
elif [ -f /system/etc/resolv.conf ]; then
    cp /system/etc/resolv.conf "$CHROOT_DIR/etc/resolv.conf"
else
    # Fallback to Google DNS
    echo -e "nameserver 8.8.8.8\nnameserver 8.8.4.4" > "$CHROOT_DIR/etc/resolv.conf"
fi

# Fix groups/permissions inside the chroot for network socket creation (Android specific)
# Android restricts internet access to processes that are members of the inet group (GID 3003)
# Let's ensure aid_inet exists inside Ubuntu and root/other users are added to it
if ! grep -q "aid_inet" "$CHROOT_DIR/etc/group"; then
    echo "[*] Configuring Android network groups (aid_inet, aid_net_raw) inside Ubuntu..."
    echo "aid_inet:x:3003:root" >> "$CHROOT_DIR/etc/group"
    echo "aid_net_raw:x:3004:root" >> "$CHROOT_DIR/etc/group"
fi

# Start Docker daemon if it isn't running and the docker command is installed inside the chroot
if [ -x "$CHROOT_DIR/usr/bin/dockerd" ] || [ -x "$CHROOT_DIR/usr/local/bin/dockerd" ] || [ -x "$CHROOT_DIR/bin/dockerd" ]; then
    # Check if dockerd is already running
    if ! chroot "$CHROOT_DIR" /usr/bin/env PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin pgrep -x "dockerd" >/dev/null; then
        echo "[*] Starting Docker daemon inside the Ubuntu chroot..."
        # Launch Docker in the background. It will use standard bridging.
        nohup chroot "$CHROOT_DIR" /usr/bin/env PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin dockerd > "$CHROOT_DIR/var/log/dockerd.log" 2>&1 &
        sleep 2
    fi
fi

# If a command was passed to this script, execute it inside the chroot
if [ "$#" -gt 0 ]; then
    chroot "$CHROOT_DIR" /usr/bin/env PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin "$@"
else
    echo "[+] Entering Ubuntu chroot environment. Type 'exit' to return to Android shell."
    chroot "$CHROOT_DIR" /usr/bin/env PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/bash --login
fi
