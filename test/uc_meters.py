#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Read along the level meters of the Fireface UC (interface 1, bulk IN 0x85; for exploration only).

    uc_meters.py watch [THRESHOLD_DB]  # channels above the threshold (default −60 dBFS) live
    uc_meters.py dump FILE [N]         # N packets (default 200) raw to FILE (324 bytes each)

One measurement set is 648 bytes in two 324-byte packets (hypothesis, see notes): 54 × 64-bit RMS
(18 inputs, 18 playback, 18 outputs), followed by 54 × 32-bit peaks (24 bit << 8). The
second packet can be recognised by all peak words (bytes 108–323) starting with 0x00.
Runs alongside the kernel driver, because interface 1 is not bound to any driver.
"""
import math
import struct
import sys
import time

import usb1

IDS = [(0x2A39, 0x3FC6), (0x0424, 0x3FC6)]
EP = 0x85
SIZE = 324
N = 54
GROUPS = ("In", "PCM", "Out")


def open_uc(ctx):
    h = next((h for vid, pid in IDS
              if (h := ctx.openByVendorIDAndProductID(vid, pid))), None)
    if not h:
        sys.exit("Fireface UC not found")
    h.claimInterface(1)
    return h


def peak_like(p):
    """Number of words in bytes 108–323 whose lowest byte is not 0."""
    return sum(1 for i in range(108, SIZE, 4) if p[i])


def records(h):
    """Yields (rms[54], peak[54]) per complete measurement set."""
    prev = None
    while True:
        p = h.bulkRead(EP, 1024, timeout=1000)
        if len(p) != SIZE:
            prev = None
            continue
        # first packet: peak area has RMS bytes or input 1 is noisy (RMS 0 ≠ 0)
        if prev is not None and peak_like(p) == 0 and (peak_like(prev) or any(prev[:8])):
            rec = bytes(prev) + bytes(p)
            yield (struct.unpack(f"<{N}Q", rec[:N * 8]),
                   [w >> 8 for w in struct.unpack(f"<{N}I", rec[N * 8:])])
            prev = None
        else:
            prev = p


def name(i):
    return f"{GROUPS[i // 18]}{i % 18 + 1}"


def db(v, full):
    return 20 * math.log10(v / full) if v > 0 else -math.inf


def watch(h, thresh):
    # peaks only cover the time since the last read → maximum over the display interval
    last, top, cnt = time.monotonic(), [0] * N, 0
    for rms, peak in records(h):
        top = [max(a, b) for a, b in zip(top, peak)]
        cnt += 1
        now = time.monotonic()
        if now - last < 0.25:
            continue
        hits = [f"{name(i)}:{db(top[i], 0x7FFFFF):.1f}/{rms[i]:#x}"
                for i in range(N) if db(top[i], 0x7FFFFF) > thresh]
        print(f"[{cnt / (now - last):.0f}/s]", " ".join(hits) or "-", flush=True)
        last, top, cnt = now, [0] * N, 0


def dump(h, path, n):
    with open(path, "wb") as f:
        got = 0
        while got < n:
            p = h.bulkRead(EP, 1024, timeout=1000)
            if len(p) == SIZE:
                f.write(p)
                got += 1


def main():
    args = sys.argv[1:]
    if not args or args[0] not in ("watch", "dump"):
        sys.exit(__doc__)
    with usb1.USBContext() as ctx:
        h = open_uc(ctx)
        try:
            if args[0] == "watch":
                watch(h, float(args[1]) if len(args) > 1 else -60.0)
            else:
                dump(h, args[1], int(args[2]) if len(args) > 2 else 200)
        except KeyboardInterrupt:
            pass
        finally:
            h.releaseInterface(1)
            h.close()


if __name__ == "__main__":
    main()
