#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Compile bench_scalar_control() via GCC (-march=rv32im -mabi=ilp32 -O2),
load its flat binary into Mahoraga DMEM, run sw/emulators/rv32i_emu.s in GHDL,
verify guest a0 (r42) == 0x5E26A02F, and report exact HCPI.
"""
from __future__ import annotations
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
BUILD_DIR = REPO_ROOT / "build" / "emu"


def main() -> int:
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    rv_gcc = shutil.which("riscv32-unknown-elf-gcc") or shutil.which("riscv64-unknown-elf-gcc")
    if not rv_gcc:
        print("[rv32_emu] No RISC-V GCC found!")
        return 1
    objcopy = shutil.which("riscv64-unknown-elf-objcopy") or shutil.which("riscv32-unknown-elf-objcopy")

    c_src = BUILD_DIR / "rv32_scalar_only.c"
    c_src.write_text("""
#include <stdint.h>
static inline uint32_t bench_mix32(uint32_t h, uint32_t x) {
    h ^= x;
    h *= 0x85EBCA6BU;
    h ^= (h >> 13U);
    return h;
}
__attribute__((section(".text.start")))
uint32_t main_entry(void) {
    uint32_t a = 0U, b = 1U, acc = 0U;
    for (uint32_t i = 0; i < 32U; i++) {
        uint32_t next = a + b;
        a = b;
        b = next;
        if ((next & 3U) == 0U) {
            acc += (next >> 1U);
        } else if ((next & 1U) != 0U) {
            acc ^= next;
        } else {
            acc += 7U;
        }
    }
    return bench_mix32(acc, b);
}
""")
    ld_script = BUILD_DIR / "link.ld"
    ld_script.write_text("""
SECTIONS {
  . = 0x00000000;
  .text : { *(.text.start) *(.text*) *(.rodata*) }
}
""")
    elf = BUILD_DIR / "rv32_scalar.elf"
    bin_f = BUILD_DIR / "rv32_scalar.bin"
    dmem_hex = BUILD_DIR / "rv32_dmem.hex"

    subprocess.run([
        rv_gcc, "-march=rv32im", "-mabi=ilp32", "-O2", "-nostdlib", "-ffreestanding",
        "-T", str(ld_script), str(c_src), "-o", str(elf)
    ], check=True)
    subprocess.run([objcopy, "-O", "binary", str(elf), str(bin_f)], check=True)

    raw = bin_f.read_bytes()
    while len(raw) % 4 != 0:
        raw += b"\x00"
    words = [int.from_bytes(raw[i:i+4], "little") for i in range(0, len(raw), 4)]
    dmem_hex.write_text("\n".join(f"{w:08X}" for w in words) + "\n")

    emu_hex = BUILD_DIR / "rv32i_emu.hex"
    subprocess.run(["python3", "tools/asm/mahoraga_asm.py", "sw/emulators/rv32i_emu.s", "-o", str(emu_hex)],
                   cwd=REPO_ROOT, check=True)

    trace_f = BUILD_DIR / "rv32_emu_rtl.txt"
    subprocess.run(["make", "lint"], cwd=REPO_ROOT, check=True)
    res = subprocess.run([
        "ghdl", "-r", "--std=08", "--workdir=build", "tb_mahoraga",
        f"-gG_IMEM_FILE={emu_hex}", f"-gG_DMEM_FILE={dmem_hex}",
        f"-gG_TRACE_FILE={trace_f}", "-gG_MAX_CYCLES=100000"
    ], cwd=REPO_ROOT, capture_output=True, text=True, check=True)
    print(res.stderr.strip() or res.stdout.strip())

    # Extract host cycles, guest insn count (r2), and guest a0 (r42)
    lines = [l for l in trace_f.read_text().splitlines() if l.strip()]
    host_cycles = len(lines)
    a0_val = None
    guest_insns = None
    for l in lines:
        if "RFWE=1 RFWA=42 " in l:
            a0_val = int(l.split("RFWD=")[1][:8], 16)
        if "RFWE=1 RFWA=02 " in l:
            guest_insns = int(l.split("RFWD=")[1][:8], 16)

    print(f"[rv32_emu] Host Cycles={host_cycles}, Guest Insns={guest_insns}, Guest a0=0x{a0_val or 0:08X}")
    if guest_insns:
        print(f"[rv32_emu] HCPI = {host_cycles / guest_insns:.2f} host cycles / guest RV32IM instruction")
    assert a0_val == 0x5E26A02F, f"Expected 0x5E26A02F, got 0x{a0_val or 0:08X}"
    print("[rv32_emu] PASS: Guest RV32IM scalar_control matched 0x5E26A02F!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
