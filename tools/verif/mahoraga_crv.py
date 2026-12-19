#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
UVM-style constrained-random & directed verification suite for Mahoraga.

Runs directly against GHDL (--std=08 -frelaxed) tb_mahoraga (including
G_STALL_STRESS=true) with sim/golden/mahoraga_sim.py as the cycle-exact
scoreboard and tools/trace_diff.py for cycle-by-cycle lockstep checking.

Suites:
  1. CRV Bundle Fuzzer (20 seeds x 220 legal 128-bit bundles)
  2. Hazard & Back-to-Back Pipeline Stress (PEXT, MUL/MAC/DOT, DIV/REM, RFW0+RFW1, BOOL_RF)
  3. LSU0/LSU1 Collision Suite (same-address B/H/W stores, priority, CSR_STATUS.LSU_WCOLL)
  4. Control-Flow + Stall Cross-Product (JUMP, CALL, TBL_JUMP, REPEAT 1..16 + 4 LFSR stall seeds)
  5. Indirect RF & Zero-Sink Stress (packed RF_IND + CSR_RF_SINK on/off)
"""
from __future__ import annotations

import argparse
import collections
import pathlib
import random
import subprocess
import sys
from typing import Dict, List, Set, Tuple

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "asm"))
import mahoraga_asm as masm  # noqa: E402

BUILD_DIR = ROOT / "build" / "verif"
WORK_DIR = ROOT / "build"

GUARDS = ["ALWAYS", "Z", "NZ", "B0", "NB0", "ANY", "NB1", "B1"]
LANES = ["1X32", "2X16", "4X8"]

ALU_OPS = [
    "ADD", "SUB", "ADD_SAT", "SUB_SAT", "MIN", "MAX",
    "AND", "OR", "XOR", "NOT", "CMP_EQ", "CMP_LTU", "CMP_LTS",
    "CMP_GTU", "CMP_GTS", "SELECT_MASK",
]
SHIFT_OPS = [
    "SLL", "SRL", "SRA", "ROL", "ROR", "BEXT", "BINS", "PEXT",
    "BSWAP", "SHUFFLE", "ZIP", "UNZIP", "POPCNT", "CLZ", "FIRST_MATCH",
]
MUL_OPS = [
    "MUL", "MULH", "MULHU", "MULHSU", "MAC", "DOT",
    "DIV", "DIVU", "REM", "REMU",
]
LSU_LD_OPS = ["LD_B", "LD_BU", "LD_H", "LD_HU", "LD_W"]
LSU_ST_OPS = ["ST_B", "ST_H", "ST_W"]


def _guard_prefix(g: str) -> str:
    return "" if g == "ALWAYS" else f"{g}?"


def _fmt_of_hex(hx: str) -> int:
    val = int(hx.strip(), 16)
    return (val >> 126) & 0x3


def _run(cmd: List[str], check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=check)


def _assemble(name: str, lines: List[str]) -> Tuple[pathlib.Path, pathlib.Path]:
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    s_path = BUILD_DIR / f"{name}.s"
    h_path = BUILD_DIR / f"{name}.hex"
    s_path.write_text("\n".join(lines) + "\n")
    res = _run([sys.executable, str(ROOT / "tools/asm/mahoraga_asm.py"), str(s_path), "-o", str(h_path)], check=False)
    if res.returncode != 0:
        raise RuntimeError(f"Assembler failed on {name}: {res.stderr.strip() or res.stdout.strip()}")
    return s_path, h_path


def _parse_bundle_coverage(
    lines: List[str], hex_path: pathlib.Path, cov: Dict[str, collections.Counter]
) -> None:
    for hx in hex_path.read_text().splitlines():
        hx = hx.strip()
        if not hx:
            continue
        cov["fmt"][f"FMT={_fmt_of_hex(hx):02b}"] += 1

    for raw in lines:
        line = raw.split("#", 1)[0].strip()
        if not line or line.endswith(":"):
            continue
        if line.startswith("LANE="):
            toks = [t.strip() for t in line.split(";")]
            cov["lane"][toks[0].split("=", 1)[1].upper()] += 1
            moves = toks[1:]
        elif line == "NOP" or line == "HALT":
            continue
        else:
            cov["lane"]["1X32"] += 1
            moves = [t.strip() for t in line.split(";")]
        for mv in moves:
            if not mv or mv in ("NOP", "HALT"):
                continue
            if mv.startswith("REPEAT="):
                cov["ctrl"]["REPEAT"] += 1
                continue
            if "?" in mv:
                g, rest = mv.split("?", 1)
                cov["guard"][g.strip().upper()] += 1
            else:
                cov["guard"]["ALWAYS"] += 1
                rest = mv
            if "->" not in rest:
                continue
            _, dst = [x.strip() for x in rest.split("->", 1)]
            du = dst.upper()
            if du.startswith("ALU0.TRIG_"):
                cov["alu"][du.split("TRIG_", 1)[1]] += 1
                cov["fu"]["ALU0"] += 1
            elif du.startswith("ALU1.TRIG_"):
                cov["alu"][du.split("TRIG_", 1)[1]] += 1
                cov["fu"]["ALU1"] += 1
            elif du.startswith("SHIFT0.TRIG_"):
                cov["shift"][du.split("TRIG_", 1)[1]] += 1
                cov["fu"]["SHIFT0"] += 1
            elif du.startswith("MUL0.TRIG_"):
                cov["mul"][du.split("TRIG_", 1)[1]] += 1
                cov["fu"]["MUL0"] += 1
            elif du.startswith("LSU0.TRIG_"):
                cov["lsu"][du.split("TRIG_", 1)[1]] += 1
                cov["fu"]["LSU0"] += 1
            elif du.startswith("LSU1.TRIG_"):
                cov["lsu"][du.split("TRIG_", 1)[1]] += 1
                cov["fu"]["LSU1"] += 1
            elif du.startswith("GCU0.TRIG_"):
                op = du.split("TRIG_", 1)[1]
                cov["ctrl"][op] += 1
                cov["fu"]["GCU0"] += 1
            elif du in ("B0", "B1"):
                cov["rf"]["BOOL_RF"] += 1
            elif du == "RF_IND":
                cov["rf"]["RF_IND"] += 1
            elif du.startswith("R") and du[1:].isdigit():
                idx = int(du[1:])
                cov["rf"]["RFW0" if idx < 32 else "RFW1"] += 1


def _parse_stall_coverage(trace_path: pathlib.Path, cov: Dict[str, collections.Counter]) -> None:
    if not trace_path.exists():
        return
    for line in trace_path.read_text().splitlines():
        if "LSU_WCOLL" in line:
            cov["events"]["LSU_WCOLL"] += 1
        # Check stall/mem telemetry fields if present
        if "MEMWE0=1" in line and "MEMWE1=1" in line:
            cov["events"]["DUAL_MEM_WRITE"] += 1


def _run_lockstep(
    name: str,
    hex_path: pathlib.Path,
    max_cycles: int = 8000,
    stall_stress: bool = False,
    stall_seed: int = 0xACE1,
    expect_dmem0: int | None = None,
    alu_lat: int = 2,
) -> Tuple[bool, int, str]:
    rtl_trace = BUILD_DIR / f"{name}_rtl.txt"
    gld_trace = BUILD_DIR / f"{name}_gld.txt"

    cmd = [
        "ghdl", "-r", "--std=08", "-frelaxed",
        f"--workdir={WORK_DIR}", "tb_mahoraga",
        f"-gG_IMEM_FILE={hex_path}",
        f"-gG_TRACE_FILE={rtl_trace}",
        f"-gG_MAX_CYCLES={max_cycles}",
        f"-gG_ALU_LATENCY={alu_lat}",
    ]
    if stall_stress:
        cmd.extend(["-gG_STALL_STRESS=true", f"-gG_STALL_SEED={stall_seed}"])
    res = _run(cmd, check=False)
    if res.returncode != 0:
        return False, 0, f"GHDL rc={res.returncode}: {res.stderr.strip()[:200]}"

    sim_cmd = [
        sys.executable, str(ROOT / "sim/golden/mahoraga_sim.py"),
        str(hex_path), "-t", str(gld_trace), "--max-cycles", str(max_cycles),
        "--alu-lat", str(alu_lat),
    ]
    sres = _run(sim_cmd, check=False)
    if sres.returncode != 0:
        return False, 0, f"SIM rc={sres.returncode}: {sres.stderr.strip()[:200]}"

    if not stall_stress:
        dres = _run([sys.executable, str(ROOT / "tools/trace_diff.py"), str(rtl_trace), str(gld_trace)], check=False)
        if dres.returncode != 0:
            return False, 0, f"DIFF FAIL: {dres.stdout.strip()}"
        n_lines = sum(1 for ln in gld_trace.read_text().splitlines() if ln.strip() and not ln.startswith("#"))
        if expect_dmem0 is not None and f"dmem[0]=0x{expect_dmem0:08X}" not in sres.stdout:
            return False, n_lines, f"CHECKSUM MISMATCH: {sres.stdout.strip()}"
        return True, n_lines, "LOCKSTEP PASS"

    # Under stall stress, compare all VAL=1 retired bundles against zero-stall golden trace
    def _val1(path: pathlib.Path) -> List[str]:
        out = []
        for ln in path.read_text().splitlines():
            if "VAL=1" in ln:
                # Strip cycle prefix "C=0000123 "
                parts = ln.split(" ", 1)
                out.append(parts[1].strip() if len(parts) > 1 else ln.strip())
        return out

    rv = _val1(rtl_trace)
    gv = _val1(gld_trace)
    if rv != gv:
        for idx, (a, b) in enumerate(zip(rv, gv)):
            if a != b:
                return False, idx, f"STALL MISMATCH @{idx}: RTL={a[:90]} | GLD={b[:90]}"
        return False, min(len(rv), len(gv)), f"STALL LEN MISMATCH: RTL={len(rv)} GLD={len(gv)}"
    return True, len(rv), f"STALL-STRESS PASS (seed={stall_seed}, {len(rv)} valid bundles)"


def gen_crv_bundle(seed: int, n_blocks: int = 44) -> List[str]:
    rng = random.Random(seed)
    lines = [
        f"# CRV bundle fuzzer seed={seed}",
        # Seed registers r0..r15 and r32..r39 with varied values
        "IMM(0x13572468) -> r1",
        "IMM(0x80000000) -> r2",
        "IMM(0x00FF0F05) -> r3",
        "IMM(0xFFFFFFFF) -> r4",
        "IMM(0) -> r5",
        "IMM(1) -> r6",
        "IMM(4) -> r7",
        "IMM(0x12345678) -> r32",
        "IMM(0x0F0F0F0F) -> r33",
        "IMM(0x00000020) -> r34",
        "IMM(0x00000040) -> r35",
        "IMM(0x5A5AA5A5) -> r36",
        "IMM(0x00010002) -> r37",
        "IMM(0x00000100) -> r38",
        "IMM(0x00000007) -> r39",
        "IMM(1) -> B0",
        "IMM(0) -> B1",
        # Initialize safe DMEM base words (0x100..0x13C)
        "r38 -> LSU0.ADDR; r1 -> LSU0.WDATA; IMM(0) -> LSU0.TRIG_ST_W",
        "NOP",
        "NOP",
    ]
    for _ in range(n_blocks):
        lane = rng.choice(LANES)
        guard = rng.choice(GUARDS)
        gp = _guard_prefix(guard)
        r_a = f"r{rng.randint(1, 7)}"
        r_b = f"r{rng.randint(32, 39)}"
        alu0_op = rng.choice(ALU_OPS)
        alu1_op = rng.choice(ALU_OPS)
        sh_op = rng.choice(SHIFT_OPS)
        mul_op = rng.choice(MUL_OPS)
        cat = rng.randrange(5)
        if cat == 0:
            # Dual ALU + lane mode + FMT=00/01
            lines.append(f"LANE={lane}; {r_a} -> ALU0.A; {r_b} -> ALU1.A")
            if rng.random() < 0.35:
                # FMT=01 inline LUT constant
                imm = rng.choice([0, 1, 4, -1])
                lines.append(f"LANE={lane}; {gp}IMM({imm}) -> ALU0.TRIG_{alu0_op}; {gp}IMM({imm}) -> ALU1.TRIG_{alu1_op}")
            else:
                lines.append(f"LANE={lane}; {gp}{r_b} -> ALU0.TRIG_{alu0_op}; {gp}{r_a} -> ALU1.TRIG_{alu1_op}")
            lines.append("NOP")
            dst_a = f"r{rng.randint(8, 15)}"
            dst_b = f"r{rng.randint(40, 47)}"
            lines.append(f"ALU0.RES -> {dst_a}; ALU1.RES -> {dst_b}")
            lines.append(f"ALU0.RES -> B0; ALU1.RES -> B1")
        elif cat == 1:
            # SHIFT0 + PEXT + FMT=10 32-bit immediate
            imm32 = rng.randint(0, 0xFFFFFFFF)
            lines.append(f"IMM(0x{imm32:08X}) -> r8")
            lines.append(f"LANE={lane}; r8 -> SHIFT0.A; {r_b} -> SHIFT0.C")
            lines.append(f"LANE={lane}; {gp}{r_a} -> SHIFT0.TRIG_{sh_op}")
            lines.append("NOP")
            if sh_op == "PEXT":
                lines.append("NOP")
            lines.append(f"SHIFT0.RES -> r{rng.randint(8, 15)}; SHIFT0.RES -> r{rng.randint(40, 47)}")
        elif cat == 2:
            # MUL0 (MUL/MAC/DOT/DIV/REM)
            lines.append(f"LANE={lane}; {r_a} -> MUL0.A")
            lines.append(f"LANE={lane}; {gp}{r_b} -> MUL0.TRIG_{mul_op}")
            wait = 34 if mul_op in ("DIV", "DIVU", "REM", "REMU") else 3
            for _w in range(wait):
                lines.append("NOP")
            lines.append(f"MUL0.RES -> r{rng.randint(8, 15)}")
        elif cat == 3:
            # LSU0 + LSU1 safe aligned accesses
            addr0 = 0x100 + 4 * rng.randint(0, 15)
            addr1 = 0x140 + 4 * rng.randint(0, 15)
            ld_op = rng.choice(LSU_LD_OPS)
            st_op = rng.choice(LSU_ST_OPS)
            lines.append(f"IMM({addr0}) -> LSU0.ADDR; {r_a} -> LSU0.WDATA")
            lines.append(f"IMM({addr1}) -> LSU1.ADDR")
            lines.append(f"{gp}IMM(0) -> LSU0.TRIG_{st_op}; {gp}IMM(0) -> LSU1.TRIG_{ld_op}")
            lines.append("NOP")
            lines.append("NOP")
            lines.append(f"LSU1.RDATA -> r{rng.randint(40, 47)}")
        else:
            # FMT=01 inline LUT constants + multi-bus simultaneous RFW0/RFW1 + guard toggle
            imm = rng.choice([0, 1, 4, -1])
            lines.append(f"{gp}IMM({imm}) -> r{rng.randint(8, 15)}; {r_b} -> r{rng.randint(40, 47)}; {r_a} -> B0")
            lines.append(f"B0?IMM(1) -> B1")
            lines.append(f"NB0?IMM(0) -> B1")
    lines.append("NOP")
    lines.append("HALT")
    return lines


def gen_hazard_suite() -> List[str]:
    return [
        "# Hazard & Back-to-Back Pipeline Stress",
        "IMM(0xAAAAAAAA) -> r1",
        "IMM(0x55555555) -> r2",
        "IMM(0x12345678) -> r3",
        "IMM(0x80000000) -> r4",
        "IMM(0xFFFFFFFF) -> r5",
        "IMM(0) -> r6",
        "IMM(7) -> r32",
        "IMM(9) -> r33",
        # Back-to-back PEXT
        "r3 -> SHIFT0.A",
        "r1 -> SHIFT0.TRIG_PEXT",
        "r2 -> SHIFT0.TRIG_PEXT",
        "NOP",
        "SHIFT0.RES -> r8",
        "SHIFT0.RES -> r9",
        # Back-to-back MUL / MAC / DOT
        "r32 -> MUL0.A",
        "r33 -> MUL0.TRIG_MUL",
        "r33 -> MUL0.TRIG_MAC",
        "r3 -> MUL0.A",
        "LANE=4X8; r1 -> MUL0.TRIG_DOT",
        "NOP",
        "MUL0.RES -> r10",
        "MUL0.RES -> r11",
        "MUL0.RES -> r12",
        # Non-trapping DIV/REM edge cases (div-by-zero, INT_MIN / -1)
        "r3 -> MUL0.A",
        "r6 -> MUL0.TRIG_DIV",
        *["NOP"] * 34,
        "MUL0.RES -> r13",
        "r4 -> MUL0.A",
        "r5 -> MUL0.TRIG_DIV",
        *["NOP"] * 34,
        "MUL0.RES -> r14",
        "r4 -> MUL0.A",
        "r5 -> MUL0.TRIG_REM",
        *["NOP"] * 34,
        "MUL0.RES -> r15",
        # Simultaneous RFW0 + RFW1 + BOOL_RF RAW/WAW
        "IMM(1) -> r16; IMM(1) -> B0",
        "IMM(4) -> r40",
        "B0?IMM(0) -> B1",
        "IMM(0) -> ALU0.A; IMM(0) -> ALU0.TRIG_CMP_EQ",
        "NOP",
        "Z?ALU0.RES -> B0",
        "NZ?IMM(1) -> B0",
        "B0?r16 -> r17; NB1?r40 -> r41",
        "NOP",
        "HALT",
    ]


def gen_lsu_collision_suite() -> List[str]:
    return [
        "# LSU0/LSU1 Same-Address Collision Suite",
        "IMM(0x200) -> r1",
        "IMM(0x11223344) -> r2",
        "IMM(0xAABBCCDD) -> r32",
        # Simultaneous same-address word store (LSU0 must win)
        "r1 -> LSU0.ADDR; r1 -> LSU1.ADDR",
        "r2 -> LSU0.WDATA; r32 -> LSU1.WDATA",
        "IMM(0) -> LSU0.TRIG_ST_W; IMM(0) -> LSU1.TRIG_ST_W",
        "NOP",
        "NOP",
        # Read back word at 0x200 -> must equal 0x11223344
        "r1 -> LSU0.ADDR; IMM(0) -> LSU0.TRIG_LD_W",
        "NOP",
        "NOP",
        "LSU0.RDATA -> r10",
        # Store result to dmem[0]
        "IMM(0) -> LSU0.ADDR; r10 -> LSU0.WDATA; IMM(0) -> LSU0.TRIG_ST_W",
        # Simultaneous same-address byte/halfword store
        "r1 -> LSU0.ADDR; r1 -> LSU1.ADDR",
        "IMM(0x55) -> LSU0.WDATA",
        "IMM(0x99) -> LSU1.WDATA",
        "IMM(0) -> LSU0.TRIG_ST_B; IMM(0) -> LSU1.TRIG_ST_B",
        "NOP",
        "NOP",
        # Read CSR_STATUS (addr 0x00) to verify sticky LSU_WCOLL bit is latched
        "IMM(0) -> GCU0.TRIG_CSR_RD",
        "NOP",
        "GCU0.CSR -> r11",
        "IMM(4) -> LSU0.ADDR; r11 -> LSU0.WDATA",
        "IMM(0) -> LSU0.TRIG_ST_W",
        "NOP",
        "NOP",
        "HALT",
    ]


def gen_ctrl_stall_suite() -> List[str]:
    return [
        "# Control-Flow + Stall Cross-Product (JUMP, CALL, TBL_JUMP, REPEAT 1..16)",
        "IMM(0) -> r1",
        "IMM(1) -> r2",
        "IMM(0) -> r3",
        # REPEAT loop (16 iterations)
        "REPEAT=16; r1 -> ALU0.A; r2 -> ALU0.TRIG_ADD",
        "NOP",
        "ALU0.RES -> r4",
        # CALL subroutine
        "IMM(sub_fn) -> GCU0.TRIG_CALL",
        "NOP",
        # Conditional JUMP
        "IMM(1) -> B0",
        "B0?IMM(after_jmp) -> GCU0.TRIG_JUMP",
        "NOP",
        "IMM(0xDEAD) -> r5",
        "after_jmp:",
        # TBL_JUMP
        "IMM(tbl_base) -> GCU0.TRIG_TBL_BASE",
        "IMM(1) -> GCU0.TRIG_TBL_JUMP",
        "NOP",
        "tbl_base:",
        "IMM(t_ok) -> GCU0.TRIG_JUMP",
        "NOP",
        "IMM(t_ok) -> GCU0.TRIG_JUMP",
        "NOP",
        "t_ok:",
        "IMM(0) -> LSU0.ADDR; r4 -> LSU0.WDATA; IMM(0) -> LSU0.TRIG_ST_W",
        "NOP",
        "NOP",
        "HALT",
        "sub_fn:",
        "IMM(0x10) -> ALU1.A; r4 -> ALU1.TRIG_ADD",
        "NOP",
        "ALU1.RES -> r6",
        "IMM(2) -> GCU0.TRIG_CSR_RD",
        "NOP",
        "GCU0.CSR -> r7",
        "r7 -> GCU0.TRIG_JUMP",
        "NOP",
    ]


def gen_indirect_sink_suite() -> List[str]:
    return [
        "# Indirect RF (RF_IND) & CSR_RF_SINK Stress",
        "IMM(0x11111111) -> r10",
        "IMM(0x22222222) -> r11",
        "IMM(0x33333333) -> r12",
        "IMM(0x44444444) -> r13",
        # RF_IND packed offsets: w=1, r0=2, r1=3 -> (1 | (2<<5) | (3<<10))
        "IMM(0x00000C41) -> RF_IND",
        "RFR1[ind] -> ALU0.A",
        "RFR0[ind] -> ALU0.TRIG_ADD",
        "NOP",
        "ALU0.RES -> r20",
        # Enable CSR_RF_SINK (addr 0x03) on index 10: EN=1 (bit 6) | 10 = 74
        "IMM(74) -> GCU0.A",
        "IMM(3) -> GCU0.TRIG_CSR_WR",
        "IMM(0xCAFEBABE) -> r10",
        "r10 -> r21",
        # Disable CSR_RF_SINK -> normal writes resume
        "IMM(0) -> GCU0.A",
        "IMM(3) -> GCU0.TRIG_CSR_WR",
        "IMM(0x55667788) -> r10",
        "r10 -> r22",
        "IMM(0) -> LSU0.ADDR; r22 -> LSU0.WDATA; IMM(0) -> LSU0.TRIG_ST_W",
        "NOP",
        "NOP",
        "HALT",
    ]


def _print_coverage(cov: Dict[str, collections.Counter]) -> None:
    print("\n=== Functional Coverage Summary ===")
    groups = [
        ("FMT", cov["fmt"], ["FMT=00", "FMT=01", "FMT=10"]),
        ("Guards", cov["guard"], GUARDS),
        ("LANE Modes", cov["lane"], LANES),
        ("FUs", cov["fu"], ["ALU0", "ALU1", "SHIFT0", "MUL0", "LSU0", "LSU1", "GCU0"]),
        ("ALU Ops", cov["alu"], ALU_OPS),
        ("SHIFT Ops", cov["shift"], SHIFT_OPS),
        ("MUL/DIV Ops", cov["mul"], MUL_OPS),
        ("LSU Ops", cov["lsu"], LSU_LD_OPS + LSU_ST_OPS),
        ("Control/RF", cov["ctrl"] + cov["rf"], ["JUMP", "CALL", "TBL_BASE", "TBL_JUMP", "REPEAT", "RFW0", "RFW1", "BOOL_RF", "RF_IND"]),
    ]
    for title, ctr, expected in groups:
        hit = sum(1 for k in expected if ctr[k] > 0)
        pct = 100.0 * hit / max(1, len(expected))
        missing = [k for k in expected if ctr[k] == 0]
        miss_str = f" | missing={missing}" if missing else ""
        print(f"  {title:12s}: {hit:2d}/{len(expected):2d} ({pct:5.1f}%){miss_str}")


def main() -> int:
    ap = argparse.ArgumentParser(description="Mahoraga UVM-style CRV & directed verification suite")
    ap.add_argument("--seeds", type=int, default=20, help="Number of CRV bundle fuzzer seeds")
    ap.add_argument("--blocks", type=int, default=44, help="Blocks per CRV seed")
    ap.add_argument("--alu-lat", type=int, choices=[1, 2], default=2, help="ALU_SWAR pipeline latency (1 or 2 cycles)")
    args = ap.parse_args()

    cov: Dict[str, collections.Counter] = collections.defaultdict(collections.Counter)
    total_tests = 0
    passed_tests = 0
    total_bundles_checked = 0
    failures: List[str] = []

    def run_case(name: str, lines: List[str], stall_stress: bool = False, stall_seed: int = 0xACE1, expect_dmem0: int | None = None, max_cycles: int = 8000) -> None:
        nonlocal total_tests, passed_tests, total_bundles_checked
        total_tests += 1
        _, hex_path = _assemble(name, lines)
        _parse_bundle_coverage(lines, hex_path, cov)
        ok, n_cyc, msg = _run_lockstep(
            name, hex_path, max_cycles=max_cycles,
            stall_stress=stall_stress, stall_seed=stall_seed, expect_dmem0=expect_dmem0,
            alu_lat=args.alu_lat,
        )
        _parse_stall_coverage(BUILD_DIR / f"{name}_rtl.txt", cov)
        total_bundles_checked += n_cyc
        if ok:
            passed_tests += 1
        else:
            failures.append(f"{name}: {msg}")
            print(f"[verif] FAIL {name}: {msg}")

    # 1. CRV Bundle Fuzzer (N seeds)
    print(f"[verif] Suite 1: CRV Bundle Fuzzer ({args.seeds} seeds x {args.blocks} blocks)...")
    for s in range(1, args.seeds + 1):
        seed = 1000 + s * 37
        run_case(f"crv_s{seed}", gen_crv_bundle(seed, args.blocks))

    # 2. Hazard & Back-to-Back Pipeline Stress
    print("[verif] Suite 2: Hazard & Back-to-Back Pipeline Stress...")
    run_case("hazard_b2b", gen_hazard_suite())

    # 3. LSU0/LSU1 Collision Suite
    print("[verif] Suite 3: LSU0/LSU1 Collision Suite...")
    run_case("lsu_collision", gen_lsu_collision_suite(), expect_dmem0=0x11223344)

    # 4. Control-Flow + Stall Cross-Product (4 LFSR seeds)
    print("[verif] Suite 4: Control-Flow + Stall Cross-Product (4 LFSR seeds)...")
    cf_lines = gen_ctrl_stall_suite()
    run_case("ctrl_nostall", cf_lines, expect_dmem0=0x00000001)
    for st_seed in (0xACE1, 0x55AA, 0x1234, 0xBEEF):
        run_case(f"ctrl_stall_{st_seed:04x}", cf_lines, stall_stress=True, stall_seed=st_seed, max_cycles=12000)

    # 5. Indirect RF & Zero-Sink Stress
    print("[verif] Suite 5: Indirect RF & Zero-Sink Stress...")
    run_case("indirect_sink", gen_indirect_sink_suite(), expect_dmem0=0x55667788)

    _print_coverage(cov)
    print(f"\n[verif] SUMMARY: {passed_tests}/{total_tests} suites PASS | {total_bundles_checked} cycles/bundles verified")
    if failures:
        print("[verif] FAILURES:")
        for f in failures:
            print(f"  - {f}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
