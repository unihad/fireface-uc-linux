#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Send an arbitrary vendor request to the Fireface UC (for exploration only).

    uc_raw.py REQ WVALUE WINDEX [REQ WVALUE WINDEX ...]   # OUT, wLength 0
    uc_raw.py in REQ WVALUE WINDEX LEN                     # IN, prints the bytes

Numbers in decimal or with 0x. Also works while the kernel driver is streaming.
"""
import sys

import usb1

IDS = [(0x2A39, 0x3FC6), (0x0424, 0x3FC6)]


def main():
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    with usb1.USBContext() as ctx:
        h = next((h for vid, pid in IDS
                  if (h := ctx.openByVendorIDAndProductID(vid, pid))), None)
        if not h:
            sys.exit("Fireface UC not found")
        if args[0] == "in":
            req, val, idx, n = (int(a, 0) for a in args[1:5])
            print(h.controlRead(0xC0, req, val, idx, n, timeout=1000).hex(" "))
        else:
            if len(args) % 3:
                sys.exit(__doc__)
            for i in range(0, len(args), 3):
                req, val, idx = (int(a, 0) for a in args[i:i + 3])
                h.controlWrite(0x40, req, val, idx, b"", timeout=1000)
        h.close()


if __name__ == "__main__":
    main()
