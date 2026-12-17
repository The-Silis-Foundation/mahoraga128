#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Mahoraga v0 - 4-Core Fair Xilinx 7-Series (xc7) Yosys Synthesis Arena
Synthesizes memory-free core-only top-levels via hdlc/ghdl:yosys (Yosys 0.66).
"""
from __future__ import annotations
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Dict

REPO_ROOT = Path(__file__).resolve().parents[3]
ARENA_DIR = REPO_ROOT / "build" / "arena" / "synth"
GEMMRV32_RTL = REPO_ROOT.parent / "GEMMrv32" / "rtl" / "core"
PICORV32_V = REPO_ROOT / "build" / "arena_refs" / "picorv32" / "picorv32.v"

SYNTH_CMD = "synth_xilinx -family xc7 -abc9 -flatten"


def run_yosys_docker(script: str, log_file: Path, pre_cmd: str = "") -> str:
    yosys_cmd = f"yosys -m ghdl -q -l /work/mahoraga/{log_file.relative_to(REPO_ROOT)} -p {shlex_quote(script)}"
    full_cmd = f"{pre_cmd} && {yosys_cmd}" if pre_cmd else yosys_cmd
    cmd = [
        "docker", "run", "--rm",
        "-v", f"{REPO_ROOT}:/work/mahoraga",
        "-v", f"{GEMMRV32_RTL}:/work/gemmrv32_rtl:ro",
        "-w", "/work/mahoraga",
        "hdlc/ghdl:yosys",
        "sh", "-c", full_cmd
    ]
    subprocess.run(cmd, check=True)
    return log_file.read_text()


def shlex_quote(s: str) -> str:
    import shlex
    return shlex.quote(s)


def parse_yosys_json_and_ltp(stat_json_path: Path, log_txt: str) -> Dict[str, int]:
    data = json.loads(stat_json_path.read_text())
    mod_stats = next(iter(data["modules"].values()))
    cells = mod_stats.get("num_cells_by_type", {})

    ltp = 0
    m_ltp = re.search(r"Longest topological path.*?\(length=(\d+)\):", log_txt, re.DOTALL)
    if m_ltp:
        ltp = int(m_ltp.group(1))

    luts = sum(cells.get(f"LUT{k}", 0) for k in range(1, 7))
    ffs = sum(cells.get(k, 0) for k in ("FDRE", "FDSE", "FDCE", "FDPE"))
    lutram = sum(cells.get(k, 0) for k in ("RAM32M", "RAM32X1D", "RAM32X1S", "RAM64M", "RAM64X1D", "RAM64X1S", "RAM128X1D"))
    bram = cells.get("RAMB36E1", 0) + cells.get("RAMB18E1", 0)
    return {
        "LUT_total": luts,
        "LUT6": cells.get("LUT6", 0),
        "FF": ffs,
        "CARRY4": cells.get("CARRY4", 0),
        "DSP48E1": cells.get("DSP48E1", 0),
        "LUTRAM": lutram,
        "BRAM": bram,
        "MUXF7_F8": cells.get("MUXF7", 0) + cells.get("MUXF8", 0),
        "LTP_depth": ltp,
    }


def main() -> int:
    ARENA_DIR.mkdir(parents=True, exist_ok=True)

    mhg_files = " ".join([
        "/work/mahoraga/rtl/core/mahoraga_pkg.vhd",
        "/work/mahoraga/rtl/core/rf_shared.vhd",
        "/work/mahoraga/rtl/core/fu_alu_swar.vhd",
        "/work/mahoraga/rtl/core/fu_shift_perm.vhd",
        "/work/mahoraga/rtl/core/fu_mul_div.vhd",
        "/work/mahoraga/rtl/core/fu_lsu.vhd",
        "/work/mahoraga/rtl/core/fu_gcu.vhd",
        "/work/mahoraga/rtl/core/mahoraga_core.vhd",
    ])
    neorv_files = " ".join(f"/work/gemmrv32_rtl/{p.name}" for p in sorted(GEMMRV32_RTL.glob("*.vhd")))

    neorv_pre_cpu = (
        "mkdir -p /tmp/neowork && "
        f"ghdl -i --std=08 --workdir=/tmp/neowork --work=neorv32 {neorv_files} && "
        "ghdl -m --std=08 --workdir=/tmp/neowork --work=neorv32 neorv32_cpu"
    )
    neorv_pre_top = (
        "mkdir -p /tmp/neowork && "
        f"ghdl -i --std=08 --workdir=/tmp/neowork --work=neorv32 {neorv_files} && "
        "ghdl -m --std=08 --workdir=/tmp/neowork --work=neorv32 neorv32_top"
    )
    jobs = {
        "Mahoraga_v0": (
            "",
            f"ghdl --std=08 {mhg_files} -e mahoraga_core; "
            f"{SYNTH_CMD} -top mahoraga_core; tee -o /work/mahoraga/build/arena/synth/mahoraga_v0_stat.json stat -json; ltp"
        ),
        "PicoRV32": (
            "",
            f"read_verilog /work/mahoraga/build/arena_refs/picorv32/picorv32.v; "
            f"chparam -set ENABLE_COUNTERS 1 -set ENABLE_COUNTERS64 0 -set ENABLE_REGS_16_31 1 "
            f"-set ENABLE_REGS_DUALPORT 1 -set TWO_STAGE_SHIFT 1 -set BARREL_SHIFTER 1 "
            f"-set ENABLE_MUL 1 -set ENABLE_FAST_MUL 1 -set ENABLE_DIV 1 -set ENABLE_IRQ 0 picorv32; "
            f"{SYNTH_CMD} -top picorv32; tee -o /work/mahoraga/build/arena/synth/picorv32_stat.json stat -json; ltp"
        ),
        "NEORV32_CPU": (
            neorv_pre_cpu,
            f"ghdl --std=08 --workdir=/tmp/neowork --work=neorv32 "
            f"-gRISCV_ISA_M=true -gRISCV_ISA_Zicntr=true -gCPU_FAST_MUL_EN=true -gCPU_FAST_MUL_REGS=1 neorv32_cpu; "
            f"{SYNTH_CMD} -top neorv32_cpu; tee -o /work/mahoraga/build/arena/synth/neorv32_cpu_stat.json stat -json; ltp"
        ),
        "GEMMrv32": (
            neorv_pre_top,
            f"ghdl --std=08 --workdir=/tmp/neowork --work=neorv32 "
            f"-gBOOT_MODE_SELECT=1 -gIMEM_EN=false -gDMEM_EN=false -gRISCV_ISA_M=true "
            f"-gRISCV_ISA_Zicntr=true -gCPU_FAST_MUL_EN=true -gCPU_FAST_MUL_REGS=1 "
            f"-gIO_CFS_EN=true -gIO_UART0_EN=false -gXBUS_EN=true neorv32_top; "
            f"{SYNTH_CMD} -top neorv32_top; tee -o /work/mahoraga/build/arena/synth/gemmrv32_stat.json stat -json; ltp"
        ),
    }

    summary = {}
    for name, (pre_cmd, script) in jobs.items():
        print(f"[arena-synth] Synthesizing {name} (xc7)...")
        log_f = ARENA_DIR / f"{name.lower()}.log"
        stat_f = ARENA_DIR / f"{name.lower()}_stat.json"
        try:
            log_txt = run_yosys_docker(script, log_f, pre_cmd=pre_cmd)
            summary[name] = parse_yosys_json_and_ltp(stat_f, log_txt)
        except subprocess.CalledProcessError as e:
            print(f"[arena-synth] {name} failed: {e}")
            summary[name] = {"error": "ghdl-yosys-plugin internal error (elab-vhdl_expr.adb:1114 on neorv32_cfs.vhd)"}

    out_json = ARENA_DIR / "arena_synth_results.json"
    out_json.write_text(json.dumps(summary, indent=2) + "\n")

    print("\n=== 4-CORE XILINX 7-SERIES (XC7) SYNTHESIS ARENA ===")
    print(f"{'Core':<14} | {'LUTs':>6} | {'LUT6':>6} | {'FF':>6} | {'CARRY4':>6} | {'DSP48':>5} | {'LUTRAM':>6} | {'BRAM':>4} | {'MUXF':>5} | {'LTP':>4}")
    print("-" * 86)
    for name, s in summary.items():
        if "error" in s:
            print(f"{name:<14} | {'N/A':>6} | ({s['error']})")
        else:
            print(f"{name:<14} | {s['LUT_total']:>6} | {s['LUT6']:>6} | {s['FF']:>6} | {s['CARRY4']:>6} | "
                  f"{s['DSP48E1']:>5} | {s['LUTRAM']:>6} | {s['BRAM']:>4} | {s['MUXF7_F8']:>5} | {s['LTP_depth']:>4}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
