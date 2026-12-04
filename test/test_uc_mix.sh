#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Test of bin/uc-mix without a device: a scene saved under another card ID
# (older driver builds put the serial number into it) still loads, and only
# its first line and the renamed controls ("Line 3/4 PAD Switch" is now
# "Line 3/4 +4dBu Switch") change. alsactl is replaced by a stub that, like
# alsactl, only accepts a state for the given card ID.
#
#   test/test_uc_mix.sh
set -euo pipefail

src="$(cd "$(dirname "$0")/.." && pwd)"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/bin" "$d/cfg/fireface-uc/szenen"
cat > "$d/bin/alsactl" <<'EOF'
#!/bin/sh
# alsactl -f FILE restore CARD
head -n 1 "$2" | grep -qx "state.$4 {" || { echo "No state is present for card $4" >&2; exit 1; }
EOF
chmod +x "$d/bin/alsactl"
scene="$d/cfg/fireface-uc/szenen/old.state"
ctl() { printf '\tcontrol.%s {\n\t\tiface MIXER\n\t\tname %s\n\t\tvalue %s\n\t}\n' "$@"; }
{
    echo 'state.Mac12345678 {'
    ctl 1 "'Line 3 Hi-Z Switch'" true
    ctl 2 "'Line 3 PAD Switch'" true
    ctl 3 "'Line 4 PAD Switch'" false
    echo '}'
} > "$scene"
body="$(
    ctl 1 "'Line 3 Hi-Z Switch'" true
    ctl 2 "'Line 3 +4dBu Switch'" true
    ctl 3 "'Line 4 +4dBu Switch'" false
    echo '}'
)"

ok=0
fail() { echo "FAIL: $*"; ok=1; }
load() {
    PATH="$d/bin:$PATH" XDG_CONFIG_HOME="$d/cfg" python3 -I -c '
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("uc_mix", sys.argv[1])
mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("uc_mix", loader))
loader.exec_module(mod)
sys.exit(0 if mod.load("old", sys.argv[2], quiet=True) else 1)
' "$src/bin/uc-mix" "$1"
}

load FirefaceUC || fail "old scene does not load"
[ "$(head -n 1 "$scene")" = "state.FirefaceUC {" ] || fail "card ID not adopted: $(head -n 1 "$scene")"
[ "$(tail -n +2 "$scene")" = "$body" ] || fail "scene body not as expected: $(tail -n +2 "$scene")"
load FirefaceUC || fail "migrated scene does not load again"
load FirefaceUC_1 || fail "scene does not load on a second UC"
[ -z "$(ls "$d/cfg/fireface-uc/szenen" | grep -v '^old.state$')" ] || fail "temporary file left behind"

[ "$ok" = 0 ] && echo "OK"
exit "$ok"
