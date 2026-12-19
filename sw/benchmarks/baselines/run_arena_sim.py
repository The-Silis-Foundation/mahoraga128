#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Mahoraga v0 - 4-Core Fair Performance Arena Runner
Cores: Mahoraga v0, PicoRV32 (RV32IM), NEORV32 (RV32IM), GEMMrv32 (RV32IM+CFS)
"""
from __future__ import annotations
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Dict, Tuple

REPO_ROOT = Path(__file__).resolve().parents[3]
ARENA_DIR = REPO_ROOT / "build" / "arena"
GEMMRV32_RTL = REPO_ROOT.parent / "GEMMrv32" / "rtl" / "core"
PICORV32_V = REPO_ROOT / "build" / "arena_refs" / "picorv32" / "picorv32.v"

GOLDEN = {
    "scalar_control":   0x5E26A02F,
    "fast_math":        0xF87F43EC,
    "bitmanip_wire":    0x9A3321D4,
    "swar_pixel_blend": 0x28ECB71A,
    "swar_fir16":       0x3B8038A1,
    "crypto_chacha":    0x9F8E8DF5,
    "int8_gemm8x8":     0x53E18282,
    "int8_gemm32x32":   0xFFC3F76F,
    "fp32_matmul8x8":   0x8FA985FD,
}
ID_TO_NAME = {
    1: "scalar_control",
    2: "fast_math",
    3: "bitmanip_wire",
    4: "swar_pixel_blend",
    5: "swar_fir16",
    6: "crypto_chacha",
    7: "int8_gemm8x8",
    8: "int8_gemm32x32",
    9: "fp32_matmul8x8",
}


def make_neorv32_imem_vhd(bin_path: Path, out_vhd: Path) -> None:
    raw = bin_path.read_bytes()
    while len(raw) % 4 != 0:
        raw += b"\x00"
    words = [int.from_bytes(raw[i:i+4], "little") for i in range(0, len(raw), 4)]
    words += [0] * (8192 - len(words))
    lines = [
        "library ieee;",
        "use ieee.std_logic_1164.all;",
        "package neorv32_imem_image is",
        "type rom_t is array (0 to 8191) of std_ulogic_vector(31 downto 0);",
        "constant image_size_c : natural := 32768;",
        "constant image_data_c : rom_t := (",
    ]
    for idx, w in enumerate(words):
        sep = "," if idx < len(words) - 1 else ""
        lines.append(f'x"{w:08x}"{sep}')
    lines.append(");")
    lines.append("end package;")
    out_vhd.write_text("\n".join(lines) + "\n")


def run_mahoraga() -> Dict[str, Tuple[int, int]]:
    subprocess.run(["make", "lint"], cwd=REPO_ROOT, check=True)
    res: Dict[str, Tuple[int, int]] = {}
    for wname in GOLDEN:
        s_file = REPO_ROOT / "sw" / "benchmarks" / "mahoraga" / f"bench_{wname}.s"
        hex_f = ARENA_DIR / f"mhg_{wname}.hex"
        tr_f = ARENA_DIR / f"mhg_{wname}_rtl.txt"
        subprocess.run(["python3", "tools/asm/mahoraga_asm.py", str(s_file), "-o", str(hex_f)],
                       cwd=REPO_ROOT, check=True)
        p = subprocess.run([
            "ghdl", "-r", "--std=08", "--workdir=build", "tb_mahoraga",
            f"-gG_IMEM_FILE={hex_f}", f"-gG_TRACE_FILE={tr_f}", "-gG_MAX_CYCLES=500000"
        ], cwd=REPO_ROOT, capture_output=True, text=True, check=True)
        m = re.search(r"finished after (\d+) cycles", p.stdout + p.stderr)
        cycles = int(m.group(1))
        chk = 0
        for line in tr_f.read_text().splitlines():
            if "RFWE=1 RFWA=01 " in line:
                chk = int(line.split("RFWD=")[1][:8], 16)
        assert chk == GOLDEN[wname], f"Mahoraga {wname} mismatch: 0x{chk:08X}"
        res[wname] = (cycles, chk)
    return res


def run_picorv32(rv_gcc: str, objcopy: str) -> Dict[str, Tuple[int, int]]:
    elf = ARENA_DIR / "picorv32_fw.elf"
    bin_f = ARENA_DIR / "picorv32_fw.bin"
    hex_f = ARENA_DIR / "picorv32_fw.hex"
    vvp_f = ARENA_DIR / "tb_picorv32.vvp"
    subprocess.run([
        rv_gcc, "-march=rv32im", "-mabi=ilp32", "-O2", "-nostdlib", "-ffreestanding",
        "-T", "sw/benchmarks/baselines/link.ld",
        "sw/benchmarks/baselines/crt0.S", "sw/benchmarks/baselines/rv32_arena.c",
        "-lgcc", "-o", str(elf)
    ], cwd=REPO_ROOT, check=True)
    subprocess.run([objcopy, "-O", "binary", str(elf), str(bin_f)], check=True)
    raw = bin_f.read_bytes()
    while len(raw) % 4 != 0:
        raw += b"\x00"
    hex_f.write_text("\n".join(f"{int.from_bytes(raw[i:i+4], 'little'):08X}" for i in range(0, len(raw), 4)) + "\n")
    subprocess.run([
        "iverilog", "-o", str(vvp_f), "sw/benchmarks/baselines/tb_picorv32.v", str(PICORV32_V)
    ], cwd=REPO_ROOT, check=True)
    p = subprocess.run(["vvp", str(vvp_f)], cwd=REPO_ROOT, capture_output=True, text=True, check=True)
    res: Dict[str, Tuple[int, int]] = {}
    for wid, cyc, chk_s in re.findall(r"PICORV32_RESULT id=(\d+) cycles=(\d+) checksum=0x([0-9a-fA-F]+)", p.stdout):
        wname = ID_TO_NAME[int(wid)]
        chk = int(chk_s, 16)
        assert chk == GOLDEN[wname], f"PicoRV32 {wname} mismatch: 0x{chk:08X}"
        res[wname] = (int(cyc), chk)
    return res


def run_neorv32_family(rv_gcc: str, objcopy: str, use_cfs: bool, tag: str) -> Dict[str, Tuple[int, int]]:
    work_dir = ARENA_DIR / f"work_{tag.lower()}"
    work_dir.mkdir(parents=True, exist_ok=True)
    elf = ARENA_DIR / f"{tag.lower()}_fw.elf"
    bin_f = ARENA_DIR / f"{tag.lower()}_fw.bin"
    imem_vhd = ARENA_DIR / f"{tag.lower()}_imem_image.vhd"

    cflags = ["-DGEMMRV32_CFS=1"] if use_cfs else []
    subprocess.run([
        rv_gcc, "-march=rv32im", "-mabi=ilp32", "-O2", "-nostdlib", "-ffreestanding",
        *cflags, "-T", "sw/benchmarks/baselines/neorv32_link.ld",
        "sw/benchmarks/baselines/neorv32_crt0.S", "sw/benchmarks/baselines/rv32_arena.c",
        "-lgcc", "-o", str(elf)
    ], cwd=REPO_ROOT, check=True)
    subprocess.run([objcopy, "-O", "binary", str(elf), str(bin_f)], check=True)
    make_neorv32_imem_vhd(bin_f, imem_vhd)

    vhds = [p for p in sorted(GEMMRV32_RTL.rglob("*.vhd")) if p.name != "neorv32_imem_image.vhd"]
    vhds.append(imem_vhd)
    subprocess.run(["ghdl", "-i", "--std=08", f"--workdir={work_dir}", "--work=neorv32", *[str(v) for v in vhds]], check=True)
    subprocess.run(["ghdl", "-i", "--std=08", f"--workdir={work_dir}", "--work=neorv32",
                    str(REPO_ROOT / "sw/benchmarks/baselines/tb_neorv32_arena.vhd")], check=True)
    subprocess.run(["ghdl", "-m", "--std=08", f"--workdir={work_dir}", "--work=neorv32", "tb_neorv32_arena"], check=True)
    p = subprocess.run([
        "ghdl", "-r", "--std=08", f"--workdir={work_dir}", "--work=neorv32", "tb_neorv32_arena",
        f"-gG_CFS_EN={'true' if use_cfs else 'false'}", f"-gG_TAG={tag}",
        "--ieee-asserts=disable", "--assert-level=error", "--stop-time=20ms"
    ], capture_output=True, text=True, check=True)

    res: Dict[str, Tuple[int, int]] = {}
    for wid, cyc, chk_s in re.findall(rf"{tag}_RESULT id=(\d+) cycles=(\d+) checksum=0x([0-9a-fA-F]+)", p.stdout):
        wname = ID_TO_NAME[int(wid)]
        chk = int(chk_s, 16)
        assert chk == GOLDEN[wname], f"{tag} {wname} mismatch: 0x{chk:08X}"
        res[wname] = (int(cyc), chk)
    return res


def main() -> int:
    ARENA_DIR.mkdir(parents=True, exist_ok=True)
    rv_gcc = shutil.which("riscv32-unknown-elf-gcc") or shutil.which("riscv64-unknown-elf-gcc")
    objcopy = shutil.which("riscv64-unknown-elf-objcopy") or shutil.which("riscv32-unknown-elf-objcopy")

    results = {
        "Mahoraga_v0": run_mahoraga(),
        "PicoRV32":    run_picorv32(rv_gcc, objcopy),
        "NEORV32":     run_neorv32_family(rv_gcc, objcopy, False, "NEORV32"),
        "GEMMrv32":    run_neorv32_family(rv_gcc, objcopy, True, "GEMMRV32"),
    }

    out_json = ARENA_DIR / "arena_sim_results.json"
    out_json.write_text(json.dumps(results, indent=2) + "\n")

    print("\n=== 4-CORE PERFORMANCE ARENA (EXACT CYCLES, LOWER IS BETTER) ===")
    print(f"{'Workload':<20} | {'Mahoraga v0':>12} | {'PicoRV32':>10} | {'NEORV32':>10} | {'GEMMrv32':>10} | Checksum")
    print("-" * 85)
    for wname, gchk in GOLDEN.items():
        m = results["Mahoraga_v0"][wname][0]
        p = results["PicoRV32"][wname][0]
        n = results["NEORV32"][wname][0]
        g = results["GEMMrv32"][wname][0]
        print(f"{wname:<20} | {m:>12} | {p:>10} | {n:>10} | {g:>10} | 0x{gchk:08X}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
