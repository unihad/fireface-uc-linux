#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Replaces the system snd-usb-audio with the development build (until the next reboot).
# Other USB audio devices are gone for a moment; PipeWire is restarted.
set -euo pipefail
cd "$(dirname "$0")"
REPO=$(cd .. && pwd)
. ./secure-boot.sh
KO=build/snd-usb-audio.ko
[ -f "$KO" ] || { echo "Module not built - run ./build.sh first"; exit 1; }
if secure_boot_on; then
    [[ "$(modinfo -F signer "$KO")" == *"Fireface UC"* ]] || { echo "Module not signed - run ./build.sh first"; exit 1; }
fi

. ./restart-units.sh

if [ -d /sys/module/snd_usb_audio ]; then
    sleep 1
    if [ "$(cat /sys/module/snd_usb_audio/refcnt)" != 0 ]; then
        echo "snd-usb-audio is still in use. Processes with open sound devices:"
        for p in /proc/[0-9]*; do
            devs=$(ls -l "$p/fd" 2>/dev/null | grep -o '/dev/snd/[A-Za-z0-9]*' | sort -u | tr '\n' ' ') || true
            [ -n "$devs" ] && echo "  PID ${p#/proc/} ($(cat "$p/comm" 2>/dev/null)): $devs"
        done
        echo "Please quit these programs and run the script again."
        exit 1
    fi
    sudo modprobe -r snd-usb-audio
fi
# insmod does not load dependencies - modprobe -r may have unloaded them too
for dep in $(modinfo -F depends "$KO" | tr , ' '); do sudo modprobe "$dep"; done
if ! sudo insmod "$KO"; then
    echo "insmod failed - loading the system module again"
    sudo modprobe snd-usb-audio
    sudo dmesg | grep -i -E 'snd|audio|symbol|module|2a39' | tail -n 10
    exit 1
fi
sleep 1
echo "--- Kernel log:"
sudo dmesg | grep -i -E 'snd|audio|fireface|2a39|3fc6|usb [0-9]-' | tail -n 20
echo "--- Sound cards:"
cat /proc/asound/cards
