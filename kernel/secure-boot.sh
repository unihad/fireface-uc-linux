# shellcheck shell=bash
# SPDX-License-Identifier: GPL-2.0-only
# Sourced by kernel/build.sh, kernel/load-dev.sh and dkms/install.sh.
# secure_boot_on: exit 0 if Secure Boot is on. Only then the module has to be signed
# with an enrolled MOK. Uses mokutil, else the EFI variable; no EFI = off.
secure_boot_on() {
    if command -v mokutil >/dev/null; then
        [[ "$(mokutil --sb-state 2>&1 || true)" == *"SecureBoot enabled"* ]]
        return
    fi
    local var=/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c
    [ -r "$var" ] && [ "$(od -An -tu1 -j4 -N1 "$var" | tr -d ' ')" = 1 ]
}
