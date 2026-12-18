#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Mahoraga v0.4 - OpenASIP (.tpef) -> Mahoraga Assembly (.s) + DMEM (.hex) Lowering Bridge

Lowers OpenASIP compiled TPEF programs (via tcedisasm -s) into runnable
Mahoraga v0.4 128-bit bundle assembly for tools/asm/mahoraga_asm.py:
  - Extracts DATA sections (DA blocks) into 32-bit little-endian DMEM hex words
  - Reorders OpenASIP's 1 delay slot before JUMP/CALL (matching Mahoraga's 0-delay-slot squash)
  - Lowers BOOL_RF.0 / BOOL_RF.1 predicates via r62/r63 + ALU0 Z/NZ guards
  - Lowers GCU.ra reads via CSR_RD(0x02) -> GCU0.CSR
  - Assigns RFR0..RFR3 and allocates BUS0..BUS7 using mahoraga_asm.py's exact socket tables
  - Splits multi-immediate, bus-conflict, and mixed-LANE cycles while remapping all branch targets
"""
from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Dict, List, Optional, Set, Tuple

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
sys.path.insert(0, str(REPO_ROOT / "tools" / "asm"))

import mahoraga_asm as masm  # noqa: E402

DEFAULT_ADF = REPO_ROOT / "build" / "compiler" / "mahoraga.adf"

# OpenASIP opname -> (Mahoraga opname, required LANE)
OP_MAP: Dict[str, Tuple[str, str]] = {
    "ADD": ("ADD", "1X32"),
    "SUB": ("SUB", "1X32"),
    "AND": ("AND", "1X32"),
    "IOR": ("OR", "1X32"),
    "OR": ("OR", "1X32"),
    "XOR": ("XOR", "1X32"),
    "EQ": ("CMP_EQ", "1X32"),
    "GT": ("CMP_LTS", "1X32"),
    "GTU": ("CMP_LTU", "1X32"),
    "LT": ("CMP_LTS", "1X32"),
    "LTU": ("CMP_LTU", "1X32"),
    "SWAR_ADD8_SAT": ("ADD_SAT", "4X8"),
    "SWAR_ADD16_SAT": ("ADD_SAT", "2X16"),
    "SWAR_CMP_EQ8": ("CMP_EQ", "4X8"),
    "SHL": ("SLL", "1X32"),
    "SHR": ("SRA", "1X32"),
    "SHRU": ("SRL", "1X32"),
    "ROL": ("ROL", "1X32"),
    "ROR": ("ROR", "1X32"),
    "PEXT": ("PEXT", "1X32"),
    "BEXT": ("BEXT", "1X32"),
    "BINS": ("BINS", "1X32"),
    "ZIP": ("ZIP", "1X32"),
    "UNZIP": ("UNZIP", "1X32"),
    "POPCNT": ("POPCNT", "1X32"),
    "CLZ": ("CLZ", "1X32"),
    "MUL": ("MUL", "1X32"),
    "MAC": ("MAC", "1X32"),
    "DOT8": ("DOT", "4X8"),
    "DIV": ("DIV", "1X32"),
    "DIVU": ("DIVU", "1X32"),
    "MOD": ("REM", "1X32"),
    "MODU": ("REMU", "1X32"),
    "LDW": ("LD_W", "1X32"),
    "LDH": ("LD_H", "1X32"),
    "LDHU": ("LD_HU", "1X32"),
    "LDQ": ("LD_B", "1X32"),
    "LDQU": ("LD_BU", "1X32"),
    "STW": ("ST_W", "1X32"),
    "STH": ("ST_H", "1X32"),
    "STQ": ("ST_B", "1X32"),
    "JUMP": ("JUMP", "1X32"),
    "CALL": ("CALL", "1X32"),
}


def run_openasip_tool(tool: str, args: List[str]) -> str:
    exe = shutil.which(tool)
    cmd = [exe, *args] if exe else [str(SCRIPT_DIR / "openasip_run.sh"), tool, *args]
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if res.returncode != 0:
        raise RuntimeError(f"{tool} failed (rc={res.returncode}):\n{res.stderr}\n{res.stdout}")
    return res.stdout


def parse_tcedisasm_sections(disasm_text: str) -> Tuple[List[Dict], Dict[str, int], List[int]]:
    """
    Parse `tcedisasm -s` output into:
      - instructions: list of {"labels": [...], "proc": str|None, "moves": [...]}
      - label_to_idx: map of label name -> instruction index
      - dmem_bytes: flat byte list from DATA data 0 section
    """
    instructions: List[Dict] = []
    label_to_idx: Dict[str, int] = {}
    dmem_bytes: List[int] = []

    section = None
    cur_proc = None
    pending_labels: List[str] = []

    for raw in disasm_text.splitlines():
        line = raw.strip()
        if not line:
            continue
        if line.startswith("CODE "):
            section = "CODE"
            continue
        if line.startswith("DATA "):
            section = "DATA"
            continue

        if section == "DATA":
            # Format: "DA 4" (zero/init count) or "1:0xff" or "4:0x00"
            m_da = re.match(r"^DA\s+(\d+)\s*;?$", line)
            if m_da:
                # DA N without explicit bytes means N zero bytes if followed by ;
                if line.endswith(";"):
                    dmem_bytes.extend([0] * int(m_da.group(1)))
                continue
            m_byte = re.match(r"^(\d+):0x([0-9a-fA-F]+)\s*;?$", line)
            if m_byte:
                cnt = int(m_byte.group(1))
                val = int(m_byte.group(2), 16)
                dmem_bytes.extend([val] * cnt)
            continue

        if section != "CODE":
            continue

        if line.startswith(":procedure "):
            cur_proc = line[len(":procedure "):].rstrip(";").strip()
            continue
        if line.endswith(":") and "->" not in line:
            lbl = line[:-1].strip()
            pending_labels.append(lbl)
            label_to_idx[lbl] = len(instructions)
            continue

        # Instruction line ending with ';'
        line = line.rstrip(";").strip()
        if not line:
            continue
        moves = []
        for slot in [s.strip() for s in line.split(",") if s.strip()]:
            if slot == "..." or slot.upper() == "NOP":
                continue
            if "->" not in slot:
                continue
            lhs, rhs = [x.strip() for x in slot.split("->", 1)]
            guard = None
            m_g = re.match(r"^([?!]BOOL_RF\.\d+)\s+(.*)$", lhs)
            if m_g:
                guard = m_g.group(1)
                lhs = m_g.group(2).strip()
            moves.append((guard, lhs, rhs))

        instructions.append({
            "orig_idx": len(instructions),
            "labels": pending_labels,
            "proc": cur_proc,
            "moves": moves,
        })
        pending_labels = []

    return instructions, label_to_idx, dmem_bytes


def is_ctrl_move(dst: str) -> bool:
    return dst.startswith("GCU.pc.")


def reorder_delay_slots(instructions: List[Dict], label_to_idx: Dict[str, int]) -> List[Dict]:
    """
    OpenASIP ADF uses delay-slots=1, whereas Mahoraga squashes the 1 fetch bubble
    after JUMP/CALL. Move the 1 delay-slot instruction immediately BEFORE the JUMP/CALL
    (preserving non-branch moves and keeping target indices aligned).
    """
    n = len(instructions)
    out = [{"orig_idx": ins["orig_idx"], "labels": list(ins["labels"]), "proc": ins["proc"], "moves": list(ins["moves"])} for ins in instructions]

    out_final: List[Dict] = []
    i = 0
    while i < len(out):
        if (i + 1 < len(out)
                and any(is_ctrl_move(dst) for _, _, dst in out[i]["moves"])
                and not any(is_ctrl_move(dst) for _, _, dst in out[i + 1]["moves"])):
            ctrl_ins = out[i]
            ds_ins = out[i + 1]
            ctrl_labels = ctrl_ins["labels"]
            ctrl_ins["labels"] = ds_ins["labels"]
            ds_ins["labels"] = ctrl_labels
            # If delay slot reads an FU result, preserve latency with 1 NOP before ds_ins
            reads_fu = any(".out" in s or ".rdata" in s for _, s, _ in ds_ins["moves"])
            if reads_fu and ds_ins["moves"]:
                out_final.append({"orig_idx": None, "labels": ds_ins["labels"], "proc": ds_ins["proc"], "moves": []})
                ds_ins["labels"] = []
            out_final.append(ds_ins)
            out_final.append(ctrl_ins)
            i += 2
            continue
        out_final.append(out[i])
        i += 1
    return out_final


def map_src_dst(
    src: str, dst: str, label_to_idx: Dict[str, int]
) -> Tuple[str, str, Optional[str], Optional[str]]:
    """
    Map OpenASIP (src, dst) -> (mhg_src, mhg_dst, req_lane, target_ref).
    target_ref is set if src is a branch/call target (label or integer insn idx).
    """
    lane: Optional[str] = None
    target_ref: Optional[str] = None

    # Map destination
    m_rf_d = re.match(r"^RF_SHARED\.(\d+)$", dst, re.IGNORECASE)
    m_brf_d = re.match(r"^BOOL_RF\.(\d+)$", dst, re.IGNORECASE)
    m_gcu_d = re.match(r"^GCU\.pc\.(\w+)$", dst, re.IGNORECASE)
    m_fu_d = re.match(r"^([A-Za-z]+\d+)\.([A-Za-z0-9_]+)(?:\.([A-Za-z0-9_]+))?$", dst)

    if m_rf_d:
        mhg_dst = f"r{int(m_rf_d.group(1))}"
    elif m_brf_d:
        mhg_dst = f"r{62 + (int(m_brf_d.group(1)) & 1)}"
    elif dst.upper() == "GCU.RA":
        mhg_dst = "r58"
    elif m_gcu_d:
        op = m_gcu_d.group(1).upper()
        mhg_op, lane = OP_MAP.get(op, (op, "1X32"))
        mhg_dst = f"GCU0.TRIG_{mhg_op}"
    elif m_fu_d:
        unit, port, op = m_fu_d.group(1).upper(), m_fu_d.group(2).lower(), m_fu_d.group(3)
        if op:
            mhg_op, lane = OP_MAP.get(op.upper(), (op.upper(), "1X32"))
            mhg_dst = f"{unit}.TRIG_{mhg_op}"
        elif unit.startswith("ALU"):
            mhg_dst = f"{unit}.{'A' if port == 'in1' else 'M'}"
        elif unit.startswith("SHIFT"):
            mhg_dst = f"{unit}.{'A' if port == 'in1' else 'C'}"
        elif unit.startswith("MUL"):
            mhg_dst = f"{unit}.A"
        elif unit.startswith("LSU"):
            mhg_dst = f"{unit}.{'ADDR' if port == 'addr' else 'WDATA'}"
        else:
            mhg_dst = dst
    else:
        mhg_dst = dst

    # Map source
    m_rf_s = re.match(r"^RF_SHARED\.(\d+)$", src, re.IGNORECASE)
    m_brf_s = re.match(r"^BOOL_RF\.(\d+)$", src, re.IGNORECASE)
    m_fu_s = re.match(r"^([A-Za-z]+\d+)\.([A-Za-z0-9_]+)$", src)

    if m_gcu_d and (src in label_to_idx or re.match(r"^\d+$", src)):
        target_ref = src
        mhg_src = f"IMM({src})"
    elif re.match(r"^-?(?:0x[0-9a-fA-F]+|\d+)$", src):
        mhg_src = f"IMM({src})"
    elif src in label_to_idx:
        target_ref = src
        mhg_src = f"IMM({src})"
    elif m_rf_s:
        mhg_src = f"r{int(m_rf_s.group(1))}"
    elif m_brf_s:
        mhg_src = f"r{62 + (int(m_brf_s.group(1)) & 1)}"
    elif src.upper() == "GCU.RA":
        mhg_src = "GCU0.CSR"
    elif m_fu_s:
        unit = m_fu_s.group(1).upper()
        mhg_src = f"{unit}.RDATA" if unit.startswith("LSU") else f"{unit}.RES"
    else:
        mhg_src = src

    return mhg_src, mhg_dst, lane, target_ref


def can_pack_bundle(moves: List[Tuple[str, str, str]]) -> bool:
    """Return True if all (guard, mhg_src, mhg_dst) moves fit into ONE Mahoraga bundle."""
    # Check distinct immediates
    imms: Set[str] = set()
    r_regs: List[str] = []
    w_regs: int = 0
    for _g, s, d in moves:
        if s.startswith("IMM("):
            imms.add(s)
        elif re.match(r"^r\d+$", s, re.IGNORECASE):
            if s not in r_regs:
                r_regs.append(s)
        if re.match(r"^r\d+$", d, re.IGNORECASE):
            w_regs += 1
    if len(imms) > 1 or len(r_regs) > 4 or w_regs > 1:
        return False

    # Map registers to RFR0..3 / RFW0 for bus-matching check
    rfr_map = {r: f"RFR{idx}" for idx, r in enumerate(r_regs)}

    def norm_src(s: str) -> str:
        if s.startswith("IMM("):
            return "IMM"
        return rfr_map.get(s, s)

    def norm_dst(d: str) -> str:
        if re.match(r"^r\d+$", d, re.IGNORECASE):
            return "RFW0"
        return d

    # Determine allowed FMTs based on immediate value
    allowed_fmts = [1, 0, 2]
    if imms:
        imm_expr = next(iter(imms))[4:-1]
        try:
            v = int(imm_expr, 0)
            if v in masm.FMT1_IMM_LUT:
                allowed_fmts = [1, 0, 2]
            elif masm.fits_signed(v, 21):
                allowed_fmts = [0, 2]
            else:
                allowed_fmts = [2]
        except ValueError:
            # Symbolic label: assume fits 21-bit (FMT 0 or 2)
            allowed_fmts = [0, 2]

    pairs = [(norm_src(s), norm_dst(d)) for _g, s, d in moves]

    for fmt in allowed_fmts:
        buses = masm.FMT_BUSES[fmt]
        # Backtracking bus assignment
        used: Set[int] = set()

        def solve(idx: int) -> bool:
            if idx == len(pairs):
                return True
            ns, nd = pairs[idx]
            for b in buses:
                if b not in used and ns in masm.BUS_SRC_MAP[b] and nd in masm.BUS_DST_MAP[b]:
                    used.add(b)
                    if solve(idx + 1):
                        return True
                    used.remove(b)
            return False

        if solve(0):
            return True
    return False


def is_trigger_dst(d: str) -> bool:
    return ".TRIG_" in d


def needs_imm32_spill(src: str, dst: str) -> bool:
    """True if src is a >21-bit IMM targeting a socket not reachable in FMT=10 (e.g. SHIFT0, MUL0)."""
    if not src.startswith("IMM("):
        return False
    expr = src[4:-1].strip()
    try:
        v = int(expr, 0)
    except ValueError:
        return False
    if v in masm.FMT1_IMM_LUT or masm.fits_signed(v, 21):
        return False
    norm_d = "RFW0" if re.match(r"^r\d+$", dst, re.IGNORECASE) else dst
    return not any(norm_d in masm.BUS_DST_MAP[b] for b in masm.FMT_BUSES[2])


def pack_cycle_moves(
    mapped_moves: List[Tuple[Optional[str], str, str, Optional[str], Optional[str]]]
) -> List[Tuple[str, List[Tuple[str, str, str, Optional[str]]]]]:
    """
    Split a single OpenASIP cycle's moves into 1 or more valid Mahoraga bundles:
      - Separate incompatible LANE widths
      - Separate non-triggering moves from triggering moves if bus/IMM/RFW conflicts occur
      - Materialize BOOL_RF guard flags on ALU0 before guarded bundles
    Returns list of (lane, [(guard_str, src_str, dst_str, target_ref), ...]).
    """
    if not mapped_moves:
        return [("1X32", [])]

    # Group by guard if any move uses a BOOL_RF guard
    bundles: List[Tuple[str, List[Tuple[str, str, str, Optional[str]]]]] = []

    # First handle guard setup if any move in this cycle is guarded
    # Wait: if a move has guard ?BOOL_RF.k or !BOOL_RF.k, materialize Z flag from r62/r63
    guards_seen = []
    for g, *_ in mapped_moves:
        if g and g not in guards_seen:
            guards_seen.append(g)

    # Split moves into chunks that share the same LANE and pack into 1 bundle
    # Put non-triggers before triggers so operand latches precede triggers
    ordered = sorted(
        mapped_moves,
        key=lambda m: (2 if m[2].startswith("GCU0.TRIG_") else (1 if is_trigger_dst(m[2]) else 0)),
    )

    # If multiple distinct guards exist in one cycle, emit each guard group separately
    guard_groups: List[List[Tuple[Optional[str], str, str, Optional[str], Optional[str]]]] = []
    if not guards_seen:
        guard_groups = [ordered]
    else:
        # Group by (bool_reg) so we only set ALU0 Z flag once per bool_reg
        by_breg: Dict[Optional[str], List] = {}
        for m in ordered:
            g = m[0]
            breg = None if g is None else ("r62" if g.endswith(".0") else "r63")
            by_breg.setdefault(breg, []).append(m)
        if None in by_breg:
            guard_groups.append(by_breg.pop(None))
        for breg, grp in by_breg.items():
            # Emit Z-flag setup on reserved ALU1: breg -> ALU1.A; IMM(0) -> ALU1.TRIG_OR, then NOP (2-cyc)
            bundles.append(("1X32", [("", breg, "ALU1.A", None), ("", "IMM(0)", "ALU1.TRIG_OR", None)]))
            bundles.append(("1X32", []))
            guard_groups.append(grp)

    for grp in guard_groups:
        cur_lane = "1X32"
        cur_list: List[Tuple[str, str, str, Optional[str]]] = []
        grp_breg = None
        for g, s, d, lane, tref in grp:
            if g is not None and grp_breg is None:
                grp_breg = "r62" if g.endswith(".0") else "r63"
            g_str = "" if g is None else ("NZ?" if g.startswith("?") else "Z?")
            eff_lane = lane or "1X32"
            cand = cur_list + [(g_str, s, d, tref)]
            lane_ok = (not cur_list) or (lane is None) or (eff_lane == cur_lane)
            if lane_ok and can_pack_bundle([(x[0], x[1], x[2]) for x in cand]):
                if lane is not None:
                    cur_lane = eff_lane
                cur_list = cand
            else:
                if cur_list:
                    had_alu = any("ALU0.TRIG_" in x[2] for x in cur_list)
                    bundles.append((cur_lane, cur_list))
                    if had_alu and grp_breg is not None:
                        bundles.append(("1X32", [("", grp_breg, "ALU1.A", None), ("", "IMM(0)", "ALU1.TRIG_OR", None)]))
                        bundles.append(("1X32", []))
                cur_lane = eff_lane
                cur_list = [(g_str, s, d, tref)]
        if cur_list:
            bundles.append((cur_lane, cur_list))

    return bundles


def lower_tpef(tpef_path: Path, adf_path: Path, out_s: Path, out_dmem: Optional[Path]) -> None:
    disasm = run_openasip_tool("tcedisasm", ["-s", str(adf_path), str(tpef_path)])
    instructions, label_to_idx, dmem_bytes = parse_tcedisasm_sections(disasm)
    instructions = reorder_delay_slots(instructions, label_to_idx)

    # Rebuild label_to_idx keyed by orig_idx after delay-slot reordering
    label_to_idx = {}
    for ins in instructions:
        if ins.get("orig_idx") is not None:
            for lbl in ins["labels"]:
                label_to_idx[lbl] = ins["orig_idx"]

    orig_to_new_idx: Dict[int, int] = {}
    all_bundles: List[Tuple[List[str], str, List[Tuple[str, str, str, Optional[str]]], bool]] = []

    emitted_exit = False
    ra_in_r58 = False
    cur_proc = None
    for ins in instructions:
        if ins.get("orig_idx") is not None:
            orig_to_new_idx[ins["orig_idx"]] = len(all_bundles)
        if ins["proc"] != cur_proc:
            cur_proc = ins["proc"]
            ra_in_r58 = False
        if ins["proc"] == "_exit" or "_exit" in ins["labels"]:
            if not emitted_exit:
                all_bundles.append((ins["labels"], "1X32", [], True))
                emitted_exit = True
            continue

        # If any move reads GCU.ra and it hasn't been restored to r58, read CSR 0x02
        reads_ra = any(s.upper() == "GCU.RA" for _, s, _ in ins["moves"])
        pre_labels = list(ins["labels"])
        if reads_ra and not ra_in_r58:
            all_bundles.append((pre_labels, "1X32", [("", "IMM(2)", "GCU0.TRIG_CSR_RD", None)], False))
            all_bundles.append(([], "1X32", [], False))
            pre_labels = []

        mapped = []
        spill_idx = 61
        for g, s, d in ins["moves"]:
            ms, md, lane, tref = map_src_dst(s, d, label_to_idx)
            if s.upper() == "GCU.RA" and ra_in_r58:
                ms = "r58"
            g_str = "" if g is None else ("NZ?" if g.startswith("?") else "Z?")
            if not can_pack_bundle([(g_str, ms, md)]):
                sreg = f"r{spill_idx}"
                spill_idx -= 1
                all_bundles.append((pre_labels, "1X32", [(g_str, ms, sreg, None)], False))
                pre_labels = []
                ms = sreg
            mapped.append((g, ms, md, lane, tref))
            # 1-input SHIFT0 ops (CLZ, POPCNT) read operand from SHIFT0.A in RTL
            if md in ("SHIFT0.TRIG_CLZ", "SHIFT0.TRIG_POPCNT"):
                all_bundles.append((pre_labels, "1X32", [(g_str, ms, "SHIFT0.A", None)], False))
                pre_labels = []
            if d.upper() == "GCU.RA":
                ra_in_r58 = True
            if d.upper() == "GCU.PC.CALL":
                ra_in_r58 = False

        packed = pack_cycle_moves(mapped)
        for p_idx, (lane, b_moves) in enumerate(packed):
            lbls = pre_labels if p_idx == 0 else []
            all_bundles.append((lbls, lane, b_moves, False))

    # Resolve target references using orig_to_new_idx * 16 (via L_k labels)
    lines = [
        "# SPDX-License-Identifier: Apache-2.0",
        f"# Lowered from {tpef_path.name} via tpef_to_mahoraga.py",
    ]
    for b_idx, (lbls, lane, b_moves, is_halt) in enumerate(all_bundles):
        for lbl in lbls:
            lines.append(f"{lbl}:")
        if is_halt:
            lines.append(f"L_{b_idx}: HALT")
            continue
        if not b_moves:
            lines.append(f"L_{b_idx}: NOP")
            continue
        parts = []
        if lane != "1X32":
            parts.append(f"LANE={lane}")
        for g_str, s, d, tref in b_moves:
            if tref is not None:
                if tref in label_to_idx:
                    new_target = orig_to_new_idx.get(label_to_idx[tref], b_idx)
                    s_out = f"IMM(L_{new_target})"
                else:
                    orig_t = int(tref)
                    new_target = orig_to_new_idx.get(orig_t, b_idx)
                    s_out = f"IMM(L_{new_target})"
            else:
                s_out = s
            parts.append(f"{g_str}{s_out} -> {d}")
        lines.append(f"L_{b_idx}: {'; '.join(parts)}")

    out_s.parent.mkdir(parents=True, exist_ok=True)
    out_s.write_text("\n".join(lines) + "\n")
    print(f"[tpef_to_mahoraga] Lowered {len(instructions)} TPEF insns -> {len(all_bundles)} Mahoraga bundles -> {out_s}")

    if out_dmem is not None:
        # Pack dmem_bytes into 32-bit little-endian words (matching mem_dmem_tdp.vhd)
        while len(dmem_bytes) % 4 != 0:
            dmem_bytes.append(0)
        words = []
        for i in range(0, len(dmem_bytes), 4):
            w = (dmem_bytes[i] |
                 (dmem_bytes[i + 1] << 8) |
                 (dmem_bytes[i + 2] << 16) |
                 (dmem_bytes[i + 3] << 24))
            words.append(f"{w:08x}")
        if not words:
            words = ["00000000"]
        out_dmem.parent.mkdir(parents=True, exist_ok=True)
        out_dmem.write_text("\n".join(words) + "\n")
        print(f"[tpef_to_mahoraga] Wrote {len(words)} DMEM words -> {out_dmem}")


def main() -> int:
    ap = argparse.ArgumentParser(description="Lower OpenASIP .tpef to Mahoraga v0.4 .s + DMEM .hex")
    ap.add_argument("tpef", type=Path, help="Input .tpef file")
    ap.add_argument("-a", "--adf", type=Path, default=DEFAULT_ADF, help="Path to mahoraga.adf")
    ap.add_argument("-o", "--output", type=Path, required=True, help="Output Mahoraga .s path")
    ap.add_argument("--dmem", type=Path, default=None, help="Optional output DMEM .hex path")
    args = ap.parse_args()

    lower_tpef(args.tpef, args.adf, args.output, args.dmem)
    return 0


if __name__ == "__main__":
    sys.exit(main())
