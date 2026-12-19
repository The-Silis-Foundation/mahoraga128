#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run G_MMU_EN Sv32 MMU/TLB lockstep verification across ALU latency 1/2 and stall stress."""
from __future__ import annotations

import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
ASM_FILE = ROOT / "sw" / "tests" / "test_mmu_sv32.s"
HEX_FILE = BUILD / "test_mmu_sv32.hex"
DMEM_FILE = BUILD / "test_mmu_sv32_dmem.hex"
EXPECT_DMEM0 = "0xB0070005"


def build_sv32_dmem(path: pathlib.Path) -> None:
    """Populate 4096-word DMEM with Sv32 L1 (@0x1000) and L0 (@0x2000) page tables."""
    dmem = [0] * 4096
    # L1 @ 0x1000 (word index 0x400):
    #   VPN[1]=0: 4 MiB megapage PA=0x00000000, V|R|W|X|A|D (0xCF, U=0 kernel text/data)
    dmem[0x400 + 0] = (0 << 10) | 0xCF
    #   VPN[1]=1: pointer to L0 @ 0x2000 (PPN=2), V (0x01)
    dmem[0x400 + 1] = (2 << 10) | 0x01
    # L0 @ 0x2000 (word index 0x800):
    #   VPN[0]=0 (VA 0x00400000): S-mode RW -> PA 0x3000 (PPN=3), V|R|W|A|D (0xC7)
    dmem[0x800 + 0] = (3 << 10) | 0xC7
    #   VPN[0]=1 (VA 0x00401000): U+S RO    -> PA 0x3000 (PPN=3), V|R|U|A|D (0xD3)
    dmem[0x800 + 1] = (3 << 10) | 0xD3
    #   VPN[0]=2 (VA 0x00402000): U-mode RW -> PA 0x3000 (PPN=3), V|R|W|U|A|D (0xD7)
    dmem[0x800 + 2] = (3 << 10) | 0xD7
    path.write_text("\n".join(f"{w:08X}" for w in dmem) + "\n")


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
        print(f"[test-mmu] ASM FAIL: {r_asm.stderr.strip()}")
        return 1
    print(r_asm.stdout.strip())
    build_sv32_dmem(DMEM_FILE)

    cases = [
        (2, False, 0xACE1),
        (1, False, 0xACE1),
        (2, True,  0xACE1),
        (1, True,  0x55AA),
    ]
    for alu_lat, stall, seed in cases:
        tag = f"mmu_lat{alu_lat}_{'stall' if stall else 'nostall'}"
        rtl_tr = BUILD / f"{tag}_rtl.txt"
        gld_tr = BUILD / f"{tag}_gld.txt"
        ghdl_cmd = [
            "ghdl", "-r", "--std=08", "-frelaxed", f"--workdir={BUILD}", "tb_mahoraga",
            f"-gG_IMEM_FILE={HEX_FILE}",
            f"-gG_DMEM_FILE={DMEM_FILE}",
            f"-gG_TRACE_FILE={rtl_tr}",
            "-gG_MAX_CYCLES=5000",
            f"-gG_ALU_LATENCY={alu_lat}",
            "-gG_PRIV_EN=true",
            "-gG_MMU_EN=true",
        ]
        if stall:
            ghdl_cmd += ["-gG_STALL_STRESS=true", f"-gG_STALL_SEED={seed}"]
        r1 = subprocess.run(ghdl_cmd, capture_output=True, text=True)
        if r1.returncode != 0:
            print(f"[test-mmu] {tag} GHDL FAIL: {r1.stderr.strip()}")
            return 1

        sim_cmd = [
            sys.executable, str(ROOT / "sim/golden/mahoraga_sim.py"),
            str(HEX_FILE), "--dmem", str(DMEM_FILE), "-t", str(gld_tr),
            "--max-cycles", "5000",
            "--alu-lat", str(alu_lat),
            "--mmu",
        ]
        r2 = subprocess.run(sim_cmd, capture_output=True, text=True)
        if r2.returncode != 0:
            print(f"[test-mmu] {tag} SIM FAIL: {r2.stderr.strip()}")
            return 1
        if f"dmem[0]={EXPECT_DMEM0}" not in r2.stdout:
            print(f"[test-mmu] {tag} CHECKSUM FAIL: {r2.stdout.strip()} (expected {EXPECT_DMEM0})")
            return 1

        if not stall:
            r3 = subprocess.run(
                [sys.executable, str(ROOT / "tools/trace_diff.py"), str(rtl_tr), str(gld_tr)],
                capture_output=True, text=True,
            )
            if r3.returncode != 0:
                print(f"[test-mmu] {tag} DIFF FAIL:\n{r3.stdout.strip()}")
                return 1
            print(f"[test-mmu] {tag}: PASS | {r3.stdout.strip()} | dmem[0]={EXPECT_DMEM0}")
        else:
            rv = val1_bundles(rtl_tr)
            gv = val1_bundles(gld_tr)
            if rv != gv:
                for idx, (a, b) in enumerate(zip(rv, gv)):
                    if a != b:
                        print(f"[test-mmu] {tag} STALL VAL=1 DIFF at #{idx}:\n  RTL: {a}\n  GLD: {b}")
                        break
                return 1
            print(f"[test-mmu] {tag}: PASS | {len(rv)} VAL=1 bundles matched | dmem[0]={EXPECT_DMEM0}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
