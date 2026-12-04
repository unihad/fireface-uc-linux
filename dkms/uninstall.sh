#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Removes the DKMS module; afterwards modprobe loads the system snd-usb-audio again.
# The key and /etc/dkms/framework.conf.d/fireface-uc.conf stay (for other DKMS modules).
set -euo pipefail
NAME=snd-usb-audio-fireface
for v in $(dkms status "$NAME" 2>/dev/null | sed -n "s|^$NAME/\([^,:]*\).*|\1|p" | sort -u); do
    sudo dkms remove "$NAME/$v" --all
done
sudo rm -rf /usr/src/"$NAME"-*
echo "modprobe now loads: $(modinfo -n snd-usb-audio) (active after reboot or kernel/restore.sh)"
