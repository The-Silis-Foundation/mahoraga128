#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Mahoraga v0 - Lockstep RTL vs. Python Golden Trace Comparator
"""
from __future__ import annotations
import argparse
import sys
from pathlib import Path


def main() -> int:
    ap = argparse.ArgumentParser(description="Compare RTL and Golden traces cycle-by-cycle")
    ap.add_argument("rtl_trace", type=Path)
    ap.add_argument("golden_trace", type=Path)
    args = ap.parse_args()

    rtl_lines = [l.strip() for l in args.rtl_trace.read_text().splitlines() if l.strip()]
    gld_lines = [l.strip() for l in args.golden_trace.read_text().splitlines() if l.strip()]

    n = min(len(rtl_lines), len(gld_lines))
    for i in range(n):
        if rtl_lines[i] != gld_lines[i]:
            print(f"[trace_diff] MISMATCH at line {i + 1}:")
            print(f"  RTL   : {rtl_lines[i]}")
            print(f"  GOLDEN: {gld_lines[i]}")
            return 1

    if len(rtl_lines) != len(gld_lines):
        print(f"[trace_diff] LENGTH MISMATCH: RTL={len(rtl_lines)} cycles vs GOLDEN={len(gld_lines)} cycles")
        return 1

    print(f"[trace_diff] LOCKSTEP PASS: {len(rtl_lines)} cycles matched 100% identically!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
