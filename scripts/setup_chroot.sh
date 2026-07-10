#!/usr/bin/env bash
# Automate setup of Ubuntu chroot and Docker inside it on the OnePlus 7T over ADB.
# This script runs on the Mac.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Load configuration from config.env if present
if [ -f "${WORKSPACE}/config.env" ]; then
    echo "[*] Loading configuration from config.env..."
    # shellcheck disable=SC1090
    source "${WORKSPACE}/config.env"
fi

# Apply config overrides or defaults
PORT="${SSH_PORT:-8022}"
ADB_DEVICE_ID="${ADB_DEVICE_ID:-}"

# Wrap adb tool to enforce target device targeting
adb() {
    if [ -n "${DEVICE_ID:-}" ]; then
        command adb -s "$DEVICE_ID" "$@"
    else
        command adb "$@"
    fi
}

echo "===================================================="
# Poll for ADB device
echo "[*] Checking for connected Android devices via ADB..."
while true; do
    DEVICES=$(command adb devices | grep -v "List of devices")
    if [ -n "${ADB_DEVICE_ID}" ]; then
        if echo "$DEVICES" | grep -q "^${ADB_DEVICE_ID}[[:space:]]\+device$"; then
            DEVICE_ID="${ADB_DEVICE_ID}"
            echo "[+] Found specified target device: $DEVICE_ID"
            break
        else
            echo "[-] Target device ${ADB_DEVICE_ID} not found or unauthorized. Please connect and unlock your device."
            sleep 5
        fi
    else
        if echo "$DEVICES" | grep -q "device$"; then
            DEVICE_ID=$(echo "$DEVICES" | grep "device$" | head -n1 | awk '{print $1}')
            echo "[+] Found authorized device: $DEVICE_ID"
            break
        elif echo "$DEVICES" | grep -q "unauthorized$"; then
            echo "[!] Device unauthorized. PLEASE UNLOCK YOUR PHONE AND ALLOW USB DEBUGGING."
            sleep 3
        else
            echo "[-] No devices detected. Please connect your OnePlus 7T via USB."
            sleep 5
        fi
    fi
done

# Verify root
echo "[*] Verifying root access on phone..."
if ! adb shell su -c id &>/dev/null; then
    echo "[-] Error: Device is not rooted, or root access was not granted to shell."
    echo "    Please open Magisk app and grant superuser permission to shell."
    exit 1
fi
echo "[+] Root access verified."

# Get Termux user ID
echo "[*] Getting Termux UID..."
TERMUX_UID=$(adb shell stat -c %U /data/data/com.termux | tr -d '\r\n')
echo "[+] Termux UID detected: $TERMUX_UID"

# Install proot-distro on Termux
echo "[*] Installing 'proot-distro' inside Termux..."
adb shell "su $TERMUX_UID -c 'export PATH=/data/data/com.termux/files/usr/bin:\$PATH; export LD_PRELOAD=/data/data/com.termux/files/usr/lib/libtermux-exec.so; pkg update -y && pkg install proot-distro -y'"

# Bootstrap Ubuntu inside Termux
echo "[*] Bootstrapping Ubuntu filesystem inside Termux (this will take a couple of minutes)..."
if adb shell "su -c '[ -d /data/data/com.termux/files/usr/var/lib/proot-distro/containers/ubuntu/rootfs ]'"; then
    echo "[+] Ubuntu is already installed."
else
    adb shell "su $TERMUX_UID -c 'export PATH=/data/data/com.termux/files/usr/bin:\$PATH; export LD_PRELOAD=/data/data/com.termux/files/usr/lib/libtermux-exec.so; proot-distro install ubuntu'"
fi

# Push the chroot mount & run script to the phone
echo "[*] Deploying scripts/chroot-ubuntu.sh to phone..."
adb push "${SCRIPT_DIR}/chroot-ubuntu.sh" "/data/local/tmp/chroot-ubuntu.sh"
# Move it to Termux home folder and make it executable
adb shell "su $TERMUX_UID -c 'mkdir -p /data/data/com.termux/files/home/scripts && cp /data/local/tmp/chroot-ubuntu.sh /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh && chmod +x /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh'"
adb shell "rm /data/local/tmp/chroot-ubuntu.sh"
echo "[+] Scripts deployed."

# Run initialization steps inside the chroot (e.g. set up group permission, install docker.io)
echo "[*] Initializing Ubuntu chroot packages (updating apt and installing docker.io)..."
# We enter chroot and run apt update / apt install
# We must run it as root inside the chroot
adb shell "su -c 'sh /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh apt-get update -o Acquire::ForceIPv4=true'"
adb shell "su -c 'sh /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh apt-get install -y -o Acquire::ForceIPv4=true docker.io'"
echo "[+] Docker Engine installed inside Ubuntu chroot."

# Setup boot-time persistence using Termux:Boot
echo "[*] Configuring auto-start persistent script..."
adb shell "su $TERMUX_UID -c 'mkdir -p /data/data/com.termux/files/home/.termux/boot'"
adb push "${SCRIPT_DIR}/start-chroot.sh" "/data/local/tmp/start-chroot"
adb shell "su $TERMUX_UID -c 'cp /data/local/tmp/start-chroot /data/data/com.termux/files/home/.termux/boot/start-chroot && chmod +x /data/data/com.termux/files/home/.termux/boot/start-chroot'"
adb shell "rm /data/local/tmp/start-chroot"
echo "[+] Boot-time auto-start script configured."

echo "===================================================="
echo "         Ubuntu Chroot & Docker Setup Complete!      "
echo "===================================================="
echo "To enter your Ubuntu environment:"
echo "  1. SSH into Termux: ssh localhost -p $PORT"
echo "  2. Run the chroot script as root: sudo ~/scripts/chroot-ubuntu.sh"
echo ""
echo "Inside Ubuntu, you can run standard Docker commands:"
echo "  docker run --rm hello-world"
echo "===================================================="
