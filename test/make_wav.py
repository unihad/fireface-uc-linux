#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Creates an 18-channel float WAV for the kernel driver (channel n-1 = output n).
Usage: make_wav.py FILE.wav [--rate 44100] [--seconds 5] [--amp 0.05] [--freq 440] [--out 1,2]
"""
import argparse
import math
import struct

ap = argparse.ArgumentParser()
ap.add_argument("path")
ap.add_argument("--rate", type=int, default=44100)
ap.add_argument("--seconds", type=float, default=5)
ap.add_argument("--amp", type=float, default=0.05)
ap.add_argument("--freq", type=float, default=440)
ap.add_argument("--out", default="1,2", help="outputs 1..18 (comma-separated)")
a = ap.parse_args()

ch = 18
outs = [int(x) for x in a.out.split(",")]
n = int(a.rate * a.seconds)
frame = bytearray(ch * 4)
data = bytearray()
for i in range(n):
    s = a.amp * math.sin(2 * math.pi * a.freq * i / a.rate)
    for o in outs:
        struct.pack_into("<f", frame, (o - 1) * 4, s)
    data += frame
# WAVE_FORMAT_EXTENSIBLE with IEEE float subformat
sub = b"\x03\x00\x00\x00\x00\x00\x10\x00\x80\x00\x00\xaa\x00\x38\x9b\x71"
fmt = struct.pack("<HHIIHHHHI", 0xFFFE, ch, a.rate, a.rate * ch * 4, ch * 4, 32, 22, 32, 0) + sub
with open(a.path, "wb") as f:
    f.write(b"RIFF" + struct.pack("<I", 4 + 8 + len(fmt) + 8 + len(data)) + b"WAVE")
    f.write(b"fmt " + struct.pack("<I", len(fmt)) + fmt)
    f.write(b"data" + struct.pack("<I", len(data)) + data)
