#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Restores the kernel source tree and the build directory (e.g. after a fresh clone).
# Then: ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
VER=v7.0.14   # base of the Ubuntu kernel 7.0.0-38 (cat /proc/version_signature)
SRC=linux-${VER#v}
if [ ! -d "$SRC" ]; then
    git -c advice.detachedHead=false clone -q --depth 1 --filter=blob:none --sparse --branch "$VER" \
        https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git "$SRC"
    git -C "$SRC" sparse-checkout set sound/usb
    git -C "$SRC" apply ../0001-ALSA-usb-audio-Add-quirk-for-RME-Fireface-UC.patch
fi
for f in "$SRC"/sound/usb/*.c "$SRC"/sound/usb/*.h; do ln -sf "../$f" build/; done
. ./secure-boot.sh
if secure_boot_on && [ ! -f mok/MOK.priv ]; then
    echo "Note: Secure Boot is on and kernel/mok/ is missing - create a key and enroll it with mokutil (see README)."
fi
