# Fixes that come before the first public release

- **Status:** accepted (with the approval of the PR)
- **Date:** 2026-12-04, draft Claude Code

## Context

Before the first public release (see
[2026-12-04-public-release.md](2026-12-04-public-release.md)) the repo
was checked from the view of an outside user: what breaks or gets in
the way on another machine with another Fireface UC? Twelve candidates
came out of `TODO.md`, `notes/init-sequenz.md`, the kernel patch and
the scripts:

| # | Candidate | Device test |
|---|---|---|
| K1 | PipeWire config points to node names that contain the serial number of one device (`pipewire/make-conf.py`, `SERIAL`); on any other UC the named ports stay silent | yes |
| K2 | The card ID comes from the USB product name "Fireface UC Mac (<serial>)", so it differs per device; README examples and test tools depend on it | yes |
| K3 | MIDI port names are cut off; most likely caused by the long name of K2 | yes |
| K4 | README and `TODO.md` still say playback has 19 channels; the patch has 18 since 2026-10-17 | no |
| K5 | `dkms/install.sh` always needs an enrolled MOK, even with Secure Boot off, and assumes Ubuntu (`apt-get`, key path, fixed `CC`) | no |
| K6 | The input control "PAD" is a reference level switch (−11.5 dB), not a real pad; renaming it later breaks saved scenes of users | short |
| K7 | DKMS builds only for kernel 7.0.x and replaces all of `snd-usb-audio` | per series |
| K8 | Reference level (register 0x17, bits 6–11) has no control yet | yes |
| K9 | Digital output levels (register 0x1a, wIndex 12–21) are untested | yes |
| K10 | 176.4 kHz is blocked; the device misplaces the end of each packet | yes |
| K11 | Mic gain below 10 dB: the device reports 0, the driver clamps to 10 | yes |
| K12 | checkpatch findings in the patch (long lines, macro argument reuse) | short |

## Decision

1. **Fix before the release:** K1, K2 together with K3, K5 and K6.
   Without K1, K2 and K5 the driver does not work or does not install
   for most outside users; K6 is cheap now and breaks saved scenes later.
2. **K4** is fixed as part of the English README for the public state.
3. **K7 and K10** are documented as known limits in the README; no
   code change before the release.
4. **K8, K9, K11 and K12** wait until after the release. They stay in
   `TODO.md`.

## Consequences

- The release waits for K1, K2/K3, K5 and K6 and for the device test
  of the installation from the public state.
- K1 and K2 change names that saved scenes of `bin/uc-mix` and the
  PipeWire config use; both fixes have to keep the user's own setup
  working (new names in the config, old scenes still load or are
  migrated).
- The README gets a "Known limits" section with at least K7 and K10.
