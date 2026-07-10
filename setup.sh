#!/usr/bin/env bash

# Termux Linux Server Setup Script for Android
# This script automates the installation and configuration of Termux and SSH.

set -euo pipefail

WORKSPACE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load configuration from config.env if present
if [ -f "${WORKSPACE}/config.env" ]; then
    echo "[*] Loading configuration from config.env..."
    # shellcheck disable=SC1090
    source "${WORKSPACE}/config.env"
fi

# Apply config overrides or defaults
SSH_PUB_KEY="${SSH_PUB_KEY:-~/.ssh/id_rsa.pub}"
SSH_PUB_KEY="${SSH_PUB_KEY/#\~/$HOME}" # Expand ~ to home directory
PORT="${SSH_PORT:-8022}"
TERMUX_PKG="${TERMUX_PKG:-com.termux}"
APK_PATH="${WORKSPACE}/termux-app_v0.118.3_arm64.apk"

# Wrap adb tool to enforce target device targeting
adb() {
    if [ -n "${DEVICE_ID:-}" ]; then
        command adb -s "$DEVICE_ID" "$@"
    else
        command adb "$@"
    fi
}

echo "===================================================="
echo "      Android Linux Server Setup (Termux + SSH)     "
echo "===================================================="

# 1. Verify SSH public key exists
if [ ! -f "$SSH_PUB_KEY" ]; then
    echo "[-] Error: SSH public key not found at $SSH_PUB_KEY"
    echo "    Please generate one using 'ssh-keygen -t rsa -b 4096' and try again."
    exit 1
fi

# 2. Poll for authorized ADB device
echo "[*] Checking for connected Android devices via ADB..."
while true; do
    DEVICES=$(command adb devices | grep -v "List of devices")
    if [ -n "${ADB_DEVICE_ID:-}" ]; then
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
            echo "[-] No devices detected. Please connect your OnePlus 7T via USB with Developer Options -> USB Debugging enabled."
            sleep 5
        fi
    fi
done

# 3. Detect architecture
echo "[*] Detecting device architecture..."
ABI=$(adb shell getprop ro.product.cpu.abi | tr -d '\r')
echo "[+] Device ABI: $ABI"
if [[ "$ABI" != *"arm64-v8a"* ]]; then
    echo "[!] Warning: OnePlus 7T should be arm64-v8a, but detected $ABI. We will install the universal build if needed."
fi

# 4. Check if Termux is installed
echo "[*] Checking if Termux is installed on the phone..."
if adb shell pm list packages | grep -q "$TERMUX_PKG"; then
    echo "[+] Termux is already installed."
else
    echo "[*] Termux not found. Downloading stable v0.118.3..."
    # Download Termux APK if not present
    if [ ! -f "$APK_PATH" ]; then
        curl -L -o "$APK_PATH" "https://github.com/termux/termux-app/releases/download/v0.118.3/termux-app_v0.118.3%2Bgithub-debug_arm64-v8a.apk"
    fi
    echo "[*] Installing Termux APK via ADB (this may take a minute)..."
    adb install -r "$APK_PATH"
    echo "[+] Termux installed successfully."
fi

# 5. Launch Termux on the phone
echo "[*] Launching Termux app on your phone..."
adb shell am start -n com.termux/com.termux.app.TermuxActivity
echo "[*] Waiting 6 seconds for Termux to initialize..."
sleep 6

# 6. Setup SSH inside Termux
echo "[*] Attempting to configure SSH..."

# We try using run-as first (since it is a debug APK, it might allow direct shell injection)
RUN_AS_WORKS=false
if adb shell run-as com.termux id >/dev/null 2>&1; then
    RUN_AS_WORKS=true
fi

if [ "$RUN_AS_WORKS" = true ]; then
    echo "[+] ADB 'run-as' is supported. Performing fully automated setup..."
    
    # Create SSH directory inside Termux
    adb shell run-as com.termux mkdir -p /data/data/com.termux/files/home/.ssh
    adb shell run-as com.termux chmod 700 /data/data/com.termux/files/home/.ssh
    
    # Push the public key to temp and copy to Termux
    adb push "$SSH_PUB_KEY" /data/local/tmp/id_rsa.pub
    adb shell run-as com.termux cp /data/local/tmp/id_rsa.pub /data/data/com.termux/files/home/.ssh/authorized_keys
    adb shell run-as com.termux chmod 600 /data/data/com.termux/files/home/.ssh/authorized_keys
    adb shell rm /data/local/tmp/id_rsa.pub
    
    # Run package updates and install/start OpenSSH
    echo "[*] Installing OpenSSH in Termux (this might take a few moments)..."
    adb shell run-as com.termux /data/data/com.termux/files/usr/bin/bash -lic 'export PATH=/data/data/com.termux/files/usr/bin:$PATH; export LD_PRELOAD=/data/data/com.termux/files/usr/lib/libtermux-exec.so; pkg update -y && pkg install openssh -y && termux-wake-lock && sshd'
else
    echo "[-] ADB 'run-as' is not supported on this ROM. Using simulated typing fallback..."
    echo "[!] Keep your phone unlocked and the Termux screen open."
    
    # Setup reverse port forwarding to serve SSH key from Mac
    echo "[*] Setting up local HTTP server on Mac to transfer public SSH key..."
    adb reverse tcp:8000 tcp:8000
    
    # Start temporary HTTP server on Mac in the workspace serving the key
    TEMP_DIR=$(mktemp -d)
    cp "$SSH_PUB_KEY" "${TEMP_DIR}/id_rsa.pub"
    cd "$TEMP_DIR"
    python3 -m http.server 8000 > /dev/null 2>&1 &
    PY_SERVER_PID=$!
    cd "$WORKSPACE"
    
    # Helper function to type commands into Termux
    type_in_termux() {
        local text="$1"
        adb shell "input text '$text'"
        sleep 0.5
        adb shell input keyevent 66 # Enter key
        sleep 1.5
    }

    echo "[*] Sending setup commands to Termux screen..."
    # Update packages
    echo "[*] Updating package repositories..."
    type_in_termux "pkg update -y"
    sleep 8 # Wait for update to run
    
    # Install OpenSSH
    echo "[*] Installing OpenSSH package..."
    type_in_termux "pkg install openssh -y"
    sleep 12 # Wait for packages to download/install
    
    # Create ssh directory
    echo "[*] Setting up SSH directories..."
    type_in_termux "mkdir -p ~/.ssh"
    type_in_termux "chmod 700 ~/.ssh"
    
    # Pull the key from Mac python server
    echo "[*] Pulling SSH key from Mac..."
    type_in_termux "curl -s http://localhost:8000/id_rsa.pub -o ~/.ssh/authorized_keys"
    type_in_termux "chmod 600 ~/.ssh/authorized_keys"
    sleep 2
    
    # Lock CPU wake state and start ssh daemon
    echo "[*] Enabling Wake Lock and starting SSH daemon..."
    type_in_termux "termux-wake-lock"
    type_in_termux "sshd"
    sleep 2
    
    # Clean up HTTP server
    kill "$PY_SERVER_PID" || true
    rm -rf "$TEMP_DIR"
    adb reverse --remove tcp:8000 || true
fi

# 7. Setup persistent Port Forwarding
echo "[*] Setting up ADB port forwarding (Mac Port $PORT -> Termux Port 8022)..."
adb forward tcp:"$PORT" tcp:8022

# 8. Retrieve whoami from Termux to verify connection
echo "[*] Verifying SSH connection..."
sleep 2

# We try to connect using SSH
if ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o PasswordAuthentication=no -p "$PORT" localhost "whoami" > /dev/null 2>&1; then
    TERMUX_USER=$(ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o PasswordAuthentication=no -p "$PORT" localhost "whoami" | tr -d '\r\n')
    echo "[+] SUCCESS! Successfully connected to Termux server as user: '$TERMUX_USER'"
    echo "===================================================="
    echo "              SERVER IS READY TO USE!               "
    echo "===================================================="
    echo "To log into your phone server via USB:"
    echo "  ssh localhost -p 8022"
    echo ""
    echo "To keep it running after disconnecting USB (Wi-Fi):"
    echo "  1. Find your phone IP (run 'ifconfig' or check Wi-Fi settings)."
    echo "  2. Run: ssh $TERMUX_USER@<phone-ip> -p 8022"
    echo "===================================================="
else
    echo "[-] Verification failed. SSH connection could not be established."
    echo "    Check if Termux shows any errors on the phone screen."
fi
