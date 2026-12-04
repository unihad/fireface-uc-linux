# Fireface UC (Mac mode) – init sequence and registers

Source: `vendor/agfline-RME-Fireface-UC-Drivers/cap/pluginit_full.pcapng` (macOS driver v2.20,
firmware 118), cross-checked with `asm/FirefaceUSB/hwInitHardware.c`. Analyzed with
`tools/usbmon_pcapng.py`.

## Device IDs

| Source | VID:PID | Note |
|---|---|---|
| agfline capture (2018) | `0424:3fc6` | SMSC vendor ID, older firmware |
| own device | `2a39:3fc6` | RME vendor ID, firmware 127 (`03 01 7f 00`) |

The quirk must cover **both** IDs. The descriptor structure is identical in both cases
(5 interfaces, same endpoints and packet sizes).

## Interfaces

| IF | Endpoints | Function |
|---|---|---|
| 0 | iso OUT `0x01`, iso IN `0x82`; Alt 1/2/3 | Audio (Alt 1 = 1×, Alt 2 = 2×, Alt 3 = 4× speed) |
| 1 | bulk IN `0x85` | Status/levels (macOS reads it after init) |
| 2 | bulk OUT `0x07`, bulk IN `0x86` | Standard USB MIDI, 2 ports |
| 3 | bulk IN `0x88`, bulk OUT `0x09` | unknown; **not** used by the UC path in `hwInitHardware` |
| 4 | bulk IN `0x8b` | unknown; macOS starts an 8-byte read |

## Init sequence (in this order)

All vendor requests: `bmRequestType = 0x40` (OUT) or `0xc0` (IN), `wLength = 0` for OUT.

| # | Request | wValue | wIndex | Meaning |
|---|---|---|---|---|
| 1 | `SET_INTERFACE` | 1 | 0 | IF 0 to Alt 1 (standard request) |
| 2 | IN `0x1c` | 0 | 0 | Read firmware version, 4 bytes (`03 01 76 00`, `0x76` = 118) |
| 3 | OUT `0x16` × 36 | 1 | i and i+0x20, i = 0…17 | Enable channels (18 inputs `0x00–0x11`, 18 playback `0x20–0x31`), always alternating |
| 4 | OUT `0x10` | `0x0800` | `0xb800` | Register write with mask (see below) |
| 5 | OUT `0x20` | 1 | 0 | unknown, end of `hwInitHardware` |
| 6 | OUT `0x1b` | divider | fraction/family | Sample rate (see below) |
| 7 | OUT `0x10` | `0x0010` | `0x0030` | Rate family (see below) |
| 8 | OUT `0x1a` × 22 | `0x0a`/`0x00`/`0x2e` | 0…0x15 | Gain/LED defaults (`hwWriteLedAndPga`) |
| 9 | OUT `0x1a` × 20 | | | stored user values |
| 10 | OUT `0x12` × ~670 | | | TotalMix matrix/volumes |
| 11 | OUT `0x15` × 18 | 0 | 0…0x11 | Loopback off |
| 12 | OUT `0x17` × 6 | 0 | 1…4 | 48 V / +4dBu / Hi-Z |

Steps 1–7 are the minimum for the audio stream. **Confirmed on the device (2026-10-14,
firmware 127):** steps 1–7 + unmute are enough; a sine on playback 1/2 is audible without
matrix init (step 10).

During operation: macOS polls IN `0x19` about every 20 ms (status, response usually `04 00 00 00`)
and IN `0x11` and IN `0x10` (`hwGetRate`) about every 2 s.

## Register `0x10` (control register)

- **Read:** IN `0x10`, 4 bytes, little endian. In the capture `0x00004e11`.
- **Write:** OUT `0x10` with `wValue` = new bits, `wIndex` = mask of the affected bits.
  Confirmed by the read-back value: bit 11 set, bits 12/13/15 cleared (init step 4),
  bits 4–5 = `01` (44.1 kHz, step 7).
- **Bits 4–5:** rate family, `00` = 32 kHz, `01` = 44.1 kHz, `10` = 48 kHz.

## Sample rate (`0x1b`)

```
teiler   = 1 600 000 000 / basisrate          # teiler = divider; basisrate = rate brought down to 1× speed
wValue   = floor(teiler) & 0xffff
wIndex   = (floor(frac(teiler) * 256) << 8) | familie   # familie (family): 0 = 32k, 1 = 44.1k, 2 = 48k
```

Examples from the captures:

| Rate | wValue | wIndex | Check |
|---|---|---|---|
| 44100 | `0x8db9` (36281) | `0x2d01` | 1.6e9 / 44100 = 36281.18; 0.18 × 256 ≈ `0x2d` |
| 48000 | `0x8235` (33333) | `0x5502` | 33333.33; 0.33 × 256 ≈ `0x55` |
| 32000 | `0xc350` (50000) | `0x0000` | exact |
| 44056 | `0x8ddd` (36317) | `0x6a01` | 36317.41; 0.41 × 256 ≈ `0x6a` |
| 50000 | `0x7d00` (32000) | `0x0002` | exact |

88.2 and 176.4 kHz send the same values as 44.1 kHz. Double/quad speed is apparently selected via
the alt setting of IF 0 (192 kHz capture: `SET_INTERFACE` Alt 3). In the
88.2/176.4 captures the `SET_INTERFACE` is missing – the stream was probably already running.
Odd rates (44056, 46080 …) correspond to the varipitch function.

## Starting/stopping the stream

- Start: `0x1b` + `0x10` (sample rate), then OUT `0x14` wValue=`0xffff` wIndex=`0xc000` (unmute),
  then start IN and OUT iso transfers at the same time. No new `SET_INTERFACE`.
- Stop: OUT `0x13` wValue=`0xffff` wIndex=`0xc000` (mute), end the transfers.

**Measured 2026-10-16** (cable Line Out 3 → input 3, ALSA direct, PipeWire locked out via `pw-reserve`,
mute/unmute via `test/uc_raw.py` while the stream runs):
- `0x13` hard-mutes the outputs: a sine on output 3 drops from −23 to −105 dBFS
  (within one 100 ms block), `0x14` brings it back immediately. Acts on the output, so
  probably also on the hardware monitoring of the matrix (not measured separately).
- Start/stop of playback (6× `aplay` 0.4 s silence, PCM opened/closed each time) while
  recording runs: **no click** on Line Out 3 – no 10 ms peak above the noise
  (median −96.5 dBFS).
- Conclusion: do not copy the macOS behavior (muted without stream) – it would gain nothing on the
  line outputs and would switch off hardware monitoring as soon as PipeWire closes the
  device when idle. The DC jump from 2026-10-15 was on the
  headphone output (Y cable); not yet re-measured there.

## Iso packet format (Alt 1, 44.1/48 kHz) – confirmed on the device

One packet per microframe (125 µs), 8 packets per URB. All samples 32-bit float LE, 18 channels
(8 analog, 8 ADAT, 2 S/PDIF).

**OUT (ep `0x01`):** `n` frames of 76 bytes each = 1 dword + 18 channels, no packet header.
The first dword of frame 0 is a frame counter (+n per packet, macOS: modulo 8192, so
probably just the driver's ring buffer position), 0 in the other frames. At 44.1 kHz
5 and 6 frames alternate (packets 380/456 bytes).

**IN (ep `0x82`):** 4-byte header + `n` × 18 samples, **per channel (planar)**: first all `n`
samples of channel 1, then channel 2 etc. (confirmed with electric guitar on input 1, 2026-10-14). Header bits 0–4 = `n`
(correct in 21015 of 21016 packets), **bits 5–15 = device sample counter (mod 2048)**:
increases from packet to packet by exactly `n` (18388 of 18389 packets in
`cap/play/play_music_pb_1-2_out_1-2.pcapng`). Bits 16–31 unknown (bits 28–31 increase by 1 per ms).

**Counter in OUT slot 0 (macOS):** = device counter from the last received IN URB + fixed
offset; in the capture mostly 542 frames (586 = 542 + 44 if the next IN URB had already arrived),
compared mod 2048. So the host itself chooses how far ahead of the playback position it writes
→ this is the lever for playback latency. Our driver so far simply counts from 0. Packets with only the header (n = 0)
occur.

**Clock:** Implicit feedback works: OUT packets with the same frame count as the
received IN packets. The device delivers exactly 44 100 frames/s.

At most 7 frames per packet with Alt 1 (OUT 532 = 7 × 76, IN 508 = 4 + 7 × 72).

## High rates (Alt 2/3, measured 2026-10-16)

Double/quad speed run via Alt 2 or 3 of IF 0 with fewer ADAT channels (S/MUX), otherwise
same format as Alt 1 (counter in OUT slot 0, IN with 4-byte header and planar). The registers
`0x1b`/`0x10` get the rate brought down to 1× (88.2/176.4 → 44.1; 96/192 → 48), like macOS.

| Alt | Rates | Channels OUT/IN | Max. packet OUT / IN |
|---|---|---|---|
| 1 | 32/44.1/48 kHz | 18 (+ counter) / 18 | 532 / 508 |
| 2 | 64/88.2/96 kHz | 14 (+ counter) / 14 | 780 / 732 |
| 3 | 128/176.4/192 kHz | 12 (+ counter) / 12 | 2 × 652 / 2 × 604 (high bandwidth) |

- Analog 1–8 come first as with Alt 1 (phones = PCM 7/8, input 3/4 = capture index 2/3,
  confirmed). Position and order of the S/PDIF/ADAT channels at Alt 2/3 unchecked (nothing connected).
- **IN header at 176.4 kHz** (via diagnostic printk): bits 0–4 = n (22, every ~20 packets 23), bits
  5–15 = device counter, increases by exactly n. **Bits 16–31 look like a phase accumulator:**
  +0x0220 per 22-frame packet, jumps back at the 23-frame packet; at 192 kHz almost constant (`0x1099`).
- **Cable loopback** (phones → input 3/4, sine 440 Hz −20 dBFS on PCM 7/8): 32, 44.1, 48,
  64, 88.2, 96, 128, 192 kHz clean (−29.2 dBFS, 440.0 Hz, no dropouts in 5 ms blocks,
  time axis exact per sine/cosine test).
- **176.4 kHz is broken** (therefore blocked in the driver): per sine/cosine test (L = sin,
  R = cos, period 4096 frames → source time of each sample from atan2) the device outputs in each
  22-frame packet ~13 frames correctly, ~5 frames from 128 frames (2 blocks) earlier and ~4–5
  frames of silence. No channel crosstalk. Our counter was exact (never a correction),
  registers like macOS. More likely a problem on the playback side (ringing of the converter filters
  at the jumps). Unresolved: in the macOS captures there is no iso data at 4×.
  Idea for later: test packet variants via libusb (e.g. a different 22/23 split).
- **Latency** (roundtrip phones → input 3, `test/latency.c`, 3 starts each, fixed):
  48 kHz 227 frames (4.73 ms), 96 kHz 407 (4.24 ms), 128 kHz 457 (3.57 ms), 192 kHz 697
  (3.63 ms). `RME_UC_OUT_AHEAD` = 32 is enough at all rates (otherwise ±64 per start).

## Input controls (`0x1a`, `0x17`)

- **Gain:** OUT `0x1a`, `wValue` = gain, `wIndex` = input (0/1 = Mic 1/2, 2/3 = Line 3/4).
  Mic: value = dB (10–65). Line 3/4: value = half dB (0–36 = 0 … +18 dB).
- **Switches:** OUT `0x17`, `wValue` = new bits, `wIndex` = mask.
  `0x01`/`0x02` = 48 V Mic 1/2, `0x20`/`0x10` = Hi-Z Line 3/4, `0x08`/`0x04` = +4dBu Line 3/4
  (ALSA `Line 3/4 +4dBu Switch`; called PAD until 2026-12-04, see below).
- The device does not report the values back; the driver caches them.

**Measured on the device (2026-10-15)**, 1 kHz sine −20 dBFS from output 3 via cable to
input 3 or 4, baseline −20.5 dBFS, both inputs identical:

| Setting | Change |
|---|---|
| Hi-Z on | +10.0 dB |
| +4dBu on | −11.5 dB (≈ +4 dBu ↔ −10 dBV, a reference level, not a real pad) |
| Hi-Z + +4dBu | −1.5 dB |
| Gain 12 / 24 / 36 | +6.0 / +11.9 / +17.6 dB |

No crosstalk: controls of input 3 do not change input 4 and vice versa. +4dBu on an
open input raises the noise by ~25 dB and only decays after ~1 s. Mic gain is only
confirmed via the noise (+20 dB), 48 V untested.

**Name (2026-12-04):** the switch was called "PAD". It is a reference level switch, so it is
now `Line 3/4 +4dBu Switch`, after the line 3/4 sensitivity of the Babyface Pro upstream
(`mixer_quirks.c`, "Line-IN3 Sens.", values "-10dBV"/"+4dBu"). The reference levels of
register `0x17` bits 6–11 (TODO.md) can use the same words. `bin/uc-mix` renames the
control in old scenes when it loads them.

## Output levels (`0x1a`, wIndex 4–21)

OUT `0x1a`, `wIndex` = 4 + output (0–5 = Line Out 1–6, 6/7 = headphones, 8–17 probably
S/PDIF/ADAT, untested), `wValue` = attenuation: `0x00` = +6 dB, `0x06` = 0 dB (power-on value),
1 dB per step down to `0x3a` = −52 dB, below that coarser (`0x3b` −53.3, `0x3c` −54.6,
`0x3d` −56.2, `0x3e` −58.0), `0x3f` = mute. Measured on the device (2026-10-15, output 3 via
cable to input 4); other wIndex values do not affect output 3.

At init, macOS first writes `0x2e` (−40 dB) to all outputs, then the stored
TotalMix values (in the capture `0x06` = 0 dB, headphones `0x27` = −33 dB).

**Observed once, not reproducible (2026-10-15):** headphones left was at ~−26 dB
while the driver cached 0 dB; the next write corrected it. Before that: Y cable on the
headphone output re-plugged, several stream starts/stops, mute→0 dB changes. Countermeasure:
the driver also sends unchanged values, so `amixer cset` always syncs (confirmed:
set to `0x20` via libusb → same level as in the observation, −26 dB → `amixer cset 57`
restores 0 dB).

**TotalMix matrix confirmed on the device (2026-10-15):** level 18 bit linear, `0x8000` = 0 dB,
`wValue` = level >> 2, `wIndex` bits 14–15 = level & 3 (macOS init: `wValue 0x2000` = 0 dB).
Input 4 → headphones L: 0 dB / −6 dB / −10 dB exact; fader `0x3e6` acts on top of that.
Driver controls: `<Output> from <Input|PCM n> Playback Volume` (648) and
`<Output> Mix Playback Volume` (18 faders), 0.5 dB steps −65…+6 dB, 0 = mute.

Separately: TotalMix matrix and output faders via OUT `0x12`, address
`output·36 + type·18 + channel` (type 0 = input, 1 = playback) or `0x3e0 + output` for
the fader, `wIndex = (level & 3) << 14 | address` (from `CCardIOUC::SetGain`; agfline's
simplified formula with 13/11 is wrong). Without matrix init the power-on state applies
(playback n → output n, 0 dB) – **and additionally playback 1/2 → headphones 7/8**
(measured 2026-10-15: sound on `fireface_uc.out_12` appears on the headphone output as loud as
one on `out_78`). So for tests on the headphones, do not let anything else play on 1/2.

## Latency (measured 2026-10-15, `test/latency.c`, 48 kHz, Alt 1)

Headphones left via cable to input 3, ALSA direct (PipeWire locked out via `pw-reserve`),
playback and capture started together via `snd_pcm_link`.

- **Signal path output → input: 271 frames = 5.65 ms, fixed** – independent of period size
  (32–256) and period count (2–4), spread 0. Includes converters (estimated ~40 frames) and
  USB/driver queue (~230 frames ≈ 4.8 ms).
- **Pass-through in an app** (input → software → output) = playback buffer + 271:
  32×3 → 367 frames (7.6 ms), 64×2 → 399 (8.3 ms), 128×2 → 527 (11.0 ms).
- Smallest stable buffer: 32×3 or 64×2. 16×2, 32×2 and 48×2 run into xruns immediately,
  even with SCHED_FIFO (USB transfers in 1 ms blocks of 48 frames).
- **Long run 30 min, 64×2, SCHED_FIFO (2026-10-15):** 19 xruns in two bursts (18:51:00 16×,
  19:14:46–58 3×), otherwise error-free. Both times = `fwupd-refresh.timer`; at the first one
  `fwupd.service` restarted (device coldplug). `fwupdmgr get-devices` and
  `fwupdmgr refresh --force` with the daemon running cause **no** xruns; restart of the
  daemon still untested (needs sudo). For live use: disable fwupd-refresh.timer.
- **Latency is not fixed:** after each xrun restart (drop/prepare/start without reopening)
  it was different: 271 → 206 → 235 → 265 → 244 frames. Freshly opened always 271. Cause:
  counter in slot 0 starts at 0 instead of at device counter + offset → the position depends on
  start timing. For DAWs (latency compensation for overdubs) a real bug.
- **Cause and fix (2026-10-15):** the device sorts the OUT samples into 64-frame blocks based on the
  counter in slot 0. Measurement with a test control: latency = base + (counter − device counter)
  mod 64; if the value is too tight, everything lands one block (64 frames) later. The driver now sets
  the counter like macOS: device counter at the **start** of the corresponding IN URB + 32
  (`RME_UC_OUT_AHEAD`). Stable from ~24 (with 1 ms URBs from ~19, with 0.5 ms URBs (period 32) only
  from ~24, below that randomly ±64 per start); relative to the URB end it is *not* constant.
- **Result:** roundtrip signal path **227 frames (4.73 ms) at 48 kHz, 228 (5.17 ms) at 44.1 kHz,
  231 (7.22 ms) at 32 kHz**,
  identical at 32×3, 64×2, 128×2 and over 6 starts each; constant on forced restarts
  (once a 1.2 s section with 215, not reproduced). Before: 271 or 206–275 per start.
  Pass-through: 32×3 → 323 frames (6.7 ms), 64×2 → 355 (7.4 ms).
- **Long run with counter sync:** 10 min 64×2: 0 xruns, 1199 measurements all 227
  (fwupd-refresh ran meanwhile, without effect). 60 s sine directly via ALSA (aplay/arecord,
  headphones → input 3/4): worst 0.1 s block −46 dB residual error, so click-free.

## Latency via PipeWire (measured 2026-10-16, `test/latency.c` via the PipeWire ALSA plugin)

Same path as a JUCE-based DAW (JUCE → ALSA → PipeWire): `-d pipewire:NODE=fireface_uc.out_78 -D
pipewire:NODE=fireface_uc.in_3`, headphones via cable to input 3. The two streams cannot
be linked; what is measured is the pass-through (input → app → output) = pre-roll + measured value.

- **Cause of most of it:** without a rule, each UC node (multichannel-output/-input) is its
  own driver → PipeWire buffers between "two devices" (~400–650 frames extra, xruns with
  2 periods). Fix `pipewire/51-fireface-uc-sync.conf`: shared `node.group` + `clock.name`.
- **`api.alsa.auto-link = true` (snd_pcm_link by PipeWire) breaks playback:** 424 instead of
  440 Hz, ~17 000 errors/s at the driver (pw-top ERR). Only `node.group` without `clock.name`: 437.9 Hz.

| Quantum | App buffer | without rule | with rule |
|---|---|---|---|
| 32 | 32×2 | xrun | 8.2 ms (long run 60 s: 4 xruns) |
| 32 | 32×3 | 11.0 ms | 9.5 ms |
| 64 | 64×2 | xrun | 11.3 ms (long run 60 s: 0 xruns, once +81 frames after start) |
| 64 | 64×3 | 17.7 ms | 12.7 ms |
| 128 | 128×2 | xrun | 17.7 ms |
| Default | 256×2 | 38 ms | 26.7 ms |
| Default | 512×4 (as in the DAW) | 81 ms | 69 ms |

With the rule, PipeWire adds about 3 quanta on the device (227 frames) + app buffer. For comparison, directly
via ALSA (`hw:`): 6.7 ms (32×3) / 7.4 ms (64×2).

### Via JACK (pipewire-jack, `test/jack_latency.c`, measured 2026-10-16)

One JACK client, impulse and search in the same callback (like a DAW with a JACK backend), started with
`PIPEWIRE_QUANTUM=<q>/48000 pw-jack`. No pre-roll of the ALSA plugin → saves exactly its
2 periods compared to the ALSA plugin. Loopback nodes and direct raw channels equally fast.

| Quantum | Pass-through | Stability |
|---|---|---|
| 128 | 12.5 ms | – |
| 64 | **8.65 ms (415 frames), fixed** | 60 s idle and 30 s full load (16 cores): 0 xruns |
| 32 | 7.47 ms | full load: 2 xruns in 30 s |

**PipeWire without realtime:** the daemon thread `data-loop.0` ran with `SCHED_OTHER` after the restart at 19:40
(`restore.sh`) → ~30 xruns/s at load 38. After `systemctl --user restart
pipewire` `SCHED_RR 20` (rtkit). Guess: rtkit burst limit, because the scripts restart the whole
stack in quick succession (not proven). `mod.rt: could not set nice-level to -11`
appears at every start (LimitNICE=0), but is not the cause. `bin/pw-rt-check` checks this,
restore.sh/load-dev.sh call it at the end.

## Rotary knob and level meters (measured 2026-10-16)

Headphones via cable to input 3/4, sine on PCM 7/8, level measured via `pw-record`,
interfaces 1/3/4 read along via libusb (they are not bound to any driver).

- **Rotary knob on the device** sets the headphone level in the device itself, 1 dB per detent, and
  stays there. The driver learns nothing about it: its control keeps showing the old value, and every
  restore (plug-in, `uc-mix`, the DAW) overwrites the knob position. Observed: device
  was ~30 dB below the driver value, `amixer cset` with the same value reset it
  (this was also the "unexplained" case from 2026-10-15).
- **Interface 4, bulk IN `0x8b` = event channel:** exactly one 4-byte packet per detent, e.g.
  `8f 36 87 0a`. Byte 2 bits 0–5 = new headphone attenuation in `0x1a` units
  (`0x06` = 0 dB, `0x07` = −1 dB …), bit 7 set; byte 3 = `0x0a` (probably target =
  headphones); bytes 0–1 change without pattern (timestamp?). On open, an
  old event `91 3b 81 04` came once (byte 3 = `0x04`, different target?). Mic gain mode of the knob
  not yet examined.
- **Knob modes** (turning selects, pressing confirms): L.1/L.3/L.5, PH, SP, A.1–A.7 (output pairs,
  byte 3 = `0x1a` `wIndex` of the left channel, byte 2 with bit 7), i1–i4 (gains, byte 3 = 0–3,
  byte 2 without bit 7, value as when writing: mic in dB, below 10 dB comes `0x00`). Without
  pressing, the knob only scrolls; after power-on it controls the headphones.
  Measured: PH `86 87 86 85`, L.1 `82 83 82 81`, i1 `00 0a 0b`.
- **Driver (2026-10-16):** reads `0x8b` via `mixer->urb` (bulk URB), discards events until
  the start values are written (the device holds old events), then updates gain 1–4
  and Line Out 1–6/headphones (both sides of the pair) and calls `snd_ctl_notify`.
- **`0x19`** (macOS every 20 ms): byte 1 bit 0 blinks once per second; byte 1 was first
  at `0x8a`/`0x89` and changed once to `0xfa`/`0xf9` (bits 4–6, cause unclear) – no knob position. `0x10`/`0x11` do not change when turning.
- **Interface 1, bulk IN `0x85` = level meters** (decoded 2026-10-17, see own section).
- **Interface 3, bulk IN `0x88`:** always delivers the same 256-byte block with the serial number
  (`… 3x 3x 3x 3x 3x 3x 3x 3x` = "<serial>", ASCII digits of the serial number), unchanged when turning.
- Stream start/stop does not click on the headphones either (ALSA direct and via PipeWire with
  wake-up from idle).

## Level meters (interface 1, bulk IN `0x85`, measured 2026-10-17)

- One measurement set = **648 bytes in two 324-byte transfers** (each transfer ends with a short
  packet). macOS always submits two reads at the same time, about every 20 ms; in 2690 pairs from
  two captures the first half always came first. If you read continuously, the
  device delivers ~10 000 sets/s.
- Layout: 54 × 64-bit power (LE), then 54 × 32-bit peak (LE), channel order
  **input 1–18, playback 1–18, output 1–18** (input 1/2 mic, 3–8 line, 9/10 S/PDIF,
  11–18 ADAT; output 7/8 = headphones). First half = power 0–39 + lower 4 bytes of 40,
  second = rest of 40, power 41–53 (bytes 4–107), peaks from byte 108.
- **Peak**: 24 bit << 8 (lowest byte always 0 → this is how you recognize the second half),
  0x7fffff = 0 dBFS, is **held until it is read** (5 ms bursts every 500 ms with
  polling every 100 ms: each burst exactly once at full level).
- **Power**: mean square of the 32-bit samples, **2^63 = full scale**, so
  RMS dBFS = 10·log10(v / 2^63) (sine 0 dBFS → −3.01, −40 → −43.01; −6/−20 dB → factor
  25.07). Smoothed in the device, falls ~25 dB/s (τ ≈ 170 ms), independent of the polling rate.
- Confirmed: playback/output 3–8 via sine (exact), input 1–4 via gain noise.
  Output meters are **before** the analog output volume, input meters after the gain.
  Input 5–18 and output 9–18 only by pattern.
- Driver (2026-10-17): controls `Level Meter Peak` / `Level Meter RMS` (54 values each, linear
  0…0x7fffff, RMS = sqrt(v >> 17)), each read fetches a fresh pair (5 ms cache shared by both
  controls); if it starts with a peak half, it is shifted by one transfer.
  A deliberately single-read packet (libusb) gave no wrong values.
  Tool: `test/uc_meters.py`.

## Clock, sync status, ADAT/S/PDIF optical (measured 2026-10-17, TOSLINK loopback)

TOSLINK cable from the optical output into the optical input of the same UC.

- **Register `0x10`** (mask `0x46cf` in the macOS capture): bits 0–2 = clock selection, 1 internal,
  2 S/PDIF coaxial, 4 optical, 6 word clock (`set_clock_source-*.pcapng`); bit 10 = optical
  output S/PDIF instead of ADAT (`set_optical_*.pcapng`); bits 9 and 14 always set there.
  Read after power-on: `0x4a26` → clock bits **6 (word clock preferred)**, i.e. the device
  follows any input it finds (AutoSync). With the loopback it clocked itself to its own
  ADAT signal and ran at **31 558 frames/s instead of 48 000** (10 s pw-record against the clock), everything
  through the UC a fifth too low. `0x10` to clock bits 1 → 47 8xx frames/s (rest = pw-record
  startup). So the driver sets the clock to internal at load time (control `Sync Source`).
- **Status `0x11`** (IN, 4 bytes LE) = layout of the Fireface UCX (`sound/firewire/fireface/
  ff-protocol-latter.c`): bits 0–2 lock S/PDIF/optical/word clock, 4–6 sync, 8 "optical = ADAT",
  9–11 actual clock (7 internal, 1 S/PDIF, 2 optical, 3 word clock), 12–15/16–19/20–23
  detected rate S/PDIF/optical/word clock, 24–27 actual rate (codes 0=32k, 1=44.1k, 2=48k,
  4=64k, 5=88.2k, 6=96k, 8=128k, 9=176.4k, 10=192k, 0xf = none). Cable plugged `0x02f2ff22`,
  unplugged `0x02f0ff00` (rate field then 0 → driver reports 0 without lock). At 96 kHz the
  field reports 48 kHz (base rate?) – unchecked, because the UC never ran at 96 kHz via PipeWire (see below).
- **ADAT loopback bit-exact:** PCM 1/2 → matrix → ADAT 1/2 → cable → In 11/12 with exactly
  −20.0/−6.0 dBFS peak, −23.0/−9.0 RMS. In AutoSync state a pattern with −18.1 dBFS peak (= bit 20)
  appeared at times on In 12–18; no longer seen with internal clock.
- **Optical S/PDIF (bit 10):** the optical output then carries **ADAT 1/2** (Out 11/12), not
  the S/PDIF outputs 9/10 (those go only coaxial); optical S/PDIF arrives on In 11/12. Only 2
  channels: a signal on ADAT 3 does not arrive in S/PDIF mode, but does in ADAT mode.
- `Sync Source` = Optical with loopback: clock loop, rate falls to 32 kHz, lock is lost.
- Driver controls on the device (2026-10-17): unplug cable → `Optical Sync` No Lock, `Optical Rate` 0;
  plug in → Lock, after ~1.2 s Sync; `Current Sync Source`/`Current Rate` stay Internal/48000.
- **PipeWire:** `out_spdif` pointed to AUX17/18 (= ADAT 7/8) – corrected to AUX9/10, ADAT nodes
  added (`pipewire/make-conf.py`). PipeWire creates the UC node with fixed 19/18 channels;
  96 kHz (14 channels) and 192 kHz (12) do not fit that → the UC stays at 48 kHz and PipeWire
  resamples (`/proc/asound/…/stream0`: altset 1, 48000 Hz with `clock.force-rate 96000`, also
  after suspend and with extended `clock.allowed-rates`).

## Fixed 18 channels at every rate (2026-10-17)

- The driver offers playback and capture with **18 channels** at all altsets
  (`audioformat.wire_channels` = channels on the wire: playback 19/15/13 incl. counter slot,
  capture 18/14/12). The counter slot is invisible to programs; ADAT channels missing at 2×/4×
  are discarded on playback and come as silence on capture.
- This lets PipeWire switch the UC: `clock.force-rate 96000` → altset 2, 96 000 Hz,
  `Current Rate` 96000 (before, the device stayed at 48 kHz and PipeWire resampled).
  `clock.allowed-rates` does **not** need to be extended for this (with an extended list the
  graph followed Spotify to 44.1 kHz when idle).
- Measured: ALSA direct 96 kHz (aplay/arecord) 1000.0 Hz clean; `test/rate_switch.c` via the
  ADAT loopback 48→96→48 kHz on the same handles and with reopening: each phase 1499/1499
  periods clean, level bit-exact; `latency.c` 48 kHz ADAT 64×2 (SCHED_FIFO) 30 s: 0 xruns,
  0 latency changes, roundtrip **152 frames = 3.17 ms** (digital, without converters); 96 kHz
  256×2: 407 frames fixed. 96 kHz with 64×2 hangs (equals 32×2 at 48 kHz, was never stable).
- **Symptom "96 kHz scrambled"** after a rate change via PipeWire came from the DAW (a DAW over JACK):
  `PIPEWIRE_QUANTUM=64/48000` forces block **and rate** for the JACK client. With
  `PIPEWIRE_LATENCY=64/48000` + `PIPEWIRE_RATE=1/48000` (only requests) the change during
  operation is clean (96 frames per period). The DAW then reports block 1024 at start (idle
  quantum at open), but runs with quantum 64 (pw-top).
- "Jumps in the PipeWire path" (up to hundreds in 20 s) were a **measurement error**: pw-play/
  pw-record run without realtime (SCHED_OTHER) and lose data themselves under load. With
  `chrt -f 60` before both: loopback↔loopback, loopback↔raw, raw↔raw 20 s each **0 jumps**, even
  at load ~15 (analysis without the last second – artifacts appear when pw-record
  exits). So always start measurement tools for PipeWire with chrt.
- A JUCE/Tracktion-based DAW over JACK (test instance, output ADAT 1/2, 1 kHz clip, RT recording): occasional real
  dropouts of ~235 frames (≈ 5 ms silence), under load (load ~7) about 1 per minute, also in the middle
  of the run; without load (other measurement runs paused via SIGSTOP) 1 in 100 s, and that one shortly after
  recording start (graph change due to the new node?). Independent of PIPEWIRE_LATENCY vs.
  PIPEWIRE_QUANTUM vs. node.force-quantum. **Cause:** Tracktion's node player workers (15 with
  16 CPUs) want SCHED_RR 99, fail at RLIMIT_RTPRIO 95 and run without realtime; the
  FIFO 83 callback waits for them under load. With `chrt -f 10` on the workers: 0 dropouts in
  100 s under 16 load processes; with FIFO 80 a 37 ms stall (spinning workers starve
  the PipeWire daemon, RR 20). Fixed in the DAW (patch + TRACKTION_RT_PRIORITY=10).

## Open points

- Meaning of `0x20`, the `0x11` response (`01 1e ff 01`) and the `0x19` response.
- Bits 16–31 of the IN packet header (phase accumulator?, see high rates).
- 176.4 kHz: why the device places the rear part of each OUT packet wrongly.
- Function of IF 3.
