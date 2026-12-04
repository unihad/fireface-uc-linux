#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Installs snd-usb-audio with the Fireface UC quirk permanently via DKMS: it is rebuilt
# automatically on every kernel update (7.0.x) and replaces the system module. With
# Secure Boot on it is signed with your own MOK (kernel/mok/) or, without one, with the
# enrolled DKMS key in /var/lib/shim-signed/mok/. Run again after code changes.
set -euo pipefail
cd "$(dirname "$0")/.."
. kernel/secure-boot.sh
NAME=snd-usb-audio-fireface
SRC=kernel/linux-7.0.14/sound/usb
KEYDIR=/var/lib/shim-signed/mok   # Ubuntu's default location of the DKMS signing key
SB=no; secure_boot_on && SB=yes

[ -f "$SRC/card.c" ] || { echo "$SRC is missing - run kernel/setup.sh first"; exit 1; }

# Missing tools: install them with apt-get (Debian/Ubuntu), otherwise name them and stop
PKGS=(); MISSING=()
need() { command -v "$1" >/dev/null || { PKGS+=("$2"); MISSING+=("$3"); }; }
need git git "git"
need dkms dkms "dkms"
need make build-essential "make and gcc (build tools)"
[ "$SB" = no ] || need mokutil mokutil "mokutil"
[ -d "/lib/modules/$(uname -r)/build" ] ||
    { PKGS+=("linux-headers-$(uname -r)"); MISSING+=("kernel headers for $(uname -r)"); }
if [ ${#PKGS[@]} -gt 0 ]; then
    if command -v apt-get >/dev/null; then
        sudo apt-get install -y "${PKGS[@]}"
    else
        echo "Missing - please install with your package manager:"
        printf '  - %s\n' "${MISSING[@]}"
        exit 1
    fi
fi

if [ "$SB" = yes ]; then
    if [ -f kernel/mok/MOK.priv ]; then
        MOK_STATE=$(mokutil --test-key kernel/mok/MOK.der 2>&1 || true)
        [[ "$MOK_STATE" == *"already enrolled"* ]] ||
            { echo "kernel/mok/MOK.der is not enrolled as a MOK (see README)"; exit 1; }
    elif sudo test -f "$KEYDIR/MOK.priv" && sudo test -f "$KEYDIR/MOK.der"; then
        # No own key: use the DKMS key that is already there (e.g. Ubuntu made it for
        # another DKMS module), if it is enrolled
        MOK_STATE=$(sudo mokutil --test-key "$KEYDIR/MOK.der" 2>&1 || true)
        [[ "$MOK_STATE" == *"already enrolled"* ]] ||
            { echo "$KEYDIR/MOK.der is not enrolled as a MOK yet (see README)"; exit 1; }
        echo "Using the enrolled DKMS key in $KEYDIR."
    else
        echo "Secure Boot is on, but there is no signing key: kernel/mok/MOK.priv is missing" \
             "and $KEYDIR holds no key (see README)"
        exit 1
    fi
else
    echo "Secure Boot is off - the module is not signed with your MOK."
fi

# Version from the commit; ".dirty" if the sources differ from the committed patch
PATCH=kernel/0001-ALSA-usb-audio-Add-quirk-for-RME-Fireface-UC.patch
VER="0.$(git log -1 --format=%cd --date=format:%Y%m%d).$(git rev-parse --short HEAD)"
if ! git diff --quiet HEAD -- "$PATCH" kernel/build/Kbuild dkms/ ||
   ! cmp -s <(git -C kernel/linux-7.0.14 diff) "$PATCH"; then
    VER="$VER.dirty"
fi

if [ "$SB" = yes ]; then
    # Put the key in place for DKMS; on Ubuntu, without it, DKMS creates a new, unenrolled one
    if [ -f kernel/mok/MOK.priv ] && ! sudo cmp -s kernel/mok/MOK.der "$KEYDIR/MOK.der"; then
        if sudo test -e "$KEYDIR/MOK.der"; then
            echo "$KEYDIR already holds a different key - nothing was overwritten."
            echo "If that key is enrolled, use it: move kernel/mok/ away and run again (see README)."
            exit 1
        fi
        sudo install -D -m 600 kernel/mok/MOK.priv "$KEYDIR/MOK.priv"
        sudo install -D -m 644 kernel/mok/MOK.der "$KEYDIR/MOK.der"
    fi
    sudo install -D -m 644 /dev/stdin /etc/dkms/framework.conf.d/fireface-uc.conf <<EOF
mok_signing_key=$KEYDIR/MOK.priv
mok_certificate=$KEYDIR/MOK.der
EOF
fi

# Remove previous versions
for old in $(dkms status "$NAME" 2>/dev/null | sed -n "s|^$NAME/\([^,:]*\).*|\1|p" | sort -u); do
    sudo dkms remove "$NAME/$old" --all
done
sudo rm -rf /usr/src/"$NAME"-*

DEST=/usr/src/$NAME-$VER
sudo install -d "$DEST"
sudo install -m 644 "$SRC"/*.c "$SRC"/*.h kernel/build/Kbuild "$DEST"/
sed "s/@VERSION@/$VER/" dkms/dkms.conf | sudo install -m 644 /dev/stdin "$DEST/dkms.conf"

sudo dkms add "$NAME/$VER"
sudo dkms build "$NAME/$VER"
sudo dkms install "$NAME/$VER"

KO=$(modinfo -n snd-usb-audio)
echo "--- Installed: $NAME/$VER"
echo "modprobe now loads: $KO"
echo "Signed by:          $(modinfo -F signer snd-usb-audio)"
[[ "$KO" == */updates/dkms/* ]] || echo "WARNING: modprobe does not find the DKMS module yet"
echo "Active after the next reboot (or right now with kernel/restore.sh)."
