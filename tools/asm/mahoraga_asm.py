#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Mahoraga v0 - Table-Driven 128-Bit Bundle Assembler
Emits 128-bit hex (32 hex chars/line for VHDL hread) or raw binary.
"""
from __future__ import annotations
import argparse
import re
import sys
from pathlib import Path
from typing import Dict, List, Optional, Tuple

# -----------------------------------------------------------------------------
# Architectural Encoding Tables (Must match rtl/core/mahoraga_pkg.vhd)
# -----------------------------------------------------------------------------
LANE_MAP = {"1X": 0, "1X32": 0, "2X": 1, "2X16": 1, "4X": 2, "4X8": 2, "8X": 3, "8X4": 3}

GUARD_MAP = {
    "ALWAYS": 0, "Z": 1, "NZ": 2, "C": 3,
    "NC": 4, "ANY": 5, "ALL": 6, "EVENT": 7,
}

# Per-bus local source socket maps (index 0..7)
BUS_SRC_MAP: List[List[str]] = [
    ["NONE", "IMM", "RFR0", "RFR1", "ALU0.RES", "ALU1.RES", "LSU0.RDATA", "GCU0.CSR"],
    ["NONE", "IMM", "RFR1", "RFR2", "ALU0.RES", "SHIFT0.RES", "LSU1.RDATA", "GCU0.PC"],
    ["NONE", "IMM", "RFR2", "RFR3", "ALU1.RES", "SHIFT0.RES", "MUL0.RES", "LSU0.RDATA"],
    ["NONE", "IMM", "RFR0", "RFR3", "ALU0.RES", "MUL0.RES", "LSU1.RDATA", "GCU0.CSR"],
    ["NONE", "IMM", "RFR0", "RFR1", "ALU0.RES", "ALU1.RES", "SHIFT0.RES", "LSU0.RDATA"],
    ["NONE", "IMM", "RFR2", "RFR3", "ALU0.RES", "ALU1.RES", "MUL0.RES", "LSU1.RDATA"],
    ["NONE", "IMM", "RFR0", "RFR2", "ALU0.RES", "SHIFT0.RES", "LSU0.RDATA", "GCU0.PC"],
    ["NONE", "IMM", "RFR1", "RFR3", "ALU1.RES", "MUL0.RES", "LSU1.RDATA", "GCU0.CSR"],
]

ALU_OPS = [
    "ADD", "SUB", "ADD_SAT", "SUB_SAT", "MIN", "MAX", "AND", "OR",
    "XOR", "NOT", "CMP_EQ", "CMP_LTU", "CMP_LTS", "SELECT_MASK",
]
SHIFT_OPS = [
    "SLL", "SRL", "SRA", "ROL", "ROR", "BEXT", "BINS", "PEXT",
    "BSWAP", "SHUFFLE", "ZIP", "UNZIP", "POPCNT", "CLZ", "FIRST_MATCH",
]
MUL_OPS = ["MUL", "MULH", "MULHU", "MULHSU", "MAC", "DOT", "DIV", "DIVU", "REM", "REMU"]
LSU_OPS = ["LD_B", "LD_BU", "LD_H", "LD_HU", "LD_W", "ST_B", "ST_H", "ST_W", "LD_D", "ST_D"]
GCU_OPS = ["JUMP", "CALL", "TBL_BASE", "TBL_JUMP", "CSR_RD", "CSR_WR"]

BUS_DST_MAP: List[Dict[str, int]] = [
    # BUS0 (5b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "ALU0.A": 3, "ALU0.M": 4,
        **{f"ALU0.TRIG_{op}": 5 + i for i, op in enumerate(ALU_OPS)},
        "ALU1.A": 19, "LSU0.ADDR": 20, "GCU0.A": 21,
    },
    # BUS1 (5b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "ALU1.A": 3, "ALU1.M": 4,
        **{f"ALU1.TRIG_{op}": 5 + i for i, op in enumerate(ALU_OPS)},
        "ALU0.A": 19, "SHIFT0.A": 20, "LSU1.ADDR": 21,
    },
    # BUS2 (5b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "SHIFT0.A": 3, "SHIFT0.C": 4,
        **{f"SHIFT0.TRIG_{op}": 5 + i for i, op in enumerate(SHIFT_OPS)},
        "ALU0.A": 20, "ALU1.A": 21,
    },
    # BUS3 (4b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "MUL0.A": 3,
        **{f"MUL0.TRIG_{op}": 4 + i for i, op in enumerate(MUL_OPS)},
    },
    # BUS4 (4b)
    {
        "NONE": 0, "RFW0": 1, "LSU0.ADDR": 2, "LSU0.WDATA": 3,
        **{f"LSU0.TRIG_{op}": 4 + i for i, op in enumerate(LSU_OPS)},
    },
    # BUS5 (4b)
    {
        "NONE": 0, "RFW0": 1, "LSU1.ADDR": 2, "LSU1.WDATA": 3,
        **{f"LSU1.TRIG_{op}": 4 + i for i, op in enumerate(LSU_OPS)},
    },
    # BUS6 (4b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "GCU0.A": 3,
        **{f"GCU0.TRIG_{op}": 4 + i for i, op in enumerate(GCU_OPS)},
    },
    # BUS7 (3b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "ALU0.A": 3, "ALU1.A": 4,
        "SHIFT0.A": 5, "MUL0.A": 6, "LSU0.WDATA": 7,
    },
]

FMT_BUSES = {
    0: [0, 1, 2, 3, 4, 6],           # FMT_6BUS_IMM21
    1: [0, 1, 2, 3, 4, 5, 6, 7],     # FMT_8BUS_FULL
    2: [0, 1, 4, 5, 6],              # FMT_5BUS_IMM32
}

FMT1_IMM_LUT = {0: 0, 1: 1, 4: 2, -1: 3, 0xFFFFFFFF: 3}

RF_RE = re.compile(r"^r(\d+)(\[ind\])?$", re.IGNORECASE)
IMM_RE = re.compile(r"^IMM\((.+)\)$", re.IGNORECASE)


def parse_int_or_label(expr: str, labels: Dict[str, int]) -> int:
    expr = expr.strip()
    if expr in labels:
        return labels[expr]
    return int(expr, 0)


def fits_signed(val: int, bits: int) -> bool:
    lo = -(1 << (bits - 1))
    hi = (1 << (bits - 1)) - 1
    return lo <= val <= hi


def pack_move(guard: int, src: int, dst: int, dst_bits: int) -> int:
    return ((guard & 0x7) << (3 + dst_bits)) | ((src & 0x7) << dst_bits) | (dst & ((1 << dst_bits) - 1))


def assemble_lines(lines: List[str]) -> List[int]:
    # Pass 1: collect labels and clean lines
    labels: Dict[str, int] = {}
    bundles: List[Tuple[int, str]] = []
    pc_idx = 0

    for lineno, raw in enumerate(lines, 1):
        line = raw.split("#", 1)[0].split("//", 1)[0].strip()
        if not line:
            continue
        while ":" in line:
            lbl, rest = line.split(":", 1)
            lbl = lbl.strip()
            if not re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", lbl):
                raise ValueError(f"Line {lineno}: invalid label '{lbl}'")
            labels[lbl] = pc_idx * 16
            line = rest.strip()
            if not line:
                break
        if line:
            bundles.append((lineno, line))
            pc_idx += 1

    # Pass 2: encode each bundle
    machine_words: List[int] = []
    for lineno, line in bundles:
        parts = [p.strip() for p in line.split(";") if p.strip()]
        lane = 0
        repeat = 0
        halt = 0
        moves = []  # list of (guard, src_str, dst_str)

        imm_val: Optional[int] = None

        for p in parts:
            up = p.upper()
            if up == "NOP":
                continue
            if up == "HALT":
                halt = 1
                continue
            if up.startswith("LANE="):
                key = up.split("=", 1)[1]
                if key not in LANE_MAP:
                    raise ValueError(f"Line {lineno}: unknown LANE '{key}'")
                lane = LANE_MAP[key]
                continue
            if up.startswith("REPEAT="):
                cnt = int(up.split("=", 1)[1], 0)
                if not (1 <= cnt <= 16):
                    raise ValueError(f"Line {lineno}: REPEAT must be 1..16, got {cnt}")
                repeat = cnt - 1
                continue

            if "->" not in p:
                raise ValueError(f"Line {lineno}: expected 'SRC -> DST' or directive, got '{p}'")

            lhs, rhs = [x.strip() for x in p.split("->", 1)]
            guard = 0
            if "?" in lhs:
                g_str, lhs = [x.strip() for x in lhs.split("?", 1)]
                g_up = g_str.upper()
                if g_up not in GUARD_MAP:
                    raise ValueError(f"Line {lineno}: unknown guard '{g_str}'")
                guard = GUARD_MAP[g_up]

            m_imm = IMM_RE.match(lhs)
            if m_imm:
                v = parse_int_or_label(m_imm.group(1), labels)
                if imm_val is not None and imm_val != v:
                    raise ValueError(f"Line {lineno}: conflicting IMM values {imm_val} vs {v} in one bundle")
                imm_val = v
                lhs = "IMM"

            moves.append((guard, lhs, rhs))

        # Resolve RF writes and collect RF read keys
        rf_read_keys: List[Tuple[int, int]] = []
        rfw_port: Tuple[int, int] = (0, 0)
        rfw_used = False

        # Each move: (guard, src_is_rf, src_key_or_name, dst_sock)
        resolved_moves = []
        for guard, src_s, dst_s in moves:
            m_src = RF_RE.match(src_s)
            if m_src:
                idx = int(m_src.group(1))
                ind = 1 if m_src.group(2) else 0
                if not (0 <= idx < 64):
                    raise ValueError(f"Line {lineno}: RF index out of range: {idx}")
                key = (idx, ind)
                if key not in rf_read_keys:
                    if len(rf_read_keys) >= 4:
                        raise ValueError(f"Line {lineno}: exceeded 4 RF read ports")
                    rf_read_keys.append(key)
                src_info = (True, key)
            else:
                src_info = (False, src_s.upper())

            m_dst = RF_RE.match(dst_s)
            if m_dst:
                idx = int(m_dst.group(1))
                ind = 1 if m_dst.group(2) else 0
                if not (0 <= idx < 64):
                    raise ValueError(f"Line {lineno}: RF index out of range: {idx}")
                if rfw_used and rfw_port != (idx, ind):
                    raise ValueError(f"Line {lineno}: exceeded 1 RF write port")
                rfw_used = True
                rfw_port = (idx, ind)
                dst_sock = "RFW0"
            else:
                dst_sock = dst_s.upper()

            resolved_moves.append((guard, src_info[0], src_info[1], dst_sock))

        # Choose candidate FMTs
        v_imm = 0 if imm_val is None else imm_val
        candidate_fmts: List[int] = []
        if len(resolved_moves) <= 6 and fits_signed(v_imm, 21):
            candidate_fmts.append(0)
        if imm_val is None or (v_imm in FMT1_IMM_LUT):
            candidate_fmts.append(1)
        if len(resolved_moves) <= 5 and (fits_signed(v_imm, 32) or (0 <= v_imm <= 0xFFFFFFFF)):
            candidate_fmts.append(2)

        # Backtracking bus + RF-read-port assignment
        assigned: Optional[Tuple[int, Dict[int, Tuple[int, int, int]], Dict[int, Tuple[int, int]]]] = None
        for fmt in candidate_fmts:
            avail_buses = FMT_BUSES[fmt]

            def solve(
                m_idx: int,
                used_bus: Dict[int, Tuple[int, int, int]],
                key_to_port: Dict[Tuple[int, int], int],
                used_ports: set,
            ):
                if m_idx == len(resolved_moves):
                    port_to_key = {p: k for k, p in key_to_port.items()}
                    return dict(used_bus), port_to_key
                g, is_rf, s_val, d_sock = resolved_moves[m_idx]
                for b in avail_buses:
                    if b in used_bus or d_sock not in BUS_DST_MAP[b]:
                        continue
                    if not is_rf:
                        if s_val in BUS_SRC_MAP[b]:
                            used_bus[b] = (g, BUS_SRC_MAP[b].index(s_val), BUS_DST_MAP[b][d_sock])
                            res = solve(m_idx + 1, used_bus, key_to_port, used_ports)
                            if res is not None:
                                return res
                            del used_bus[b]
                    else:
                        if s_val in key_to_port:
                            p = key_to_port[s_val]
                            pname = f"RFR{p}"
                            if pname in BUS_SRC_MAP[b]:
                                used_bus[b] = (g, BUS_SRC_MAP[b].index(pname), BUS_DST_MAP[b][d_sock])
                                res = solve(m_idx + 1, used_bus, key_to_port, used_ports)
                                if res is not None:
                                    return res
                                del used_bus[b]
                        else:
                            for p in range(4):
                                if p in used_ports:
                                    continue
                                pname = f"RFR{p}"
                                if pname in BUS_SRC_MAP[b]:
                                    used_bus[b] = (g, BUS_SRC_MAP[b].index(pname), BUS_DST_MAP[b][d_sock])
                                    key_to_port[s_val] = p
                                    used_ports.add(p)
                                    res = solve(m_idx + 1, used_bus, key_to_port, used_ports)
                                    if res is not None:
                                        return res
                                    used_ports.remove(p)
                                    del key_to_port[s_val]
                                    del used_bus[b]
                return None

            sol = solve(0, {}, {}, set())
            if sol is not None:
                assigned = (fmt, sol[0], sol[1])
                break

        if assigned is None:
            raise ValueError(f"Line {lineno}: could not schedule moves onto buses: {resolved_moves} (imm={imm_val})")

        fmt, bus_map, port_to_key = assigned
        rfr_ports = [port_to_key.get(p, (0, 0)) for p in range(4)]

        # Build 128-bit word
        word = 0
        word |= (fmt & 0x3) << 126
        word |= (lane & 0x3) << 124
        word |= (repeat & 0xF) << 120
        word |= (halt & 0x1) << 119

        # RF Index group [118:84]
        for p in range(4):
            idx, ind = rfr_ports[p]
            shift = 112 - p * 7
            word |= ((ind & 0x1) << 6 | (idx & 0x3F)) << shift
        w_idx, w_ind = rfw_port
        word |= ((w_ind & 0x1) << 6 | (w_idx & 0x3F)) << 84

        def bslot(b: int, dbits: int) -> int:
            g, s, d = bus_map.get(b, (0, 0, 0))
            return pack_move(g, s, d, dbits)

        if fmt == 0:
            word |= bslot(0, 5) << 73
            word |= bslot(1, 5) << 62
            word |= bslot(2, 5) << 51
            word |= bslot(3, 4) << 41
            word |= bslot(4, 4) << 31
            word |= bslot(6, 4) << 21
            word |= (v_imm & ((1 << 21) - 1))
        elif fmt == 1:
            word |= bslot(0, 5) << 73
            word |= bslot(1, 5) << 62
            word |= bslot(2, 5) << 51
            word |= bslot(3, 4) << 41
            word |= bslot(4, 4) << 31
            word |= bslot(5, 4) << 21
            word |= bslot(6, 4) << 11
            word |= bslot(7, 3) << 2
            word |= (FMT1_IMM_LUT[v_imm] & 0x3)
        elif fmt == 2:
            word |= bslot(0, 5) << 73
            word |= bslot(1, 5) << 62
            word |= bslot(4, 4) << 52
            word |= bslot(6, 4) << 42
            word |= bslot(5, 4) << 32
            word |= (v_imm & 0xFFFFFFFF)

        machine_words.append(word)

    return machine_words


def main() -> int:
    ap = argparse.ArgumentParser(description="Mahoraga v0 128-bit TTA-SWAR Assembler")
    ap.add_argument("input", type=Path, help="Input .s assembly file")
    ap.add_argument("-o", "--output", type=Path, required=True, help="Output .hex file")
    ap.add_argument("--bin", type=Path, default=None, help="Optional raw binary output")
    args = ap.parse_args()

    lines = args.input.read_text().splitlines()
    words = assemble_lines(lines)

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text("\n".join(f"{w:032X}" for w in words) + "\n")

    if args.bin is not None:
        args.bin.parent.mkdir(parents=True, exist_ok=True)
        with args.bin.open("wb") as f:
            for w in words:
                f.write(w.to_bytes(16, byteorder="little"))

    print(f"[mahoraga_asm] Assembled {len(words)} bundles -> {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
