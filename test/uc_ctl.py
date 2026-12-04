#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Set input settings of the Fireface UC via libusb (also works
while the kernel driver is streaming – only control commands are sent).

    uc_ctl.py gain IN DB       # IN 1/2: 10–65 dB, IN 3/4: 0–18 dB (0.5 dB steps)
    uc_ctl.py inst IN on|off   # Hi-Z, IN 3/4 only
    uc_ctl.py pad IN on|off    # +4dBu (ALSA "Line 3/4 +4dBu Switch"), IN 3/4 only
    uc_ctl.py 48v IN on|off    # phantom power, IN 1/2 only – careful!

The device cannot read these values back.
"""
import sys

import usb1

IDS = [(0x2A39, 0x3FC6), (0x0424, 0x3FC6)]
# Bits for request 0x17 (wValue = value, wIndex = mask), according to agfline/TotalMix
BITS = {("48v", 1): 0x01, ("48v", 2): 0x02, ("pad", 4): 0x04, ("pad", 3): 0x08,
        ("inst", 4): 0x10, ("inst", 3): 0x20}


def gain_raw(inp, db):
    if inp in (1, 2):
        if not 10 <= db <= 65 or db != int(db):
            sys.exit("input 1/2: 10–65 dB in 1 dB steps")
        return int(db)
    if inp in (3, 4):
        if not 0 <= db <= 18 or db * 2 != int(db * 2):
            sys.exit("input 3/4: 0–18 dB in 0.5 dB steps")
        return int(db * 2)
    sys.exit("gain exists only for inputs 1–4")


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    cmd, inp, arg = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    with usb1.USBContext() as ctx:
        h = None
        for vid, pid in IDS:
            h = ctx.openByVendorIDAndProductID(vid, pid)
            if h:
                break
        if not h:
            sys.exit("Fireface UC not found")
        if cmd == "gain":
            raw = gain_raw(inp, float(arg))
            h.controlWrite(0x40, 0x1A, raw, inp - 1, b"", timeout=1000)
            print(f"input {inp}: gain {arg} dB (raw value 0x{raw:02x})")
        elif (cmd, inp) in BITS:
            bit = BITS[(cmd, inp)]
            on = arg == "on"
            h.controlWrite(0x40, 0x17, bit if on else 0, bit, b"", timeout=1000)
            print(f"input {inp}: {cmd} {'on' if on else 'off'}")
        else:
            sys.exit(f"'{cmd}' does not exist for input {inp}")
        h.close()


if __name__ == "__main__":
    main()
