#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Test of dkms/install.sh and kernel/build.sh without a device and without root: sudo,
# dkms, mokutil, modinfo, make and apt-get are stubs that only log. Checks: Secure Boot
# on needs an enrolled MOK and installs the key for DKMS; without kernel/mok/ it uses an
# enrolled DKMS key that is already there; Secure Boot off needs no key;
# missing tools are installed with apt-get, without apt-get they are named;
# kernel/build.sh signs only with Secure Boot on and does not set a fixed CC.
#
#   test/test_install.sh
set -euo pipefail

src="$(cd "$(dirname "$0")/.." && pwd)"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT

# Copy of the repo with a fake kernel tree
r="$d/repo"
mkdir -p "$r/kernel/build" "$r/kernel/linux-7.0.14/sound/usb"
cp -r "$src/dkms" "$r/"
cp "$src"/kernel/*.sh "$src"/kernel/*.patch "$r/kernel/"
cp "$src/kernel/build/Kbuild" "$src/kernel/build/Makefile" "$r/kernel/build/"
touch "$r/kernel/linux-7.0.14/sound/usb/card.c" "$r/kernel/linux-7.0.14/sound/usb/card.h"
for g in "$r" "$r/kernel/linux-7.0.14"; do
    git -C "$g" init -q -b main
    git -C "$g" -c user.email=test@example.invalid -c user.name=test add -A
    git -C "$g" -c user.email=test@example.invalid -c user.name=test commit -q -m one
done

# PATH: stubs plus a few real tools, so that dkms and apt-get can be left out
sys="$d/sys"; stubs="$d/stubs"
mkdir -p "$sys" "$stubs"
for t in bash cat cmp dirname git grep od rm sed sort tr; do ln -s "$(command -v "$t")" "$sys/$t"; done
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$stubs/$1"; chmod +x "$stubs/$1"; }
# sudo: log only; the key at the DKMS location exists only with DKMS_KEY=yes and always
# differs from kernel/mok/; keep the file of "install /dev/stdin"; mokutil is run
stub sudo 'echo "sudo $*" >> "$LOG"
case "$1" in
cmp) exit 1 ;; test) [ "$DKMS_KEY" = yes ]; exit ;; mokutil) shift; exec mokutil "$@" ;;
install) [[ " $* " == *" /dev/stdin "* ]] && cat >> "$LOG" ;;
esac
exit 0'
stub mokutil 'case "$1" in
--sb-state) echo "SecureBoot $SB_STATE" ;;
--test-key) [ "$ENROLLED" = yes ] && echo "$2 is already enrolled" || echo "$2 is not enrolled" ;;
esac'
stub dkms 'echo "dkms $*" >> "$LOG"'
stub apt-get 'echo "apt-get $*" >> "$LOG"'
stub make 'echo "make $*" >> "$LOG"'
stub uname 'echo 0.0-test'
stub nproc 'echo 2'
stub modinfo 'case "$2" in
srcversion) echo ABC ;; signer) echo "Fireface UC snd-usb-audio module signing" ;;
*) echo /lib/modules/0.0-test/updates/dkms/snd-usb-audio.ko.zst ;;
esac'

ok=0
fail() { echo "FAIL: $*"; ok=1; }
# run NAME SB ENROLLED KEY(yes/no) LEFT_OUT... -> exit code in $rc, output in $out, log in $log
run() {
    local name=$1 sb=$2 enrolled=$3 key=$4; shift 4
    rm -rf "${r:?}/kernel/mok" "${d:?}/bin"
    if [ "$key" = yes ]; then mkdir -p "$r/kernel/mok"; touch "$r/kernel/mok/MOK.priv" "$r/kernel/mok/MOK.der"; fi
    mkdir -p "$d/bin"; cp "$stubs"/* "$d/bin/"
    for t in "$@"; do rm "$d/bin/$t"; done
    log="$d/$name.log"; : > "$log"
    rc=0
    out=$(cd "$r" && LOG="$log" SB_STATE="$sb" ENROLLED="$enrolled" DKMS_KEY="${DKMS_KEY:-no}" PATH="$d/bin:$sys" \
        bash "$script" 2>&1) || rc=$?
}

script=dkms/install.sh

run sb-on enabled yes yes
[ "$rc" = 0 ] || fail "sb-on: exit $rc: $out"
grep -q 'install -D -m 600 kernel/mok/MOK.priv /var/lib/shim-signed/mok/MOK.priv' "$log" || fail "sb-on: key not installed"
grep -qx 'mok_signing_key=/var/lib/shim-signed/mok/MOK.priv' "$log" || fail "sb-on: framework.conf missing"
grep -q '^sudo dkms install snd-usb-audio-fireface/' "$log" || fail "sb-on: no dkms install"
grep -qx 'sudo apt-get install -y linux-headers-0.0-test' "$log" || fail "sb-on: apt-get: $(grep apt-get "$log")"

run sb-on-no-key enabled yes no
[ "$rc" = 1 ] || fail "sb-on-no-key: exit $rc"
[[ "$out" == *"MOK.priv is missing"* ]] || fail "sb-on-no-key: output: $out"
! grep -q 'dkms add' "$log" || fail "sb-on-no-key: dkms called"

DKMS_KEY=yes run sb-on-dkms-key enabled yes no
[ "$rc" = 0 ] || fail "sb-on-dkms-key: exit $rc: $out"
[[ "$out" == *"Using the enrolled DKMS key"* ]] || fail "sb-on-dkms-key: output: $out"
! grep -q 'install -D -m 600' "$log" || fail "sb-on-dkms-key: key overwritten"
grep -qx 'mok_signing_key=/var/lib/shim-signed/mok/MOK.priv' "$log" || fail "sb-on-dkms-key: framework.conf missing"
grep -q '^sudo dkms install snd-usb-audio-fireface/' "$log" || fail "sb-on-dkms-key: no dkms install"

DKMS_KEY=yes run sb-on-dkms-key-not-enrolled enabled no no
[ "$rc" = 1 ] || fail "sb-on-dkms-key-not-enrolled: exit $rc"
[[ "$out" == *"/var/lib/shim-signed/mok/MOK.der is not enrolled"* ]] || fail "sb-on-dkms-key-not-enrolled: output: $out"
! grep -q 'dkms add' "$log" || fail "sb-on-dkms-key-not-enrolled: dkms called"

DKMS_KEY=yes run sb-on-other-dkms-key enabled yes yes
[ "$rc" = 1 ] || fail "sb-on-other-dkms-key: exit $rc"
[[ "$out" == *"different key"* && "$out" == *"move kernel/mok/ away"* ]] || fail "sb-on-other-dkms-key: output: $out"
! grep -q 'install -D -m 600' "$log" || fail "sb-on-other-dkms-key: key overwritten"
! grep -q 'dkms add' "$log" || fail "sb-on-other-dkms-key: dkms called"

run sb-on-not-enrolled enabled no yes
[ "$rc" = 1 ] || fail "sb-on-not-enrolled: exit $rc"
[[ "$out" == *"not enrolled"* ]] || fail "sb-on-not-enrolled: output: $out"

run sb-off disabled no no
[ "$rc" = 0 ] || fail "sb-off: exit $rc: $out"
[[ "$out" == *"Secure Boot is off"* ]] || fail "sb-off: no note: $out"
! grep -q -i 'mok' "$log" || fail "sb-off: key or framework.conf touched"
grep -q '^sudo dkms install snd-usb-audio-fireface/' "$log" || fail "sb-off: no dkms install"

run no-apt disabled no no dkms apt-get
[ "$rc" = 1 ] || fail "no-apt: exit $rc"
[[ "$out" == *"  - dkms"* && "$out" == *"kernel headers for 0.0-test"* ]] || fail "no-apt: output: $out"
[[ "$out" != *"mokutil"* ]] || fail "no-apt: mokutil asked for with Secure Boot off"
[ ! -s "$log" ] || fail "no-apt: something ran: $(cat "$log")"

run apt disabled no no dkms
[ "$rc" = 0 ] || fail "apt: exit $rc: $out"
grep -qx 'sudo apt-get install -y dkms linux-headers-0.0-test' "$log" || fail "apt: $(grep apt-get "$log")"

script=kernel/build.sh

run build-sb-off disabled no no
[ "$rc" = 0 ] || fail "build-sb-off: exit $rc: $out"
[[ "$out" == *"not signed"* ]] || fail "build-sb-off: output: $out"
grep -qx 'make -C build -j2' "$log" || fail "build-sb-off: make call: $(cat "$log")"

run build-sb-on-no-key enabled yes no
[ "$rc" = 1 ] || fail "build-sb-on-no-key: exit $rc"
[[ "$out" == *"MOK.priv is missing"* ]] || fail "build-sb-on-no-key: output: $out"
[ ! -s "$log" ] || fail "build-sb-on-no-key: make ran"

[ "$ok" = 0 ] && echo "OK: test_install"
exit "$ok"
