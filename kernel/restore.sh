#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Unloads the development build and loads the installed snd-usb-audio again (DKMS or system).
set -euo pipefail
cd "$(dirname "$0")"
REPO=$(cd .. && pwd)
. ./restart-units.sh
if [ -d /sys/module/snd_usb_audio ]; then sudo rmmod snd_usb_audio; fi
sudo modprobe snd-usb-audio
modinfo -n snd-usb-audio
cat /proc/asound/cards
