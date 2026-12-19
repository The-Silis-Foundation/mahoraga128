#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Verify 0-cycle / 0 ns jitter on rt_vga_timing.s and rt_ws2812b.s GHDL traces."""
import sys
from pathlib import Path


def parse_writes(trace_path: str, target_addr: int):
    events = []
    addr_hex = f"{target_addr:08X}"
    with open(trace_path) as f:
        for line in f:
            if f"MEMWE0=1 MEMA0={addr_hex}" in line:
                parts = dict(tok.split("=", 1) for tok in line.strip().split())
                events.append((int(parts["CYC"]), int(parts["MEMD0"], 16)))
    return events


def check_vga(trace_path: str):
    ev = parse_writes(trace_path, 0x100)
    assert len(ev) == 12, f"VGA: expected 12 sync-edge events (4 lines x 3), got {len(ev)}"
    line_periods = []
    hsync_widths = []
    for line_i in range(4):
        t_start, v_start = ev[line_i * 3 + 0]
        t_fall, v_fall = ev[line_i * 3 + 1]
        t_rise, v_rise = ev[line_i * 3 + 2]
        assert (v_start & 1) == 1 and (v_fall & 1) == 0 and (v_rise & 1) == 1, \
            f"VGA line {line_i}: bad HSYNC sequence {(v_start, v_fall, v_rise)}"
        exp_vsync = 1 if line_i < 2 else 0
        assert ((v_start >> 1) & 1) == exp_vsync, f"VGA line {line_i}: bad VSYNC"
        fp_act = t_fall - t_start
        hsync_w = t_rise - t_fall
        hsync_widths.append(hsync_w)
        if line_i > 0:
            line_periods.append(t_start - ev[(line_i - 1) * 3][0])
        assert fp_act == 1312, f"VGA line {line_i}: active+FP={fp_act}, expected 1312"
        assert hsync_w == 192, f"VGA line {line_i}: HSYNC width={hsync_w}, expected 192"
    for idx, p in enumerate(line_periods):
        assert p == 1600, f"VGA line {idx+1}: period={p}, expected 1600"
    print(
        f"[realtime] VGA 640x480@60Hz PASS: 4 scanlines, "
        f"period={set(line_periods)} cyc (32.00 us), "
        f"HSYNC={set(hsync_widths)} cyc (3.84 us), jitter=0 cyc"
    )


def check_ws2812b(trace_path: str):
    ev = parse_writes(trace_path, 0x200)
    assert len(ev) == 96, f"WS2812B: expected 96 edge events (48 bits x 2), got {len(ev)}"
    t0h_set, t1h_set, period_set = set(), set(), set()
    for b in range(48):
        t_rise, v_rise = ev[b * 2]
        t_fall, v_fall = ev[b * 2 + 1]
        assert v_rise == 1 and v_fall == 0, f"WS2812B bit {b}: bad edge pair {(v_rise, v_fall)}"
        high_w = t_fall - t_rise
        if high_w == 40:
            t0h_set.add(high_w)
        elif high_w == 80:
            t1h_set.add(high_w)
        else:
            raise AssertionError(f"WS2812B bit {b}: high_w={high_w} (expected 40 or 80)")
        if b < 23 or (24 <= b < 47):
            period = ev[(b + 1) * 2][0] - t_rise
            period_set.add(period)
            assert period == 125, f"WS2812B bit {b}: period={period}, expected 125"
    assert t0h_set == {40} and t1h_set == {80}, \
        f"WS2812B: expected both T0H={{40}} and T1H={{80}}, got T0H={t0h_set}, T1H={t1h_set}"
    print(
        f"[realtime] WS2812B 800kHz PASS: 48 bits (2 LEDs), "
        f"T0H={t0h_set} cyc (400 ns), T1H={t1h_set} cyc (800 ns), "
        f"period={period_set} cyc (1250 ns), jitter=0 cyc / 0 ns"
    )


def main():
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <vga|ws2812b> <rtl_trace.txt>", file=sys.stderr)
        return 2
    mode, trace = sys.argv[1], sys.argv[2]
    if not Path(trace).exists():
        print(f"Trace not found: {trace}", file=sys.stderr)
        return 1
    if mode == "vga":
        check_vga(trace)
    elif mode == "ws2812b":
        check_ws2812b(trace)
    else:
        print(f"Unknown mode: {mode}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
