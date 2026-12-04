# TODO

Open work on the driver. Protocol details and measurements: [notes/init-sequenz.md](notes/init-sequenz.md).

## Next

1. [ ] **Upstream** – deferred until the driver has had more real-world use; needs its own
       decision. Steps: clean up the patch (checkpatch `--strict` on 2026-10-17: 0 errors,
       2× line > 100 characters, 2× macro argument `alt` used more than once, 4× CamelCase
       only for USB descriptor fields = ok; checkpatch.pl is missing in the sparse checkout →
       `git show HEAD:scripts/checkpatch.pl`), check the kernel's rules on AI disclosure,
       send to linux-sound.
2. [ ] **+81-frame jump** with the PipeWire ALSA plugin (see notes, "Latency via PipeWire").
3. [ ] **UCM profile** for the 18 channels.
4. [ ] **Reference levels** from register 0x17 bits 6–11 (line in/out, phones: low/high gain,
       +4 dBu, −10 dBV) as controls.

## Smaller items

- [ ] Fix 176.4 kHz (currently blocked): test packet variants via libusb, see notes "High rates".
- [x] MIDI port names were cut off (product name with serial number + " Port", without 1/2).
      Fixed with the fixed card name "Fireface UC" (ID `FirefaceUC`), 2026-12-04.
- [x] "PAD" acts like a reference-level switch (−11.5 dB): renamed to "Line 3/4 +4dBu Switch"
      like the line 3/4 sensitivity of the Babyface Pro ("-10dBV"/"+4dBu"); `uc-mix`
      renames it in old scenes, 2026-12-04.
- [ ] Digital output levels (0x1a wIndex 12–21) are untested.
- [ ] Test a fwupd restart while streaming (needs sudo); for live use
      `sudo systemctl disable --now fwupd-refresh.timer`.
- [ ] The knob in mic gain mode reports 0 below 10 dB (control minimum is 10) – what the
      device does then is open; the driver clamps to 10.

## Testing on the device

- The default matrix routes PCM 1/2 to line out 1/2 **and** to the phones. Test tones on
  PCM 1/2 or 7/8 end up in the headphones – use ADAT (PCM 11–18) with a TOSLINK loopback or
  lower the phones first.
- Before switching 48 V on, take the mic out of the phones mix (loud click).
- A DAW should run at the same rate as PipeWire, otherwise PipeWire resamples all the time.
- After restarting PipeWire/WirePlumber run `bin/pw-rt-check` (real-time priority of the
  audio thread).

## Open protocol questions

- Meaning of request 0x20 and of the responses to 0x11 (`01 1e ff 01`) / 0x19.
- Bits 16–31 of the 4-byte header of capture packets (bits 5–15 = device counter, solved).
- Function of interface 3 (bulk `0x88`/`0x09`, only returns the serial number).
- Windows mode (other PID, bulk instead of iso) – probably not needed.

## Done

- [x] Protocol from the agfline captures: init sequence, sample rate encoding, register 0x10
- [x] Userspace streaming via libusb (`test/uc_test.py`), sound heard
- [x] Frame counter in playback slot 0 is required (without it: no sound)
- [x] Kernel quirk: playback and capture 18 channels at every rate; the counter slot is
      filled inside the driver
- [x] Capture packets are planar (channel by channel) → reordered in the driver, confirmed
      with a guitar
- [x] Secure Boot: own MOK enrolled
- [x] PipeWire: named outputs/inputs, left/right confirmed
- [x] PipeWire loopbacks survive a PipeWire start without the UC (`node.linger`) and connect
      on plug-in
- [x] Input controls line 3/4 (gain, Hi-Z, +4dBu, formerly PAD) measured and confirmed via cable loopback
- [x] Permanent install via DKMS (`dkms/install.sh`, kernel 7.0.x only)
- [x] Output level controls (0x1a) for line out 1–6 and phones, measured; resync by setting
      them again
- [x] MIDI: both ports confirmed via cable loopback (note, SysEx up to 2 KB), ports separate
- [x] Latency measured (`test/latency.c`) and reduced: OUT counter = device counter from the
      IN header + 32 → fixed 227 frames (4.73 ms) signal path at 48 kHz, before 271 or
      206–275 per start; pass-through 6.7 ms (32×3) / 7.4 ms (64×2)
- [x] Robustness: 10 min at 64×2 without xrun; unplug/replug during playback (card/MIDI/
      PipeWire back after ~8 s, playback continues); suspend/resume; sample rate changes
      48/44.1/32 kHz (18×, latency constant per rate). xruns in the first 30-min run came
      from fwupd-refresh.
- [x] Hardware monitoring: full TotalMix matrix (648 crosspoints + 18 faders) as ALSA
      controls, measured on the device
- [x] Read back the knob on the device: interface 4 (bulk IN `0x8b`) reports every step, the
      driver follows gain 1–4, line out 1–6 and phones (pairs L/R) and notifies ALSA
- [x] Scenes: `bin/uc-mix` (save/load/list/status) + user service `fireface-uc-mix`, which
      saves every change as `_zuletzt` and loads it when the UC appears; confirmed after
      reboot and unplug/replug (restore ~10 s after plug-in)
- [x] High rates: alt 2 (64/88.2/96 kHz, 14 channels on the wire) and alt 3 (128/192 kHz,
      12 channels on the wire), measured via cable loopback; latency fixed: 96 kHz 4.24 ms,
      192 kHz 3.63 ms. 176.4 kHz blocked (device plays choppy)
- [x] Level meters: 648-byte meter set on `0x85` decoded (54 × power + 54 × peak), controls
      `Level Meter Peak` / `Level Meter RMS`, checked on the device
- [x] Clock source / sync status as controls (`Sync Source`, `Optical Output Format`,
      `Current Sync Source/Rate`, `SPDIF/Optical/Word Clock Sync/Rate`), checked via TOSLINK
      loopback
- [x] 48 V with a condenser mic on input 1: no hum or DC offset
