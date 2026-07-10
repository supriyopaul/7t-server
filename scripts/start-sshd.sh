#!/usr/bin/env bash
# Termux Boot Script
# Location on phone: ~/.termux/boot/start-sshd
# This runs automatically on device boot via Termux:Boot app.

termux-wake-lock
sshd
