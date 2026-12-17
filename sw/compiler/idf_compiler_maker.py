#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Mahoraga v0 - OpenASIP (.adf / .opp / .idf) Generator & Compiler Bridge
Parses ../../rtl/core/mahoraga_pkg.vhd and emits OpenASIP machine files.
"""
from __future__ import annotations
import argparse
import json
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any, Dict, List, Tuple

REPO_ROOT = Path(__file__).resolve().parents[2]
PKG_VHD = REPO_ROOT / "rtl" / "core" / "mahoraga_pkg.vhd"
OUT_DIR = REPO_ROOT / "build" / "compiler"

CONST_INT_RE = re.compile(r"constant\s+(\w+)\s*:\s*(?:natural|integer)\s*:=\s*(\d+)\s*;")
CONST_BOOL_RE = re.compile(r"constant\s+(\w+)\s*:\s*boolean\s*:=\s*(true|false)\s*;", re.IGNORECASE)


def parse_mahoraga_pkg(vhd_path: Path) -> Dict[str, Any]:
    if not vhd_path.exists():
        raise FileNotFoundError(f"Cannot find {vhd_path}")
    text = vhd_path.read_text()

    cfg: Dict[str, Any] = {}
    for name, val in CONST_INT_RE.findall(text):
        cfg[name] = int(val)
    for name, val in CONST_BOOL_RE.findall(text):
        cfg[name] = val.lower() == "true"

    required = [
        "XLEN", "NUM_BUSES", "RF_NUM_REGS", "RF_READ_PORTS", "RF_WRITE_PORTS",
        "N_ALU_SWAR", "N_LSU", "N_SHIFT_PERM", "N_MUL_DIV",
        "FU_DIV_EN", "SWAR_NIBBLE_EN", "RF_INDIRECT_EN",
        "FU_AMO_EN", "FU_FPU_F_EN", "FU_FPU_D_EN",
    ]
    missing = [k for k in required if k not in cfg]
    if missing:
        raise ValueError(f"Missing constants in {vhd_path}: {missing}")
    return {k: cfg[k] for k in required}


def indent_xml(elem: ET.Element, level: int = 0) -> None:
    i = "\n" + level * "  "
    if len(elem):
        if not elem.text or not elem.text.strip():
            elem.text = i + "  "
        for child in elem:
            indent_xml(child, level + 1)
        if not elem.tail or not elem.tail.strip():
            elem.tail = i
    else:
        if level and (not elem.tail or not elem.tail.strip()):
            elem.tail = i


def build_opp_xml() -> ET.Element:
    root = ET.Element("osal", version="0.1")
    custom_ops = [
        ("PEXT", 2, 1, "Mask-driven parallel bit extract"),
        ("BEXT", 2, 1, "Bitfield extract"),
        ("BINS", 3, 1, "Bitfield insert"),
        ("SWAR_ADD8_SAT", 2, 1, "4x8 saturating SWAR add"),
        ("SWAR_ADD16_SAT", 2, 1, "2x16 saturating SWAR add"),
        ("SWAR_CMP_EQ8", 2, 1, "4x8 SWAR equality compare"),
        ("ZIP", 2, 1, "Byte interleave"),
        ("UNZIP", 2, 1, "Byte de-interleave"),
        ("POPCNT", 1, 1, "Population count"),
        ("CLZ", 1, 1, "Count leading zeros"),
        ("DOT8", 2, 1, "4x8 signed dot product"),
        ("MAC", 2, 1, "Multiply-accumulate"),
    ]
    for name, n_in, n_out, desc in custom_ops:
        op = ET.SubElement(root, "operation")
        ET.SubElement(op, "name").text = name
        ET.SubElement(op, "description").text = desc
        ET.SubElement(op, "inputs").text = str(n_in)
        ET.SubElement(op, "outputs").text = str(n_out)
        ET.SubElement(op, "can-trap").text = "false"
        for idx in range(1, n_in + 1):
            inp = ET.SubElement(op, "in", id=str(idx), type="UIntWord")
            ET.SubElement(inp, "can-swap")
        for idx in range(1, n_out + 1):
            ET.SubElement(op, "out", id=str(idx), type="UIntWord")
    indent_xml(root)
    return root


def add_socket(root: ET.Element, name: str, direction: str, buses: List[str]) -> None:
    s = ET.SubElement(root, "socket", name=name)
    for b in buses:
        if direction == "input":
            ET.SubElement(s, "reads-from").append(ET.Element("bus", name=b))
        else:
            ET.SubElement(s, "writes-to").append(ET.Element("bus", name=b))


def build_adf_xml(cfg: Dict[str, Any]) -> ET.Element:
    xlen = cfg["XLEN"]
    num_buses = cfg["NUM_BUSES"]
    bus_names = [f"BUS{i}" for i in range(num_buses)]

    root = ET.Element("adf", version="1.19")

    # Buses with short-immediate support
    for b in bus_names:
        bus = ET.SubElement(root, "bus", name=b)
        ET.SubElement(bus, "width").text = str(xlen)
        si = ET.SubElement(bus, "short-immediate")
        ET.SubElement(si, "extension").text = "sign"
        ET.SubElement(si, "width").text = "21"
        ET.SubElement(bus, "segment", name="seg1")

    # Address spaces
    as_data = ET.SubElement(root, "address-space", name="data")
    ET.SubElement(as_data, "width").text = "8"
    ET.SubElement(as_data, "min-address").text = "0"
    ET.SubElement(as_data, "max-address").text = str((1 << min(xlen, 32)) - 1)
    ET.SubElement(as_data, "shared-memory").text = "true"

    as_inst = ET.SubElement(root, "address-space", name="instructions")
    ET.SubElement(as_inst, "width").text = "128"
    ET.SubElement(as_inst, "min-address").text = "0"
    ET.SubElement(as_inst, "max-address").text = "65535"

    # Sockets (full connectivity on primary buses so tcecc always routes RF<->LSU<->ALU<->GCU)
    def add_sock(name: str, is_in: bool, b_list: List[str]):
        s = ET.SubElement(root, "socket", name=name)
        for bn in b_list:
            tag = "reads-from" if is_in else "writes-to"
            el = ET.SubElement(s, tag)
            ET.SubElement(el, "bus").text = bn
            ET.SubElement(el, "segment").text = "seg1"

    # Shared RF + 1-bit BOOL RF (required by OpenASIP LLVM backend)
    rf = ET.SubElement(root, "register-file", name="RF_SHARED")
    ET.SubElement(rf, "type").text = "normal"
    ET.SubElement(rf, "size").text = str(cfg["RF_NUM_REGS"])
    ET.SubElement(rf, "width").text = str(xlen)
    ET.SubElement(rf, "max-reads").text = str(cfg["RF_READ_PORTS"])
    ET.SubElement(rf, "max-writes").text = str(cfg["RF_WRITE_PORTS"])
    for p in range(cfg["RF_READ_PORTS"]):
        sname = f"S_RFR{p}"
        add_sock(sname, False, bus_names)
        port = ET.SubElement(rf, "port", name=f"r{p}")
        ET.SubElement(port, "connects-to").text = sname
    for p in range(cfg["RF_WRITE_PORTS"]):
        sname = f"S_RFW{p}"
        add_sock(sname, True, bus_names)
        port = ET.SubElement(rf, "port", name=f"w{p}")
        ET.SubElement(port, "connects-to").text = sname

    brf = ET.SubElement(root, "register-file", name="BOOL_RF")
    ET.SubElement(brf, "type").text = "normal"
    ET.SubElement(brf, "size").text = "2"
    ET.SubElement(brf, "width").text = "1"
    ET.SubElement(brf, "max-reads").text = "2"
    ET.SubElement(brf, "max-writes").text = "1"
    add_sock("S_BOOL_R0", False, bus_names[:4])
    add_sock("S_BOOL_W0", True, bus_names[:4])
    ET.SubElement(ET.SubElement(brf, "port", name="r0"), "connects-to").text = "S_BOOL_R0"
    ET.SubElement(ET.SubElement(brf, "port", name="w0"), "connects-to").text = "S_BOOL_W0"

    # Immediate Unit (for full 32-bit/XLEN constants)
    iu = ET.SubElement(root, "immediate-unit", name="IMM_UNIT")
    ET.SubElement(iu, "type").text = "normal"
    ET.SubElement(iu, "size").text = "1"
    ET.SubElement(iu, "width").text = str(xlen)
    ET.SubElement(iu, "extension").text = "sign"
    ET.SubElement(iu, "max-reads").text = "1"
    ET.SubElement(iu, "max-writes").text = "0"
    add_sock("S_IMM_OUT", False, bus_names)
    ET.SubElement(ET.SubElement(iu, "port", name="out0"), "connects-to").text = "S_IMM_OUT"

    # Helper to add FU
    def add_fu(name: str, as_name: str | None, ports: List[Tuple[str, int, bool, bool, List[str]]],
               ops: List[Tuple[str, int, List[Tuple[int, str]]]]):
        fu = ET.SubElement(root, "function-unit", name=name)
        if as_name:
            ET.SubElement(fu, "address-space").text = as_name
        for pname, pw, is_in, is_trig, blist in ports:
            sname = f"S_{name}_{pname}"
            add_sock(sname, is_in, blist)
            p_el = ET.SubElement(fu, "port", name=pname)
            ET.SubElement(p_el, "width").text = str(pw)
            ET.SubElement(p_el, "connects-to").text = sname
            if is_trig:
                ET.SubElement(p_el, "triggers")
        for opname, lat, binds in ops:
            op_el = ET.SubElement(fu, "operation")
            ET.SubElement(op_el, "name").text = opname
            for pid, pname in binds:
                ET.SubElement(op_el, "bind", name=str(pid)).text = pname
            pipe = ET.SubElement(op_el, "pipeline")
            res = ET.SubElement(pipe, "resource", name="alu_pipe")
            ET.SubElement(res, "start-cycle").text = "0"
            ET.SubElement(res, "cycles").text = str(lat)
            for pid, pname in binds:
                if pid <= 2:
                    rw = ET.SubElement(pipe, "reads", name=str(pid))
                    ET.SubElement(rw, "start-cycle").text = "0"
                    ET.SubElement(rw, "cycles").text = "1"
                else:
                    ww = ET.SubElement(pipe, "writes", name=str(pid))
                    ET.SubElement(ww, "start-cycle").text = str(max(lat - 1, 0))
                    ET.SubElement(ww, "cycles").text = "1"

    # ALU_SWAR units (2-cycle registered latency)
    alu_ops_2in = ["ADD", "SUB", "AND", "IOR", "XOR", "EQ", "GT", "GTU",
                   "SWAR_ADD8_SAT", "SWAR_ADD16_SAT", "SWAR_CMP_EQ8"]
    for i in range(cfg["N_ALU_SWAR"]):
        add_fu(
            f"ALU{i}", None,
            [("in1", xlen, True, False, bus_names),
             ("in2", xlen, True, True, bus_names),
             ("out1", xlen, False, False, bus_names)],
            [(op, 2, [(1, "in1"), (2, "in2"), (3, "out1")]) for op in alu_ops_2in],
        )

    # SHIFT_PERM units (2-cycle registered latency)
    if cfg["N_SHIFT_PERM"] > 0:
        shf_2in = ["SHL", "SHR", "SHRU", "PEXT", "BEXT", "ZIP", "UNZIP"]
        shf_1in = ["POPCNT", "CLZ"]
        ops = [(op, 2, [(1, "in1"), (2, "in2"), (3, "out1")]) for op in shf_2in]
        ops += [(op, 2, [(1, "in1"), (2, "out1")]) for op in shf_1in]
        add_fu(
            "SHIFT0", None,
            [("in1", xlen, True, False, bus_names),
             ("in2", xlen, True, True, bus_names),
             ("out1", xlen, False, False, bus_names)],
            ops,
        )

    # MUL_DIV units (2-cycle MUL/MAC/DOT, XLEN+2 cycle iterative DIV/MOD)
    if cfg["N_MUL_DIV"] > 0:
        div_lat = cfg["XLEN"] + 2
        mul_ops = [("MUL", 2), ("MAC", 2), ("DOT8", 2)]
        if cfg["FU_DIV_EN"]:
            mul_ops += [("DIV", div_lat), ("DIVU", div_lat), ("MOD", div_lat), ("MODU", div_lat)]
        add_fu(
            "MUL0", None,
            [("in1", xlen, True, False, bus_names),
             ("in2", xlen, True, True, bus_names),
             ("out1", xlen, False, False, bus_names)],
            [(op, lat, [(1, "in1"), (2, "in2"), (3, "out1")]) for op, lat in mul_ops],
        )

    # LSU units (3-cycle load, 2-cycle store)
    ld_ops = ["LDW", "LDH", "LDHU", "LDQ", "LDQU"]
    st_ops = ["STW", "STH", "STQ"]
    for i in range(cfg["N_LSU"]):
        ops = [(op, 3, [(1, "addr"), (2, "rdata")]) for op in ld_ops]
        ops += [(op, 2, [(1, "addr"), (2, "wdata")]) for op in st_ops]
        add_fu(
            f"LSU{i}", "data",
            [("addr", xlen, True, True, bus_names),
             ("wdata", xlen, True, False, bus_names),
             ("rdata", xlen, False, False, bus_names)],
            ops,
        )

    # GCU with RA port, delay-slots=1, JUMP & CALL
    gcu = ET.SubElement(root, "global-control-unit", name="GCU")
    ET.SubElement(gcu, "address-space").text = "instructions"
    ET.SubElement(gcu, "delay-slots").text = "1"
    ET.SubElement(gcu, "guard-latency").text = "1"
    add_sock("S_GCU_PC", True, bus_names)
    add_sock("S_GCU_RA", False, bus_names)
    p_pc = ET.SubElement(gcu, "port", name="pc")
    ET.SubElement(p_pc, "width").text = str(xlen)
    ET.SubElement(p_pc, "connects-to").text = "S_GCU_PC"
    ET.SubElement(p_pc, "triggers")
    p_ra = ET.SubElement(gcu, "return-address")
    ET.SubElement(p_ra, "width").text = str(xlen)
    ET.SubElement(p_ra, "connects-to").text = "S_GCU_RA"
    for opname in ("JUMP", "CALL"):
        op_el = ET.SubElement(gcu, "ctrl-operation")
        ET.SubElement(op_el, "name").text = opname
        ET.SubElement(op_el, "bind", name="1").text = "pc"
        pipe = ET.SubElement(op_el, "pipeline")
        res = ET.SubElement(pipe, "resource", name="gcu_pipe")
        ET.SubElement(res, "start-cycle").text = "0"
        ET.SubElement(res, "cycles").text = "1"

    indent_xml(root)
    return root


def build_idf_xml(cfg: Dict[str, Any]) -> ET.Element:
    root = ET.Element("idf", version="1.0")
    rf_el = ET.SubElement(root, "rf-implementation", name="RF_SHARED")
    ET.SubElement(rf_el, "hdb-file").text = "mahoraga_v0.hdb"
    ET.SubElement(rf_el, "id").text = "work.rf_shared"

    mappings = [
        *[("ALU" + str(i), "work.fu_alu_swar") for i in range(cfg["N_ALU_SWAR"])],
        *([("SHIFT0", "work.fu_shift_perm")] if cfg["N_SHIFT_PERM"] > 0 else []),
        *([("MUL0", "work.fu_mul_div")] if cfg["N_MUL_DIV"] > 0 else []),
        *[("LSU" + str(i), "work.fu_lsu") for i in range(cfg["N_LSU"])],
        ("GCU", "work.fu_gcu"),
    ]
    for unit, ent in mappings:
        fu_el = ET.SubElement(root, "fu-implementation", name=unit)
        ET.SubElement(fu_el, "hdb-file").text = "mahoraga_v0.hdb"
        ET.SubElement(fu_el, "id").text = ent
    indent_xml(root)
    return root


def generate_all(out_dir: Path) -> Dict[str, Any]:
    cfg = parse_mahoraga_pkg(PKG_VHD)
    out_dir.mkdir(parents=True, exist_ok=True)

    opp_path = out_dir / "mahoraga.opp"
    adf_path = out_dir / "mahoraga.adf"
    idf_path = out_dir / "mahoraga.idf"
    json_path = out_dir / "mahoraga_config.json"

    for path, elem in [
        (opp_path, build_opp_xml()),
        (adf_path, build_adf_xml(cfg)),
        (idf_path, build_idf_xml(cfg)),
    ]:
        ET.ElementTree(elem).write(path, encoding="utf-8", xml_declaration=True)
        ET.parse(path)  # Validate XML well-formedness

    json_path.write_text(json.dumps(cfg, indent=2) + "\n")
    print(f"[idf_compiler_maker] Parsed {PKG_VHD.relative_to(REPO_ROOT)}")
    print(f"[idf_compiler_maker] Generated {opp_path}, {adf_path}, {idf_path}, {json_path}")
    return cfg


def main() -> int:
    ap = argparse.ArgumentParser(description="Mahoraga v0 OpenASIP Compiler Bridge")
    ap.add_argument("--gen-only", action="store_true", help="Generate and validate .adf/.opp/.idf/.json")
    ap.add_argument("--compile", nargs="+", metavar="SRC", help="Compile C/C++ sources via OpenASIP tcecc")
    ap.add_argument("--rv32-compile", metavar="SRC", help="Compile bare-metal RV32I C via RISC-V GCC")
    ap.add_argument("-o", "--output", type=Path, help="Output file path")
    ap.add_argument("-O3", action="store_true", help="Enable -O3 optimization")
    args = ap.parse_args()

    generate_all(OUT_DIR)

    if args.gen_only and not args.compile and not args.rv32_compile:
        return 0

    if args.compile:
        tcecc = shutil.which("tcecc")
        if not tcecc:
            print("[idf_compiler_maker] tcecc not installed on this host; skipping .tpef compilation (no fake output emitted).")
            return 0
        if not args.output:
            ap.error("--compile requires -o <out.tpef>")
        cmd = [
            tcecc,
            "-a", str(OUT_DIR / "mahoraga.adf"),
            "-D__MAHORAGA__=1",
            "-I", str(Path(__file__).resolve().parent),
            *(["-O3"] if args.O3 else ["-O2"]),
            *args.compile,
            "-o", str(args.output),
        ]
        print("[idf_compiler_maker] Running:", " ".join(cmd))
        res = subprocess.run(cmd, check=False)
        return res.returncode

    if args.rv32_compile:
        rv_gcc = shutil.which("riscv32-unknown-elf-gcc") or shutil.which("riscv64-unknown-elf-gcc")
        if not rv_gcc:
            print("[idf_compiler_maker] No riscv32/64-unknown-elf-gcc found; skipping RV32 compile.")
            return 0
        if not args.output:
            ap.error("--rv32-compile requires -o <out.elf>")
        cmd = [
            rv_gcc, "-march=rv32i", "-mabi=ilp32", "-O2", "-nostdlib", "-ffreestanding",
            "-I", str(Path(__file__).resolve().parent),
            args.rv32_compile, "-lgcc", "-o", str(args.output),
        ]
        print("[idf_compiler_maker] Running:", " ".join(cmd))
        res = subprocess.run(cmd, check=False)
        return res.returncode

    return 0


if __name__ == "__main__":
    sys.exit(main())
