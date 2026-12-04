#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Builds snd-usb-audio with the Fireface UC quirk. With Secure Boot on it is signed
# with your own MOK.
set -euo pipefail
cd "$(dirname "$0")"
. ./secure-boot.sh
KDIR=/lib/modules/$(uname -r)/build
SB=no; secure_boot_on && SB=yes
[ "$SB" = no ] || [ -f mok/MOK.priv ] ||
    { echo "Secure Boot is on, but kernel/mok/MOK.priv is missing (see README)"; exit 1; }
# Same compiler as the kernel (e.g. x86_64-linux-gnu-gcc on Ubuntu) if it is installed,
# otherwise the default compiler
CC_ARG=()
KCC=$(sed -n 's/^CONFIG_CC_VERSION_TEXT="\{0,1\}\([^ "]*\).*/\1/p' "$KDIR/include/config/auto.conf" 2>/dev/null || true)
if [ -n "$KCC" ] && command -v "$KCC" >/dev/null; then CC_ARG=("CC=$KCC"); fi
if ! make -C build "${CC_ARG[@]}" -j"$(nproc)" > build/build.log 2>&1; then
    grep -E 'error|Error' build/build.log
    echo "BUILD FAILED - module was not signed (log: build/build.log)"
    exit 1
fi
grep -E 'warning:' build/build.log | grep -v -E 'pahole|compiler differs' || true
if [ "$SB" = yes ]; then
    "$KDIR/scripts/sign-file" sha512 mok/MOK.priv mok/MOK.der build/snd-usb-audio.ko
    echo "Built and signed: $(modinfo -F signer build/snd-usb-audio.ko), srcversion $(modinfo -F srcversion build/snd-usb-audio.ko)"
else
    echo "Built, not signed (Secure Boot is off): srcversion $(modinfo -F srcversion build/snd-usb-audio.ko)"
fi
