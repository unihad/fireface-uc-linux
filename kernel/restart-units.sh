# SPDX-License-Identifier: GPL-2.0-only
# Sourced by load-dev.sh and restore.sh: stop the user services that keep the sound
# devices open, and start them again on exit.
# Extra user units (e.g. a DAW that holds the ALSA sequencer open) can be listed in
# ~/.config/fireface-uc/restart-units, one per line; they are only restarted if they ran.
# uc-mix watch (fireface-uc-mix) keeps the control node open via alsactl monitor.
EXTRA_UNITS=()
UNITS_FILE=${XDG_CONFIG_HOME:-$HOME/.config}/fireface-uc/restart-units
if [ -f "$UNITS_FILE" ]; then
    while read -r u; do
        [ -n "$u" ] && [ "$(systemctl --user is-active "$u" 2>/dev/null)" = active ] && EXTRA_UNITS+=("$u")
    done < <(grep -v '^\s*#' "$UNITS_FILE")
fi
[ ${#EXTRA_UNITS[@]} -eq 0 ] || systemctl --user stop "${EXTRA_UNITS[@]}"
systemctl --user stop fireface-uc-mix pipewire.socket pipewire-pulse.socket pipewire pipewire-pulse wireplumber
restart_units() {
    systemctl --user start pipewire.socket pipewire-pulse.socket pipewire pipewire-pulse wireplumber fireface-uc-mix
    sleep 3
    [ ${#EXTRA_UNITS[@]} -eq 0 ] || systemctl --user start "${EXTRA_UNITS[@]}"
    "$REPO/bin/pw-rt-check" || true
}
trap restart_units EXIT
