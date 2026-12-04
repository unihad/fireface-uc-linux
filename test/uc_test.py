#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Userspace test for the RME Fireface UC (Mac mode) via libusb.

Protocol: see notes/init-sequenz.md. Commands:

    uc_test.py info                    # read only: firmware, registers 0x10/0x11/0x19
    uc_test.py play [--rate 44100] [--seconds 5] [--amp 0.05] [--freq 440] [--no-counter]
                                       # init, sine on playback 1/2, show input levels

Run with: .venv/bin/python test/uc_test.py ...
"""
import argparse
import collections
import math
import struct
import sys
import time

import usb1

IDS = [(0x2A39, 0x3FC6), (0x0424, 0x3FC6)]
EP_OUT, EP_IN = 0x01, 0x82
CHANNELS = 18
OUT_FRAME = (CHANNELS + 1) * 4  # 1 dword counter/empty field + 18 float channels
IN_FRAME = CHANNELS * 4
IN_HEADER = 4
PKTS_PER_XFER = 8                # 8 Microframes = 1 ms
XFERS = 8
RT_OUT = usb1.TYPE_VENDOR | usb1.RECIPIENT_DEVICE | usb1.ENDPOINT_OUT  # 0x40
RT_IN = usb1.TYPE_VENDOR | usb1.RECIPIENT_DEVICE | usb1.ENDPOINT_IN    # 0xc0


def open_device(ctx):
    for vid, pid in IDS:
        h = ctx.openByVendorIDAndProductID(vid, pid)
        if h:
            print(f"device {vid:04x}:{pid:04x} opened")
            return h
    sys.exit("Fireface UC not found (udev rule? plugged in?)")


def vout(h, req, value, index):
    h.controlWrite(RT_OUT, req, value, index, b"", timeout=1000)


def vin(h, req, length=4):
    return h.controlRead(RT_IN, req, 0, 0, length, timeout=1000)


def u32(b):
    return struct.unpack("<I", bytes(b))[0]


def cmd_info(h):
    fw = vin(h, 0x1C)
    print(f"Firmware (0x1c):  {bytes(fw).hex(' ')}  -> version {fw[2]}")
    print(f"Register 0x10:    0x{u32(vin(h, 0x10)):08x}")
    print(f"Register 0x11:    0x{u32(vin(h, 0x11)):08x}")
    print(f"Status 0x19:      0x{u32(vin(h, 0x19)):08x}")


def rate_params(rate):
    base = rate
    while base > 64000 - 1:
        base //= 2
    family = {32000: 0, 44100: 1, 48000: 2}.get(base)
    if family is None:
        family = 0 if base < 38000 else (1 if base < 46000 else 2)
    div = 1_600_000_000 / base
    w_value = int(div) & 0xFFFF
    w_index = (int((div - int(div)) * 256) << 8) | family  # macOS truncates
    alt = 1 if rate < 64000 else (2 if rate < 128000 else 3)
    return alt, w_value, w_index, family


def init_hardware(h, rate):
    alt, w_value, w_index, family = rate_params(rate)
    h.setInterfaceAltSetting(0, alt)
    fw = vin(h, 0x1C)
    print(f"firmware {fw[2]}, alt setting {alt}")
    for i in range(CHANNELS):          # hwInitHardware: enable channels
        vout(h, 0x16, 1, i)
        vout(h, 0x16, 1, i + 0x20)
    vout(h, 0x10, 0x0800, 0xB800)
    vout(h, 0x20, 1, 0)
    # hwSetSampleRate
    vout(h, 0x1B, w_value, w_index)
    vout(h, 0x10, family << 4, 0x0030)
    print(f"sample rate {rate}: 0x1b wValue=0x{w_value:04x} wIndex=0x{w_index:04x}, "
          f"Register 0x10 = 0x{u32(vin(h, 0x10)):08x}")


class Streamer:
    def __init__(self, h, rate, freq, amp, counter=True):
        self.h = h
        self.use_counter = counter
        self.rate = rate
        self.phase_inc = 2 * math.pi * freq / rate
        self.phase = 0.0
        self.amp = amp
        self.counter = 0
        self.nominal_acc = 0.0
        self.feedback = collections.deque(maxlen=256)  # frames per IN packet (implicit feedback)
        self.peak = [0.0] * CHANNELS
        self.in_frames = 0
        self.out_frames = 0
        self.errors = collections.Counter()
        self.running = True
        self.inflight = 0
        alt = rate_params(rate)[0]
        self.max_frames = {1: 7, 2: 13, 3: 25}[alt]

    def next_count(self):
        if self.feedback:
            return self.feedback.popleft()
        self.nominal_acc += self.rate / 8000
        n = int(self.nominal_acc)
        self.nominal_acc -= n
        return n

    def build_out(self):
        lens, chunks = [], []
        for _ in range(PKTS_PER_XFER):
            n = min(self.next_count(), self.max_frames)
            pkt = bytearray(n * OUT_FRAME)
            for f in range(n):
                s = self.amp * math.sin(self.phase)
                self.phase += self.phase_inc
                struct.pack_into("<ff", pkt, f * OUT_FRAME + 4, s, s)  # playback 1/2
            if n and self.use_counter:
                struct.pack_into("<I", pkt, 0, self.counter)
            self.counter = (self.counter + n) % 8192
            self.out_frames += n
            lens.append(len(pkt))
            chunks.append(pkt)
        self.phase %= 2 * math.pi
        buf = bytearray(PKTS_PER_XFER * self.max_frames * OUT_FRAME)
        off = 0
        for c in chunks:  # libusb expects the packets back to back without gaps
            buf[off:off + len(c)] = c
            off += len(c)
        return buf, lens  # full buffer size: libusb1 rejects total length 0

    def submit_out(self, xfer):
        buf, lens = self.build_out()
        xfer.setIsochronous(EP_OUT, buf, self.on_out, timeout=1000, iso_transfer_length_list=lens)
        xfer.submit()

    def on_out(self, xfer):
        st = xfer.getStatus()
        if st != usb1.TRANSFER_COMPLETED:
            self.errors[f"out:{st}"] += 1
        if self.running:
            self.submit_out(xfer)
        else:
            self.inflight -= 1

    def on_in(self, xfer):
        st = xfer.getStatus()
        if st == usb1.TRANSFER_COMPLETED:
            for pst, data in xfer.iterISO():
                if pst != 0:
                    self.errors[f"in-pkt:{pst}"] += 1
                    continue
                if len(data) < IN_HEADER:
                    continue
                hdr = struct.unpack_from("<I", data)[0]
                n = (len(data) - IN_HEADER) // IN_FRAME
                if (hdr & 0x1F) != n:
                    self.errors["in-hdr"] += 1
                self.feedback.append(n)
                self.in_frames += n
                if n:
                    vals = struct.unpack_from(f"<{n * CHANNELS}f", data, IN_HEADER)
                    for i, v in enumerate(vals):
                        c = i // n  # per channel: first all samples of channel 0, then channel 1 …
                        if abs(v) > self.peak[c]:
                            self.peak[c] = abs(v)
        else:
            self.errors[f"in:{st}"] += 1
        if self.running:
            xfer.submit()
        else:
            self.inflight -= 1

    def report(self):
        db = ["  -inf" if p <= 0 else f"{20 * math.log10(p):6.1f}" for p in self.peak]
        print(f"IN {self.in_frames:7d} frames, OUT {self.out_frames:7d} frames | level dBFS:", " ".join(db))
        if self.errors:
            print("   errors:", dict(self.errors))
        self.peak = [0.0] * CHANNELS


def cmd_play(ctx, h, a):
    init_hardware(h, a.rate)
    alt = rate_params(a.rate)[0]
    in_size = list(h.getDevice()[0][0][alt])[1].getMaxPacketSize()  # 0x82
    s = Streamer(h, a.rate, a.freq, a.amp, counter=not a.no_counter)
    vout(h, 0x14, 0xFFFF, 0xC000)  # unmute (like macOS before stream start)
    xfers = []
    for _ in range(XFERS):
        t = h.getTransfer(iso_packets=PKTS_PER_XFER)
        t.setIsochronous(EP_IN, PKTS_PER_XFER * in_size, s.on_in, timeout=1000)
        t.submit()
        xfers.append(t)
    for _ in range(XFERS):
        t = h.getTransfer(iso_packets=PKTS_PER_XFER)
        s.submit_out(t)
        xfers.append(t)
    s.inflight = len(xfers)
    print(f"streaming {a.seconds}s sine {a.freq} Hz, amplitude {a.amp} "
          f"({20 * math.log10(a.amp):.0f} dBFS) on playback 1/2 … Ctrl+C aborts")
    t_end = time.monotonic() + a.seconds
    t_rep = time.monotonic() + 1
    try:
        while time.monotonic() < t_end:
            ctx.handleEventsTimeout(0.05)
            if time.monotonic() >= t_rep:
                s.report()
                t_rep += 1
    except KeyboardInterrupt:
        print("aborted")
    finally:
        s.running = False
        deadline = time.monotonic() + 2
        while s.inflight > 0 and time.monotonic() < deadline:
            ctx.handleEventsTimeout(0.05)
        for t in xfers:
            try:
                t.cancel()
            except usb1.USBError:
                pass
        vout(h, 0x13, 0xFFFF, 0xC000)  # mute (like macOS when stopping)
        h.setInterfaceAltSetting(0, 0)
        s.report()


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("info")
    p = sub.add_parser("play")
    p.add_argument("--rate", type=int, default=44100)
    p.add_argument("--seconds", type=float, default=5)
    p.add_argument("--amp", type=float, default=0.05)
    p.add_argument("--freq", type=float, default=440)
    p.add_argument("--no-counter", action="store_true", help="always send counter dword as 0")
    a = ap.parse_args()

    with usb1.USBContext() as ctx:
        h = open_device(ctx)
        with h.claimInterface(0):
            if a.cmd == "info":
                cmd_info(h)
            else:
                cmd_play(ctx, h, a)
        h.close()


if __name__ == "__main__":
    main()
