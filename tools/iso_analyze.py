#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Analyses the iso packets of a usbmon capture (LINKTYPE_USB_LINUX_MMAPPED).

Usage: iso_analyze.py FILE.pcapng [--ep 0x01] [--frame 76] [--urbs 3]
"""
import argparse
import struct
import sys
from collections import Counter

sys.path.insert(0, __import__("os").path.dirname(__file__))
from usbmon_pcapng import packets  # noqa: E402


def iso_urbs(path, ep, event):
    for lt, ts, raw in packets(path):
        if lt != 220:
            continue
        ev, xt, epnum = raw[8:9].decode(), raw[9], raw[10]
        if xt != 0 or epnum != ep or ev != event:
            continue
        ndesc = struct.unpack("<I", raw[60:64])[0]
        descs = [struct.unpack("<iII4x", raw[64 + 16 * i:80 + 16 * i]) for i in range(ndesc)]
        data = raw[64 + 16 * ndesc:]
        yield ts, [(st, data[off:off + ln]) for st, off, ln in descs]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pcap")
    ap.add_argument("--ep", type=lambda s: int(s, 0), default=0x01)
    ap.add_argument("--event", default=None, help="S or C (default: S for OUT, C for IN)")
    ap.add_argument("--frame", type=int, default=76)
    ap.add_argument("--header", type=int, default=0, help="header bytes per packet")
    ap.add_argument("--urbs", type=int, default=2)
    a = ap.parse_args()
    ev = a.event or ("C" if a.ep & 0x80 else "S")

    sizes = Counter()
    first_dw = Counter()
    nonzero_ch = Counter()
    shown = 0
    for ts, pkts in iso_urbs(a.pcap, a.ep, ev):
        for st, p in pkts:
            sizes[len(p)] += 1
            body = p[a.header:]
            for off in range(0, len(body) - a.frame + 1, a.frame):
                fr = body[off:off + a.frame]
                first_dw[fr[:4].hex()] += 1
                vals = struct.unpack(f"<{a.frame // 4}f", fr)
                for i, v in enumerate(vals):
                    if v != 0.0:
                        nonzero_ch[i] += 1
        if shown < a.urbs and any(p for _, p in pkts):
            shown += 1
            print(f"URB @{ts:.4f}: {len(pkts)} packets, sizes {[len(p) for _, p in pkts]}")
            for st, p in pkts[:2]:
                print("  header:", p[:a.header].hex(" ") if a.header else "-")
                body = p[a.header:]
                for off in range(0, min(len(body), 3 * a.frame), a.frame):
                    fr = body[off:off + a.frame]
                    print("   ", fr[:4].hex(" "), "|", " ".join(f"{v:+.3f}" for v in struct.unpack(f"<{len(fr) // 4 - 1}f", fr[4:4 * (len(fr) // 4)])[:6]))
    print("\npacket sizes:", dict(sizes.most_common(8)))
    print("most common first 4 bytes per frame:", first_dw.most_common(6))
    print("dword positions != 0.0 (index: count):", dict(sorted(nonzero_ch.items())))


if __name__ == "__main__":
    main()
