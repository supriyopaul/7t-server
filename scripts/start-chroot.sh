#!/usr/bin/env bash
# Termux Boot script to wake lock, start SSH and mount the Ubuntu chroot.
# Location on phone: ~/.termux/boot/start-chroot

termux-wake-lock
if ! pgrep -x "sshd" >/dev/null; then
    sshd
fi

# Execute the chroot script as root to mount everything and start Docker
su -c "bash /data/data/com.termux/files/home/scripts/chroot-ubuntu.sh true"
