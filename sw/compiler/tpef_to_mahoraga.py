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
    "LD32": ("LD_W", "1X32"),
    "LDH": ("LD_H", "1X32"),
    "LD16": ("LD_H", "1X32"),
    "LDHU": ("LD_HU", "1X32"),
    "LDU16": ("LD_HU", "1X32"),
    "LDQ": ("LD_B", "1X32"),
    "LD8": ("LD_B", "1X32"),
    "LDQU": ("LD_BU", "1X32"),
    "LDU8": ("LD_BU", "1X32"),
    "STW": ("ST_W", "1X32"),
    "ST32": ("ST_W", "1X32"),
    "STH": ("ST_H", "1X32"),
    "ST16": ("ST_H", "1X32"),
    "STQ": ("ST_B", "1X32"),
    "ST8": ("ST_B", "1X32"),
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
            non_ctrl = [m for m in ctrl_ins["moves"] if not is_ctrl_move(m[2])]
            only_ctrl = [m for m in ctrl_ins["moves"] if is_ctrl_move(m[2])]
            if non_ctrl:
                # Keep non-control moves at exact original cycle T, then ds_ins at T+1, then jump/call at T+2
                out_final.append({
                    "orig_idx": ctrl_ins["orig_idx"],
                    "labels": ctrl_ins["labels"],
                    "proc": ctrl_ins["proc"],
                    "moves": non_ctrl,
                })
                if ds_ins["moves"]:
                    out_final.append(ds_ins)
                out_final.append({
                    "orig_idx": None,
                    "labels": [],
                    "proc": ctrl_ins["proc"],
                    "moves": only_ctrl,
                })
            else:
                # Pure jump/call: move delay slot before jump/call, preserving orig_idx on first insn
                if ds_ins["moves"]:
                    reads_fu = any(
                        any(k in s.upper() for k in (".OUT", ".RDATA"))
                        for _, s, _ in ds_ins["moves"]
                    )
                    if reads_fu:
                        out_final.append({
                            "orig_idx": ctrl_ins["orig_idx"],
                            "labels": ctrl_ins["labels"] + ds_ins["labels"],
                            "proc": ctrl_ins["proc"],
                            "moves": [],
                        })
                        ds_ins["orig_idx"] = None
                        ds_ins["labels"] = []
                    else:
                        ds_ins["orig_idx"] = ctrl_ins["orig_idx"]
                        ds_ins["labels"] = ctrl_ins["labels"] + ds_ins["labels"]
                    ctrl_ins["orig_idx"] = None
                    ctrl_ins["labels"] = []
                    out_final.append(ds_ins)
                out_final.append(ctrl_ins)
            # Every Mahoraga JUMP/CALL has a 1-cycle delay slot; append a NOP delay slot
            # since ds_ins was hoisted before ctrl_ins so the next block is never
            # accidentally executed as the delay slot.
            out_final.append({
                "orig_idx": None,
                "labels": [],
                "proc": ctrl_ins["proc"],
                "moves": [],
            })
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
    guard_groups: List[Tuple[Optional[str], List[Tuple[Optional[str], str, str, Optional[str], Optional[str]]]]] = []
    if not guards_seen:
        guard_groups = [(None, ordered)]
    else:
        # Process guarded groups BEFORE unguarded triggers so unguarded triggers
        # fire in the final bundle of this instruction (not before ALU1+2NOPs).
        by_breg: Dict[Optional[str], List] = {}
        for m in ordered:
            g = m[0]
            breg = None if g is None else ("r62" if g.endswith(".0") else "r63")
            by_breg.setdefault(breg, []).append(m)
        unguarded_tail = by_breg.pop(None, None)
        for breg, grp in by_breg.items():
            guard_groups.append((breg, grp))
        if unguarded_tail is not None:
            guard_groups.append((None, unguarded_tail))

    for breg_setup, grp in guard_groups:
        if breg_setup is not None:
            # Emit Z-flag setup on reserved ALU1: test bit[0] only (BOOL_RF is 1-bit)
            bundles.append(("1X32", [("", breg_setup, "ALU1.A", None), ("", "IMM(1)", "ALU1.TRIG_AND", None)]))
            bundles.append(("1X32", []))
            bundles.append(("1X32", []))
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
            raw_hazard = any(s == prev_d for _, _, prev_d, _ in cur_list if re.match(r"^r\d+$", prev_d))
            # If multiple FUs in this cycle need post-trigger RFW0 saves, keep at most 1 FU trigger per bundle
            # so each FU's save_after_trig runs at exact trig_b + 1.
            trig_conflict = (
                is_trigger_dst(d)
                and any(is_trigger_dst(px[2]) and px[2].split(".")[0] != d.split(".")[0] for px in cur_list)
                and len({px[2].split(".")[0] for px in grp if is_trigger_dst(px[2])}) > 1
            )
            if lane_ok and not raw_hazard and not trig_conflict and can_pack_bundle([(x[0], x[1], x[2]) for x in cand]):
                if lane is not None:
                    cur_lane = eff_lane
                cur_list = cand
            else:
                if cur_list:
                    had_alu = any("ALU0.TRIG_" in x[2] for x in cur_list)
                    bundles.append((cur_lane, cur_list))
                    if had_alu and grp_breg is not None:
                        bundles.append(("1X32", [("", grp_breg, "ALU1.A", None), ("", "IMM(1)", "ALU1.TRIG_AND", None)]))
                        bundles.append(("1X32", []))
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

    # Pre-scan in-flight FU hazards: if TPEF insn i triggers FU (latency L) and insn i+k
    # (1 <= k < L) reads FU's output (either straight-line or across a jump to T_idx),
    # insn i+k is reading an OLDER result. Expanding insn i can push insn i+k past trig_b + L,
    # clobbering FU.RES. Save FU.RES -> dedicated scratch reg at trig_b + 1 and redirect insn i+k.
    # Also build orig_idx -> list_idx map to follow jumps across basic blocks.
    orig_to_list_idx: Dict[int, int] = {}
    for li, ins in enumerate(instructions):
        if ins.get("orig_idx") is not None:
            orig_to_list_idx[ins["orig_idx"]] = li

    def get_jump_target_list_idx(ins_moves) -> Optional[int]:
        for _, s, d in ins_moves:
            if d.upper() in ("GCU.PC.JUMP", "GCU.PC.CALL"):
                su = s.strip()
                if su in label_to_idx:
                    return orig_to_list_idx.get(label_to_idx[su])
                try:
                    return orig_to_list_idx.get(int(su, 0))
                except ValueError:
                    pass
        return None

    fu_lat = {"ALU0": 2, "SHIFT0": 2, "MUL0": 2, "LSU0": 3, "LSU1": 3}
    fu_save_pool = ["r57", "r56", "r55", "r54", "r53", "r52", "r51", "r50", "r49", "r48"]
    pool_idx = 0
    save_after_trig: Dict[int, Dict[str, str]] = {}
    redirect_fu_read: Dict[Tuple[int, str], str] = {}
    for i, ins in enumerate(instructions):
        triggered_fus: Set[str] = set()
        for _, _, d in ins["moves"]:
            du = d.upper()
            pfx = d.split(".")[0].upper()
            if pfx in fu_lat and (".IN2." in du or ".ADDR." in du):
                triggered_fus.add(pfx)
        for fu in sorted(triggered_fus):
            lat = fu_lat[fu]
            # BFS/walk up to lat-1 logical cycles forward, following both jump targets and
            # conditional fallthroughs across 0-cycle only_ctrl + NOP wrappers.
            frontier: List[int] = [i]
            for k in range(1, lat):
                next_frontier: List[int] = []
                for cur_li in frontier:
                    nxt_li = cur_li + 1
                    if nxt_li >= len(instructions):
                        continue
                    nxt = instructions[nxt_li]
                    candidates: List[int] = []
                    if nxt.get("orig_idx") is None and nxt["moves"]:
                        # 0-cycle only_ctrl inserted by reorder_delay_slots
                        trig_guards = {g for g, _, d in instructions[i]["moves"] if d.upper().startswith(f"{fu}.") and (".IN2." in d.upper() or ".ADDR." in d.upper())}
                        ctrl_guards = {g for g, _, d in nxt["moves"] if d.upper() in ("GCU.PC.JUMP", "GCU.PC.CALL")}
                        # If trigger and jump have strictly opposite guards on the same BOOL_RF,
                        # the trigger never executes when the jump is taken.
                        opp_guard = (
                            len(trig_guards) == 1 and len(ctrl_guards) == 1
                            and None not in trig_guards and None not in ctrl_guards
                            and next(iter(trig_guards))[1:] == next(iter(ctrl_guards))[1:]
                            and next(iter(trig_guards))[0] != next(iter(ctrl_guards))[0]
                        )
                        tgt_li = get_jump_target_list_idx(nxt["moves"])
                        if tgt_li is not None and not opp_guard:
                            candidates.append(tgt_li)
                        # If conditional (any move has a guard), also follow fallthrough past NOP
                        if any(g is not None for g, _, _ in nxt["moves"]):
                            ft_li = nxt_li + 2 if (nxt_li + 1 < len(instructions) and not instructions[nxt_li + 1]["moves"]) else nxt_li + 1
                            if ft_li < len(instructions):
                                candidates.append(ft_li)
                    elif not nxt["moves"] and not nxt["labels"] and cur_li > i and any(is_ctrl_move(d) for _, _, d in instructions[cur_li]["moves"]):
                        # NOP after normal ctrl insn: follow fallthrough + jump target
                        if nxt_li + 1 < len(instructions):
                            candidates.append(nxt_li + 1)
                    else:
                        candidates.append(nxt_li)

                    for cand_li in candidates:
                        cand = instructions[cand_li]
                        reads_fu = any(
                            s.upper().startswith(f"{fu}.") and (".OUT" in s.upper() or ".RDATA" in s.upper())
                            for _, s, _ in cand["moves"]
                        )
                        if reads_fu:
                            sreg_alloc = save_after_trig.get(i, {}).get(fu) or redirect_fu_read.get((cand_li, fu))
                            if sreg_alloc is None:
                                sreg_alloc = fu_save_pool[pool_idx % len(fu_save_pool)]
                                pool_idx += 1
                            redirect_fu_read[(cand_li, fu)] = sreg_alloc
                            save_after_trig.setdefault(i, {})[fu] = sreg_alloc
                        if any(d.upper().startswith(f"{fu}.") and (".IN2." in d.upper() or ".ADDR." in d.upper()) for _, _, d in cand["moves"]):
                            continue
                        tgt_li = get_jump_target_list_idx(cand["moves"])
                        if tgt_li is not None:
                            next_frontier.append(cand_li)
                            continue
                        if any(is_ctrl_move(d) for _, _, d in cand["moves"]):
                            continue
                        next_frontier.append(cand_li)
                frontier = next_frontier

    emitted_exit = False
    ra_in_r58 = False
    alu0_in1_dirty = False
    cur_proc = None
    for ins_idx, ins in enumerate(instructions):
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

        # Order moves in cycle: (1) non-triggering FU reads (to beat in-flight overwrites),
        # (2) other non-triggers / spills, (3) non-GCU triggers, (4) GCU triggers.
        def move_prio(item):
            _g, _s, _d = item
            is_fu_src = any(k in _s.upper() for k in (".OUT", ".RDATA"))
            is_t = ".TRIG_" in _d.upper() or (
                re.match(r"^[A-Za-z]+\d+\.[A-Za-z0-9_]+\.[A-Za-z0-9_]+$", _d) is not None
            ) or _d.upper().startswith("GCU.PC.")
            if _d.upper().startswith("GCU.PC."):
                return 3
            if is_t:
                return 2
            if is_fu_src:
                return 0
            return 1

        # Swap operands for GT / GTU (in1 > in2  <==>  in2 < in1 via CMP_LTS / CMP_LTU).
        # Shadow ALU0.in1 in RF_SHARED.59 whenever written so cross-cycle GT/GTU reuses work.
        raw_moves = list(ins["moves"])
        has_in1_write = any(d.upper() == "ALU0.IN1" for _, _, d in raw_moves)
        has_gt = any(d.upper().startswith("ALU0.IN2.GT") for _, _, d in raw_moves)
        if has_gt:
            for idx_t, (gt_g, gt_s, gt_d) in enumerate(list(raw_moves)):
                du = gt_d.upper()
                if du.endswith(".GT") or du.endswith(".GTU"):
                    fu_pfx = gt_d.split(".")[0].upper()
                    found_a = False
                    for idx_a, (ga_g, ga_s, ga_d) in enumerate(raw_moves):
                        if ga_d.upper() == f"{fu_pfx}.IN1" and ga_g == gt_g:
                            raw_moves[idx_a] = (ga_g, gt_s, ga_d)
                            raw_moves[idx_t] = (gt_g, ga_s, gt_d)
                            found_a = True
                            if fu_pfx == "ALU0":
                                raw_moves.append((ga_g, ga_s, "RF_SHARED.59"))
                                alu0_in1_dirty = True
                            break
                    if not found_a and fu_pfx == "ALU0":
                        raw_moves[idx_t] = (gt_g, "RF_SHARED.59", gt_d)
                        raw_moves.append((gt_g, gt_s, f"{fu_pfx}.in1"))
                        alu0_in1_dirty = True
        else:
            if has_in1_write:
                for ga_g, ga_s, ga_d in list(raw_moves):
                    if ga_d.upper() == "ALU0.IN1" and ga_s.upper() != "RF_SHARED.59":
                        raw_moves.append((ga_g, ga_s, "RF_SHARED.59"))
                alu0_in1_dirty = False
            elif alu0_in1_dirty and any(d.upper().startswith("ALU0.IN2.") for _, _, d in raw_moves):
                trig_g = next((g for g, _, d in raw_moves if d.upper().startswith("ALU0.IN2.")), None)
                raw_moves.append((trig_g, "RF_SHARED.59", "ALU0.in1"))
                alu0_in1_dirty = False

        mapped = []
        spill_idx = 61
        pre_spills = []
        for g, s, d in sorted(raw_moves, key=move_prio):
            ms, md, lane, tref = map_src_dst(s, d, label_to_idx)
            # Redirect in-flight FU read if an earlier trigger saved it before clobbering
            for fu_k in fu_lat:
                if (ins_idx, fu_k) in redirect_fu_read and ms.startswith(f"{fu_k}."):
                    ms = redirect_fu_read[(ins_idx, fu_k)]
                    break
            if s.upper() == "GCU.RA" and ra_in_r58:
                ms = "r58"
            g_str = "" if g is None else ("NZ?" if g.startswith("?") else "Z?")
            if not can_pack_bundle([(g_str, ms, md)]):
                sreg = f"r{spill_idx}"
                spill_idx -= 1
                pre_spills.append((g, ms, sreg, None, None))
                ms = sreg
            mapped.append((g, ms, md, lane, tref))
            # 1-input SHIFT0 ops (CLZ, POPCNT) read operand from SHIFT0.A in RTL
            if md in ("SHIFT0.TRIG_CLZ", "SHIFT0.TRIG_POPCNT"):
                pre_spills.append((g, ms, "SHIFT0.A", None, None))
            if d.upper() == "GCU.RA":
                ra_in_r58 = True
            if d.upper() == "GCU.PC.CALL":
                ra_in_r58 = False

        # Emit any FU-result reads (unguarded directly, or guarded saved to r57/r56) FIRST at cycle T
        # BEFORE spills or ALU1+2NOP guard setups so in-flight FU results are never overwritten!
        spill_regs_used = {sp[2] for sp in pre_spills}
        early_bundles_moves = []
        save_idx = 47
        saved_fu_map: Dict[str, str] = {}
        new_mapped = []
        # Snapshot any RF register (r0..r43) that is BOTH read and written in this cycle (WAR hazard
        # if pack_cycle_moves splits the guarded write and unguarded read across bundles).
        rf_written = {md for _, _, md, _, _ in mapped if re.match(r"^r\d+$", md)}
        rf_read = {ms for _, ms, _, _, _ in mapped if re.match(r"^r\d+$", ms)}
        war_regs = sorted(rf_written & rf_read)
        war_map: Dict[str, str] = {}
        for wr in war_regs:
            sreg = f"r{save_idx}"
            save_idx -= 1
            war_map[wr] = sreg
            early_bundles_moves.append((None, wr, sreg, None, None))
        if war_map:
            mapped = [
                (g, war_map.get(ms, ms), md, lane, tref)
                for g, ms, md, lane, tref in mapped
            ]

        has_guards = any(x[0] is not None for x in mapped)
        for g, ms, md, lane, tref in mapped:
            is_fu_read = (".RES" in ms or ".RDATA" in ms) and ms not in spill_regs_used
            if is_fu_read and g is None and not is_trigger_dst(md) and not (md in ("r62", "r63") and has_guards):
                early_bundles_moves.append((None, ms, md, lane, tref))
            elif is_fu_read and (g is not None or (md in ("r62", "r63") and has_guards)) and (pre_spills or has_guards):
                if ms not in saved_fu_map:
                    sreg = f"r{save_idx}"
                    save_idx -= 1
                    saved_fu_map[ms] = sreg
                    early_bundles_moves.append((None, ms, sreg, None, None))
                new_mapped.append((g, saved_fu_map[ms], md, lane, tref))
            else:
                new_mapped.append((g, ms, md, lane, tref))

        if early_bundles_moves and (war_map or pre_spills or any(x[0] is not None for x in mapped)):
            early_packed = pack_cycle_moves(early_bundles_moves)
            for p_idx, (lane, b_moves) in enumerate(early_packed):
                all_bundles.append((pre_labels if p_idx == 0 else [], lane, b_moves, False))
            pre_labels = []
            mapped = new_mapped

        # If any move reads BOOL_RF.0/1 (r62/r63) as a data source (not a guard),
        # mask bit[0] via reserved ALU1 into r45/r44 so 0xFFFFFFFF -> 0x00000001.
        bool_data_reads = sorted({
            ms for _, ms, _, _, _ in mapped if ms in ("r62", "r63")
        })
        if bool_data_reads:
            bmask_map: Dict[str, str] = {}
            for bm in bool_data_reads:
                dst_tmp = "r45" if bm == "r62" else "r44"
                bmask_map[bm] = dst_tmp
                all_bundles.append((pre_labels, "1X32", [("", bm, "ALU1.A", None), ("", "IMM(1)", "ALU1.TRIG_AND", None)], False))
                pre_labels = []
                all_bundles.append(([], "1X32", [], False))
                all_bundles.append(([], "1X32", [], False))
                all_bundles.append(([], "1X32", [("", "ALU1.RES", dst_tmp, None)], False))
            mapped = [
                (g, bmask_map.get(ms, ms), md, lane, tref)
                for g, ms, md, lane, tref in mapped
            ]
            pre_spills = [
                (g, bmask_map.get(ms, ms), md, lane, tref)
                for g, ms, md, lane, tref in pre_spills
            ]

        # Run ALU1 guard setup BEFORE guarded spills & triggers inside pack_cycle_moves
        mapped = pre_spills + mapped
        packed = pack_cycle_moves(mapped)
        saved_done: Set[str] = set()
        for p_idx, (lane, b_moves) in enumerate(packed):
            lbls = pre_labels if p_idx == 0 else []
            all_bundles.append((lbls, lane, b_moves, False))
            if ins_idx in save_after_trig:
                # Immediately after the bundle that triggers FU, save the previous FU.RES
                # at trig_b + 1 (before any unguarded_tail pushes us to trig_b + 2).
                trig_here = [
                    (fu_k, sreg_v) for fu_k, sreg_v in sorted(save_after_trig[ins_idx].items())
                    if fu_k not in saved_done and any(
                        d.startswith(f"{fu_k}.TRIG_") for _, _, d, _ in b_moves
                    )
                ]
                if trig_here:
                    save_moves = []
                    for fu_k, sreg_v in trig_here:
                        saved_done.add(fu_k)
                        src_port = f"{fu_k}.RDATA" if fu_k.startswith("LSU") else f"{fu_k}.RES"
                        save_moves.append((None, src_port, sreg_v, "1X32", None))
                    for _, sm in pack_cycle_moves(save_moves):
                        all_bundles.append(([], "1X32", sm, False))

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
