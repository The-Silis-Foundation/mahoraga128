#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run G_PRIV_EN privilege/trap lockstep verification across ALU latency 1/2 and stall stress."""
from __future__ import annotations

import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools" / "asm"))
import mahoraga_asm as masm  # noqa: E402

BUILD = ROOT / "build"
ASM_FILE = ROOT / "sw" / "tests" / "test_priv_traps.s"
HEX_FILE = BUILD / "test_priv_traps.hex"
EXPECT_DMEM0 = "0xCAFE0004"


def find_label_pcs(asm_path: pathlib.Path) -> dict[str, int]:
    """Compute exact byte PC of each label using Mahoraga's 16-byte bundle stride."""
    labels: dict[str, int] = {}
    pc = 0
    for raw in asm_path.read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        while ":" in line:
            lbl, rest = line.split(":", 1)
            labels[lbl.strip()] = pc
            line = rest.strip()
        if line:
            pc += 16
    return labels


def val1_bundles(trace_path: pathlib.Path) -> list[str]:
    out: list[str] = []
    for ln in trace_path.read_text().splitlines():
        if "VAL=1" in ln:
            parts = ln.split(" ", 1)
            out.append(parts[1] if len(parts) == 2 else ln)
    return out


def main() -> int:
    BUILD.mkdir(parents=True, exist_ok=True)
    r_asm = subprocess.run(
        [sys.executable, str(ROOT / "tools/asm/mahoraga_asm.py"), str(ASM_FILE), "-o", str(HEX_FILE)],
        capture_output=True, text=True,
    )
    if r_asm.returncode != 0:
        print(f"[test-priv] ASM FAIL: {r_asm.stderr.strip()}")
        return 1
    print(r_asm.stdout.strip())

    lbls = find_label_pcs(ASM_FILE)
    fault_pc = lbls["fault_bundle"]
    irq_pc = lbls["irq_bundle"]
    print(f"[test-priv] fault_bundle PC=0x{fault_pc:08X} | irq_bundle PC=0x{irq_pc:08X}")

    cases = [
        (2, False, 0xACE1),
        (1, False, 0xACE1),
        (2, True,  0xACE1),
        (1, True,  0x55AA),
    ]
    for alu_lat, stall, seed in cases:
        tag = f"priv_lat{alu_lat}_{'stall' if stall else 'nostall'}"
        rtl_tr = BUILD / f"{tag}_rtl.txt"
        gld_tr = BUILD / f"{tag}_gld.txt"
        ghdl_cmd = [
            "ghdl", "-r", "--std=08", "-frelaxed", f"--workdir={BUILD}", "tb_mahoraga",
            f"-gG_IMEM_FILE={HEX_FILE}",
            f"-gG_TRACE_FILE={rtl_tr}",
            "-gG_MAX_CYCLES=4000",
            f"-gG_ALU_LATENCY={alu_lat}",
            "-gG_PRIV_EN=true",
            f"-gG_FAULT_PC={fault_pc}",
            f"-gG_IRQ_PC={irq_pc}",
        ]
        if stall:
            ghdl_cmd += ["-gG_STALL_STRESS=true", f"-gG_STALL_SEED={seed}"]
        r1 = subprocess.run(ghdl_cmd, capture_output=True, text=True)
        if r1.returncode != 0:
            print(f"[test-priv] {tag} GHDL FAIL: {r1.stderr.strip()}")
            return 1

        sim_cmd = [
            sys.executable, str(ROOT / "sim/golden/mahoraga_sim.py"),
            str(HEX_FILE), "-t", str(gld_tr),
            "--max-cycles", "4000",
            "--alu-lat", str(alu_lat),
            "--priv",
            "--fault-pc", hex(fault_pc),
            "--irq-pc", hex(irq_pc),
        ]
        r2 = subprocess.run(sim_cmd, capture_output=True, text=True)
        if r2.returncode != 0:
            print(f"[test-priv] {tag} SIM FAIL: {r2.stderr.strip()}")
            return 1
        if f"dmem[0]={EXPECT_DMEM0}" not in r2.stdout:
            print(f"[test-priv] {tag} CHECKSUM FAIL: {r2.stdout.strip()} (expected {EXPECT_DMEM0})")
            return 1

        if not stall:
            r3 = subprocess.run(
                [sys.executable, str(ROOT / "tools/trace_diff.py"), str(rtl_tr), str(gld_tr)],
                capture_output=True, text=True,
            )
            if r3.returncode != 0:
                print(f"[test-priv] {tag} DIFF FAIL:\n{r3.stdout.strip()}")
                return 1
            print(f"[test-priv] {tag}: PASS | {r3.stdout.strip()} | dmem[0]={EXPECT_DMEM0}")
        else:
            rv = val1_bundles(rtl_tr)
            gv = val1_bundles(gld_tr)
            if rv != gv:
                for idx, (a, b) in enumerate(zip(rv, gv)):
                    if a != b:
                        print(f"[test-priv] {tag} STALL VAL=1 DIFF at #{idx}:\n  RTL: {a}\n  GLD: {b}")
                        break
                return 1
            print(f"[test-priv] {tag}: PASS | {len(rv)} VAL=1 bundles matched | dmem[0]={EXPECT_DMEM0}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
