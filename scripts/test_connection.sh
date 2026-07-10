#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Load configuration from config.env if present
if [ -f "${WORKSPACE}/config.env" ]; then
    # shellcheck disable=SC1090
    source "${WORKSPACE}/config.env"
fi

# Apply config overrides or defaults
PORT="${SSH_PORT:-8022}"
TERMUX_USER="${TERMUX_USER:-}"
if [ -z "$TERMUX_USER" ]; then
    echo "[-] Error: TERMUX_USER is not defined."
    echo "    Please create/configure 'config.env' with your Termux username (obtained by running 'whoami' in Termux)."
    exit 1
fi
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
echo "          Phone Server Verification Suite           "
echo "===================================================="

# Check ADB
if ! command -v adb &>/dev/null; then
    echo "[-] FAIL: ADB tool is not installed on Mac."
    exit 1
fi
echo "[+] PASS: ADB tool is installed on Mac."

# Check devices
DEVICES=$(command adb devices | grep -v "List of devices")
if [ -n "${ADB_DEVICE_ID:-}" ]; then
    if echo "$DEVICES" | grep -q "^${ADB_DEVICE_ID}[[:space:]]\+device$"; then
        DEVICE_ID="${ADB_DEVICE_ID}"
        echo "[+] PASS: Connected to specified target device $DEVICE_ID"
    else
        echo "[-] FAIL: Target device ${ADB_DEVICE_ID} not found or unauthorized."
        exit 1
    fi
else
    if ! echo "$DEVICES" | grep -q "device$"; then
        echo "[-] FAIL: No connected ADB devices found."
        exit 1
    fi
    DEVICE_ID=$(echo "$DEVICES" | grep "device$" | head -n1 | awk '{print $1}')
    echo "[+] PASS: Connected to device $DEVICE_ID"
fi

# Check root status
echo "[*] Checking device root status..."
if adb shell su -c id &>/dev/null; then
    echo "[+] PASS: Device is ROOTED!"
else
    echo "[-] FAIL: Device is NOT rooted."
fi

# Check packages
echo "[*] Verifying installed packages on the phone..."
if adb shell pm list packages | grep -q "com.termux"; then
    echo "[+] PASS: Termux app is installed."
else
    echo "[-] FAIL: Termux app is NOT installed."
fi

if adb shell pm list packages | grep -q "com.termux.boot"; then
    echo "[+] PASS: Termux:Boot extension is installed."
else
    echo "[-] FAIL: Termux:Boot extension is NOT installed."
fi

# Check battery optimization
echo "[*] Checking battery optimization exclusion..."
if adb shell dumpsys deviceidle whitelist | grep -q "com.termux"; then
    echo "[+] PASS: Termux app is exempted from battery optimization."
else
    echo "[!] WARN: Termux app is NOT exempted from battery optimization."
fi
if adb shell dumpsys deviceidle whitelist | grep -q "com.termux.boot"; then
    echo "[+] PASS: Termux:Boot app is exempted from battery optimization."
else
    echo "[!] WARN: Termux:Boot app is NOT exempted from battery optimization."
fi

# Check Android 12 Phantom Process Killer settings
echo "[*] Checking Android 12 Phantom Process Killer settings..."
MONITOR_PHANTOM=$(adb shell settings get global settings_enable_monitor_phantom_procs | tr -d '\r\n')
MAX_PHANTOM=$(adb shell /system/bin/device_config get activity_manager max_phantom_processes | tr -d '\r\n')

if [ "$MONITOR_PHANTOM" = "false" ]; then
    echo "[+] PASS: Phantom process monitoring is disabled."
else
    echo "[!] WARN: Phantom process monitoring is NOT disabled (current: $MONITOR_PHANTOM)."
fi

if [ "$MAX_PHANTOM" = "2147483647" ]; then
    echo "[+] PASS: Max phantom processes limit is set to maximum."
else
    echo "[!] WARN: Max phantom processes limit is NOT set to maximum (current: $MAX_PHANTOM)."
fi

# Check IP
echo "[*] Checking Wi-Fi IP configuration..."
IP=$(adb shell ip addr show wlan0 | grep "inet " | awk '{print $2}' | cut -d/ -f1 || true)
if [ -n "$IP" ]; then
    echo "[+] PASS: Interface wlan0 has IP: $IP"
else
    echo "[!] WARN: Interface wlan0 has no IP configured."
fi

# Check SSH
echo "[*] Checking for running sshd process in Termux..."
if adb shell ps -A | grep -q "sshd"; then
    echo "[+] PASS: sshd daemon is currently running on the phone."
else
    echo "[!] WARN: sshd daemon is NOT running."
fi

# Test SSH connection
echo "[*] Verifying SSH connectivity via ADB port forward..."
adb forward tcp:"$PORT" tcp:8022
if ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o PasswordAuthentication=no -p "$PORT" "$TERMUX_USER@localhost" "whoami" &>/dev/null; then
    echo "[+] PASS: SSH connection established successfully!"
else
    echo "[-] FAIL: SSH connection could not be established."
fi
echo "===================================================="
echo "                   Tests Complete                   "
echo "===================================================="
