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
    "ALWAYS": 0, "Z": 1, "NZ": 2, "B0": 3,
    "NB0": 4, "ANY": 5, "NB1": 6, "B1": 7,
    # Legacy aliases
    "C": 3, "NC": 4, "EVENT": 7,
}

# Per-bus local source socket maps (index 0..7)
BUS_SRC_MAP: List[List[str]] = [
    ["NONE", "IMM", "RFR0", "RFR2", "ALU0.RES", "ALU1.RES", "LSU0.RDATA", "GCU0.CSR"],
    ["NONE", "IMM", "RFR1", "RFR2", "ALU0.RES", "SHIFT0.RES", "LSU1.RDATA", "GCU0.PC"],
    ["NONE", "IMM", "RFR0", "RFR2", "ALU1.RES", "SHIFT0.RES", "MUL0.RES", "LSU0.RDATA"],
    ["NONE", "IMM", "RFR0", "RFR3", "ALU0.RES", "MUL0.RES", "LSU1.RDATA", "B0"],
    ["NONE", "IMM", "RFR0", "RFR2", "ALU0.RES", "ALU1.RES", "SHIFT0.RES", "LSU0.RDATA"],
    ["NONE", "IMM", "RFR0", "RFR3", "ALU0.RES", "ALU1.RES", "MUL0.RES", "LSU1.RDATA"],
    ["NONE", "IMM", "RFR0", "RFR2", "ALU0.RES", "SHIFT0.RES", "LSU0.RDATA", "GCU0.PC"],
    ["NONE", "IMM", "RFR1", "RFR3", "ALU1.RES", "MUL0.RES", "LSU1.RDATA", "B1"],
]

ALU_OPS = [
    "ADD", "SUB", "ADD_SAT", "SUB_SAT", "MIN", "MAX", "AND", "OR",
    "XOR", "NOT", "CMP_EQ", "CMP_LTU", "CMP_LTS", "SELECT_MASK",
    "CMP_GTU", "CMP_GTS",
]
SHIFT_OPS = [
    "SLL", "SRL", "SRA", "ROL", "ROR", "BEXT", "BINS", "PEXT",
    "BSWAP", "SHUFFLE", "ZIP", "UNZIP", "POPCNT", "CLZ", "FIRST_MATCH",
]
MUL_OPS = ["MUL", "MULH", "MULHU", "MULHSU", "MAC", "DOT", "DIV", "DIVU", "REM", "REMU"]
LSU_OPS = ["LD_B", "LD_BU", "LD_H", "LD_HU", "LD_W", "ST_B", "ST_H", "ST_W", "LD_D", "ST_D"]
GCU_OPS = ["JUMP", "CALL", "TBL_BASE", "TBL_JUMP", "CSR_RD", "CSR_WR", "SYS"]

BUS_DST_MAP: List[Dict[str, int]] = [
    # BUS0 (5b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "ALU0.A": 3, "ALU0.M": 4,
        **{f"ALU0.TRIG_{op}": 5 + i for i, op in enumerate(ALU_OPS[:14])},
        "ALU1.A": 19, "LSU0.ADDR": 20, "GCU0.A": 21,
        "RFW1": 22, "B0": 23, "B1": 24,
        "ALU0.TRIG_CMP_GTU": 25, "ALU0.TRIG_CMP_GTS": 26,
        "GCU0.TRIG_CSR_RD": 27, "GCU0.TRIG_CSR_WR": 28, "GCU0.TRIG_SYS": 29,
    },
    # BUS1 (5b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "ALU1.A": 3, "ALU1.M": 4,
        **{f"ALU1.TRIG_{op}": 5 + i for i, op in enumerate(ALU_OPS[:14])},
        "ALU0.A": 19, "SHIFT0.A": 20, "LSU1.ADDR": 21,
        "RFW1": 22, "B0": 23, "B1": 24,
        "ALU1.TRIG_CMP_GTU": 25, "ALU1.TRIG_CMP_GTS": 26,
        "LSU1.TRIG_LR_W": 27, "LSU1.TRIG_SC_W": 28,
        "LSU1.TRIG_LR_D": 29, "LSU1.TRIG_SC_D": 30,
    },
    # BUS2 (5b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "SHIFT0.A": 3, "SHIFT0.C": 4,
        **{f"SHIFT0.TRIG_{op}": 5 + i for i, op in enumerate(SHIFT_OPS)},
        "ALU0.A": 20, "ALU1.A": 21,
        "RFW1": 22, "B0": 23, "B1": 24,
        "LSU0.TRIG_LR_W": 25, "LSU0.TRIG_SC_W": 26,
        "LSU0.TRIG_LR_D": 27, "LSU0.TRIG_SC_D": 28,
    },
    # BUS3 (4b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "MUL0.A": 3,
        **{f"MUL0.TRIG_{op}": 4 + i for i, op in enumerate(MUL_OPS)},
        "RFW1": 14,
    },
    # BUS4 (4b)
    {
        "NONE": 0, "RFW0": 1, "LSU0.ADDR": 2, "LSU0.WDATA": 3,
        **{f"LSU0.TRIG_{op}": 4 + i for i, op in enumerate(LSU_OPS)},
        "RFW1": 14,
    },
    # BUS5 (4b)
    {
        "NONE": 0, "RFW0": 1, "LSU1.ADDR": 2, "LSU1.WDATA": 3,
        **{f"LSU1.TRIG_{op}": 4 + i for i, op in enumerate(LSU_OPS)},
        "RFW1": 14,
    },
    # BUS6 (4b)
    {
        "NONE": 0, "RFW0": 1, "RF_IND": 2, "GCU0.A": 3,
        **{f"GCU0.TRIG_{op}": 4 + i for i, op in enumerate(GCU_OPS[:6])},
        "RFW1": 10, "B0": 11, "B1": 12, "GCU0.TRIG_SYS": 13,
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
RFR_PINNED_RE = re.compile(r"^(?:RFR([01])|RS([12]))\[ind\]$", re.IGNORECASE)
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


def _encode_g2(g: int) -> Optional[int]:
    return {0: 0, 3: 1, 4: 2, 7: 3}.get(g)


def _solve_bundle_64(
    lineno: int,
    resolved_moves: List[Tuple[int, bool, object, str]],
    imm_val: Optional[int],
    rfw0_port: Tuple[int, int],
    rfw1_port: int,
):
    """Assign moves onto BUS0..3 for G_BUNDLE_W=64 (FMT=00 2B+IMM19, FMT=01 4B, FMT=10 1B+IMM32)."""
    if rfw0_port[1] != 0 or rfw1_port != 0:
        raise ValueError(f"Line {lineno}: G_BUNDLE_W=64 does not support RF_IND or RF_B (r32..r63) writes")
    for _, is_rf, sk, _ in resolved_moves:
        if is_rf and (sk[0] >= 32 or sk[1] != 0):
            raise ValueError(f"Line {lineno}: G_BUNDLE_W=64 supports direct r0..r31 reads only: {sk}")

    v_imm = 0 if imm_val is None else imm_val
    fmts = []
    if len(resolved_moves) <= 1 and (imm_val is not None) and not fits_signed(v_imm, 19):
        fmts = [2]
    elif imm_val is None:
        if len(resolved_moves) <= 4:
            fmts.append(1)
        if len(resolved_moves) <= 2:
            fmts.append(0)
    elif fits_signed(v_imm, 19):
        if len(resolved_moves) <= 2:
            fmts.append(0)
        if len(resolved_moves) <= 1:
            fmts.append(2)
    else:
        fmts = [2]

    fmt_buses = {0: [0, 1], 1: [0, 1, 2, 3], 2: [0]}
    for fmt in fmts:
        buses = fmt_buses[fmt]
        if len(resolved_moves) > len(buses):
            continue
        # Validate guards for format
        ok_guards = True
        for g, _, _, _ in resolved_moves:
            if fmt == 2 and g != 0:
                ok_guards = False
            elif fmt == 1 and _encode_g2(g) is None:
                ok_guards = False
        if not ok_guards:
            continue

        order = sorted(range(len(resolved_moves)), key=lambda i: 0 if resolved_moves[i][3] != "RFW0" else 1)
        used_buses = set()
        bus_map: Dict[int, Tuple[int, int, int]] = {}
        port_to_key: Dict[int, object] = {}
        key_to_port: Dict[object, int] = {}

        def _src_code(b: int, name: str) -> Optional[int]:
            lst = BUS_SRC_MAP[b]
            return lst.index(name) if name in lst else None

        def _dst_code64(b: int, name: str) -> Optional[int]:
            code = BUS_DST_MAP[b].get(name)
            if code is not None:
                return code
            if b == 0:
                return {"GCU0.TRIG_JUMP": 30, "GCU0.TRIG_CALL": 31}.get(name)
            if b == 1:
                return {"LSU0.WDATA": 27, "GCU0.TRIG_TBL_BASE": 28, "GCU0.TRIG_TBL_JUMP": 29}.get(name)
            if b == 3 and name.startswith("LSU0.TRIG_"):
                op = name[len("LSU0.TRIG_"):]
                if op in LSU_OPS:
                    return 15 + LSU_OPS.index(op)
                if op in ("LR_W", "SC_W", "LR_D", "SC_D"):
                    return 25 + ("LR_W", "SC_W", "LR_D", "SC_D").index(op)
            return None

        def bt(pos: int) -> bool:
            if pos == len(order):
                return True
            g, is_rf, sk, dst_name = resolved_moves[order[pos]]
            for b in buses:
                if b in used_buses:
                    continue
                if fmt == 0 and b == 1 and _encode_g2(g) is None:
                    continue
                d_code = _dst_code64(b, dst_name)
                if d_code is None:
                    continue
                if is_rf:
                    if sk in key_to_port:
                        p = key_to_port[sk]
                        if p not in (0, 1):
                            continue
                        s_code = _src_code(b, f"RFR{p}")
                        if s_code is None:
                            continue
                        used_buses.add(b)
                        bus_map[b] = (g, s_code, d_code)
                        if bt(pos + 1):
                            return True
                        del bus_map[b]
                        used_buses.remove(b)
                    else:
                        for p in (0, 1):
                            if p in port_to_key:
                                continue
                            s_code = _src_code(b, f"RFR{p}")
                            if s_code is None:
                                continue
                            used_buses.add(b)
                            port_to_key[p] = sk
                            key_to_port[sk] = p
                            bus_map[b] = (g, s_code, d_code)
                            if bt(pos + 1):
                                return True
                            del bus_map[b]
                            del key_to_port[sk]
                            del port_to_key[p]
                            used_buses.remove(b)
                else:
                    s_code = _src_code(b, str(sk))
                    if s_code is None:
                        continue
                    used_buses.add(b)
                    bus_map[b] = (g, s_code, d_code)
                    if bt(pos + 1):
                        return True
                    del bus_map[b]
                    used_buses.remove(b)
            return False

        if bt(0):
            return fmt, bus_map, port_to_key

    raise ValueError(f"Line {lineno}: could not schedule moves onto 64-bit compact bundle: {resolved_moves} (imm={imm_val})")


def assemble_lines(lines: List[str], bundle_w: int = 128) -> List[int]:
    if bundle_w not in (64, 128):
        raise ValueError(f"Invalid bundle_w={bundle_w}; expected 64 or 128")
    pc_stride = bundle_w // 8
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
            labels[lbl] = pc_idx * pc_stride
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

        # Resolve RF writes (RF_A: r0..31 -> RFW0, RF_B: r32..63 -> RFW1) and RF reads
        rf_read_a: List[Tuple[int, int]] = []
        rf_read_b: List[Tuple[int, int]] = []
        rfw0_port: Tuple[int, int] = (0, 0)
        rfw1_port: int = 0
        rfw0_used = False
        rfw1_used = False

        # Each move: (guard, src_is_rf, src_key_or_name, dst_sock)
        resolved_moves = []
        for guard, src_s, dst_s in moves:
            m_src = RF_RE.match(src_s)
            m_pin = RFR_PINNED_RE.match(src_s) if not m_src else None
            if m_src or m_pin:
                if m_src:
                    idx = int(m_src.group(1))
                    ind = 1 if m_src.group(2) else 0
                    pinned_port = None
                else:
                    idx = 0
                    ind = 1
                    pinned_port = int(m_pin.group(1)) if m_pin.group(1) is not None else (int(m_pin.group(2)) - 1)
                if not (0 <= idx < 64):
                    raise ValueError(f"Line {lineno}: RF index out of range: {idx}")
                if idx < 32:
                    key = (idx, ind, pinned_port)
                    if key not in rf_read_a:
                        if len(rf_read_a) >= 2:
                            raise ValueError(f"Line {lineno}: exceeded 2 RF_A (r0..31) read ports")
                        rf_read_a.append(key)
                    src_info = (True, key)
                else:
                    if ind != 0:
                        raise ValueError(f"Line {lineno}: RF_B (r32..63) does not support +ind")
                    key = (idx, 0, None)
                    if key not in rf_read_b:
                        if len(rf_read_b) >= 2:
                            raise ValueError(f"Line {lineno}: exceeded 2 RF_B (r32..63) read ports")
                        rf_read_b.append(key)
                    src_info = (True, key)
            else:
                src_info = (False, src_s.upper())

            m_dst = RF_RE.match(dst_s)
            if m_dst:
                idx = int(m_dst.group(1))
                ind = 1 if m_dst.group(2) else 0
                if not (0 <= idx < 64):
                    raise ValueError(f"Line {lineno}: RF index out of range: {idx}")
                if idx < 32:
                    if rfw0_used and rfw0_port != (idx, ind):
                        raise ValueError(f"Line {lineno}: exceeded 1 RF_A (RFW0) write port")
                    rfw0_used = True
                    rfw0_port = (idx, ind)
                    dst_sock = "RFW0"
                else:
                    if ind != 0:
                        raise ValueError(f"Line {lineno}: RF_B (r32..63) does not support +ind")
                    if rfw1_used and rfw1_port != (idx - 32):
                        raise ValueError(f"Line {lineno}: exceeded 1 RF_B (RFW1) write port")
                    rfw1_used = True
                    rfw1_port = idx - 32
                    dst_sock = "RFW1"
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
                bus_order = sorted(avail_buses, key=lambda bb: 0 if (bb == 6 and d_sock.startswith("GCU0.TRIG_")) else 1)
                for b in bus_order:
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
                            if s_val[2] is not None:
                                port_range = (s_val[2],)
                            else:
                                port_range = (0, 1) if s_val[0] < 32 else (2, 3)
                            for p in port_range:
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

        if bundle_w == 64:
            fmt, bus_map, port_to_key = _solve_bundle_64(lineno, resolved_moves, imm_val, rfw0_port, rfw1_port)
            rfr0_idx = port_to_key.get(0, (0, 0, None))[0]
            rfr1_idx = port_to_key.get(1, (0, 0, None))[0]
            w0_idx = rfw0_port[0]

            word = 0
            word |= (fmt & 0x3) << 62
            word |= (lane & 0x3) << 60
            word |= (repeat & 0xF) << 56
            word |= (halt & 0x1) << 55
            word |= (rfr0_idx & 0x1F) << 50
            word |= (rfr1_idx & 0x1F) << 45
            word |= (w0_idx & 0x1F) << 40

            def bslot64_g2(b: int) -> int:
                g, s, d = bus_map.get(b, (0, 0, 0))
                g2 = _encode_g2(g) if s != 0 and d != 0 else 0
                return ((g2 & 0x3) << 8) | ((s & 0x7) << 5) | (d & 0x1F)

            if fmt == 0:
                g0, s0, d0 = bus_map.get(0, (0, 0, 0))
                word |= pack_move(g0, s0, d0, 5) << 29
                word |= bslot64_g2(1) << 19
                word |= (v_imm & ((1 << 19) - 1))
            elif fmt == 1:
                word |= bslot64_g2(0) << 30
                word |= bslot64_g2(1) << 20
                word |= bslot64_g2(2) << 10
                word |= bslot64_g2(3)
            elif fmt == 2:
                _, s0, d0 = bus_map.get(0, (0, 0, 0))
                word |= (((s0 & 0x7) << 5) | (d0 & 0x1F)) << 32
                word |= (v_imm & 0xFFFFFFFF)

            machine_words.append(word)
            continue

        if assigned is None:
            raise ValueError(f"Line {lineno}: could not schedule moves onto buses: {resolved_moves} (imm={imm_val})")

        fmt, bus_map, port_to_key = assigned
        rfr0_idx, rfr0_ind = port_to_key.get(0, (0, 0, None))[:2]
        rfr1_idx, rfr1_ind = port_to_key.get(1, (0, 0, None))[:2]
        rfr2_idx, _        = port_to_key.get(2, (32, 0, None))[:2]
        rfr3_idx, _        = port_to_key.get(3, (32, 0, None))[:2]

        # Build 128-bit word
        word = 0
        word |= (fmt & 0x3) << 126
        word |= (lane & 0x3) << 124
        word |= (repeat & 0xF) << 120
        word |= (halt & 0x1) << 119

        # Split Dual-Bank RF Index group [116:84]
        word |= (((rfr0_ind & 0x1) << 5) | (rfr0_idx & 0x1F)) << 111
        word |= (((rfr1_ind & 0x1) << 5) | (rfr1_idx & 0x1F)) << 105
        word |= ((rfr2_idx - 32) & 0x1F) << 100
        word |= ((rfr3_idx - 32) & 0x1F) << 95
        w0_idx, w0_ind = rfw0_port
        word |= (((w0_ind & 0x1) << 5) | (w0_idx & 0x1F)) << 89
        word |= (rfw1_port & 0x1F) << 84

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


def validate_lines_against_arch(lines: List[str], arch_path: Path) -> None:
    import json
    cfg = json.loads(arch_path.read_text())
    alu_n = int(cfg.get("alu_count", cfg.get("N_ALU_SWAR", 2)))
    lsu_n = int(cfg.get("lsu_count", cfg.get("N_LSU", 2)))
    shf_n = int(cfg.get("shift_count", cfg.get("N_SHIFT_PERM", 1)))
    mul_n = int(cfg.get("mul_count", cfg.get("N_MUL_DIV", 1)))
    div_en = bool(cfg.get("div_en", cfg.get("FU_DIV_EN", True)))
    bus_n = int(cfg.get("bus_count", cfg.get("NUM_BUSES", 8)))
    if bus_n > 8:
        raise ValueError(f"archfile bus_count={bus_n} exceeds 128-bit encoding max of 8 buses")
    for lineno, raw in enumerate(lines, 1):
        line = raw.split("#", 1)[0].strip()
        if not line or line.endswith(":"):
            continue
        if alu_n < 2 and "ALU1." in line:
            raise ValueError(f"Line {lineno}: archfile forbids ALU1 (alu_count={alu_n}): {line}")
        if lsu_n < 2 and "LSU1." in line:
            raise ValueError(f"Line {lineno}: archfile forbids LSU1 (lsu_count={lsu_n}): {line}")
        if shf_n == 0 and "SHIFT0." in line:
            raise ValueError(f"Line {lineno}: archfile forbids SHIFT0 (shift_count=0): {line}")
        if mul_n == 0 and "MUL0." in line:
            raise ValueError(f"Line {lineno}: archfile forbids MUL0 (mul_count=0): {line}")
        if (not div_en) and any(op in line for op in ("TRIG_DIV", "TRIG_REM")):
            raise ValueError(f"Line {lineno}: archfile forbids DIV/REM (div_en=false): {line}")


def main() -> int:
    ap = argparse.ArgumentParser(description="Mahoraga TTA-SWAR Assembler (64-bit / 128-bit bundles)")
    ap.add_argument("input", type=Path, help="Input .s assembly file")
    ap.add_argument("-o", "--output", type=Path, required=True, help="Output .hex file")
    ap.add_argument("--bin", type=Path, default=None, help="Optional raw binary output")
    ap.add_argument("--bundle-w", type=int, choices=[64, 128], default=128, help="Bundle width in bits (64 or 128)")
    ap.add_argument("--archfile", type=Path, default=None, help="Optional arch_resolved.json to validate FU/bus limits")
    args = ap.parse_args()

    lines = args.input.read_text().splitlines()
    if args.archfile is not None:
        validate_lines_against_arch(lines, args.archfile)
    words = assemble_lines(lines, bundle_w=args.bundle_w)

    args.output.parent.mkdir(parents=True, exist_ok=True)
    hex_w = args.bundle_w // 4
    args.output.write_text("\n".join(f"{w:0{hex_w}X}" for w in words) + "\n")

    if args.bin is not None:
        args.bin.parent.mkdir(parents=True, exist_ok=True)
        with args.bin.open("wb") as f:
            for w in words:
                f.write(w.to_bytes(args.bundle_w // 8, byteorder="little"))

    print(f"[mahoraga_asm] Assembled {len(words)} bundles -> {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
