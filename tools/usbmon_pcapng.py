#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Minimal parser for usbmon captures in pcapng format (without Wireshark).

Supports LINKTYPE_USB_LINUX (189) and LINKTYPE_USB_LINUX_MMAPPED (220).

Usage:
    usbmon_pcapng.py FILE.pcapng [--all] [--no-iso] [--max-data N]

By default, control and bulk transfers are printed, iso is only counted.
"""
import argparse
import struct
import sys

XFER = {0: "ISO", 1: "INTR", 2: "CTRL", 3: "BULK"}


def read_blocks(f):
    endian = "<"
    while True:
        hdr = f.read(8)
        if len(hdr) < 8:
            return
        btype, blen = struct.unpack(endian + "II", hdr)
        if btype == 0x0A0D0D0A:  # Section Header: check byte order
            bom = f.read(4)
            endian = "<" if bom == b"\x4d\x3c\x2b\x1a" else ">"
            blen = struct.unpack(endian + "I", hdr[4:])[0]
            body = bom + f.read(blen - 12)
        else:
            if blen < 12:
                return  # truncated capture
            body = f.read(blen - 8)
        if len(body) < 4:
            return
        yield btype, body[:-4], endian


def packets(path):
    linktypes = []
    with open(path, "rb") as f:
        for btype, body, e in read_blocks(f):
            if btype == 1:  # Interface Description Block
                linktypes.append(struct.unpack(e + "H", body[:2])[0])
            elif btype == 6:  # Enhanced Packet Block
                if_id, ts_hi, ts_lo, caplen, _ = struct.unpack(e + "IIIII", body[:20])
                ts = ((ts_hi << 32) | ts_lo) / 1e6
                yield linktypes[if_id], ts, body[20:20 + caplen]
            elif btype == 3:  # Simple Packet Block
                yield linktypes[0], 0.0, body[4:]


def parse_usbmon(lt, raw):
    (urb_id, ev, xt, ep, dev, bus, fsetup, fdata, sec, usec, status,
     length, len_cap) = struct.unpack("<QcBBBHccqiiII", raw[:40])
    setup = raw[40:48]
    hlen = 64 if lt == 220 else 48
    ndesc = struct.unpack("<I", raw[60:64])[0] if lt == 220 else 0
    data = raw[hlen:]
    if xt == 0 and lt == 220:
        data = data[16 * ndesc:]
    return dict(id=urb_id, ev=ev.decode(), xt=XFER.get(xt, xt), ep=ep, dev=dev,
                status=status, length=length, setup=setup if fsetup == b"\0" else None,
                data=data)


def fmt_setup(s):
    bmrt, breq, wval, widx, wlen = struct.unpack("<BBHHH", s)
    return f"bmRT=0x{bmrt:02x} bReq=0x{breq:02x}({breq:3d}) wValue=0x{wval:04x} wIndex=0x{widx:04x} wLength={wlen}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pcap")
    ap.add_argument("--all", action="store_true", help="also print iso packets individually")
    ap.add_argument("--max-data", type=int, default=32)
    ap.add_argument("--dev", type=int, help="only this device number")
    a = ap.parse_args()

    iso = {}
    t0 = None
    for n, (lt, ts, raw) in enumerate(packets(a.pcap), 1):
        if lt not in (189, 220):
            continue
        p = parse_usbmon(lt, raw)
        if a.dev is not None and p["dev"] != a.dev:
            continue
        t0 = ts if t0 is None else t0
        if p["xt"] == "ISO" and not a.all:
            iso[(p["ep"], p["ev"])] = iso.get((p["ep"], p["ev"]), 0) + 1
            continue
        line = f"{n:6d} {ts - t0:9.4f} d{p['dev']} {p['ev']} {p['xt']:4s} ep=0x{p['ep']:02x}"
        if p["setup"] is not None:
            line += " " + fmt_setup(p["setup"])
        else:
            line += f" st={p['status']} len={p['length']}"
        if p["data"]:
            line += " | " + p["data"][:a.max_data].hex(" ") + (" …" if len(p["data"]) > a.max_data else "")
        print(line)
    if iso:
        print("\niso URBs (ep, event): " + ", ".join(f"0x{k[0]:02x}/{k[1]}={v}" for k, v in sorted(iso.items())), file=sys.stderr)


if __name__ == "__main__":
    main()
