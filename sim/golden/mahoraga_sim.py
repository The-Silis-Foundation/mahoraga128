#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Mahoraga v0 - Cycle-Accurate Python Golden Reference Simulator
Matches the exact registered FU & pipeline latency contract of mahoraga_core.vhd.
"""
from __future__ import annotations
import argparse
import sys
from pathlib import Path
from typing import Dict, List, Tuple

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "asm"))
from mahoraga_asm import (
    ALU_OPS, BUS_DST_MAP, BUS_SRC_MAP, GCU_OPS, LSU_OPS, MUL_OPS, SHIFT_OPS
)

XLEN = 32
MASK32 = 0xFFFFFFFF


def sext(val: int, bits: int) -> int:
    sign_bit = 1 << (bits - 1)
    val &= (1 << bits) - 1
    return (val - (1 << bits)) if (val & sign_bit) else val


def s32(val: int) -> int:
    return sext(val, 32)


def u32(val: int) -> int:
    return val & MASK32


def eval_alu_lane(w: int, a: int, b: int, m: int, opc: str) -> Tuple[int, int, int]:
    mask = (1 << w) - 1
    ua = a & mask
    ub = b & mask
    um = m & mask
    sa = sext(ua, w)
    sb = sext(ub, w)
    max_s = (1 << (w - 1)) - 1
    min_s = -(1 << (w - 1))
    carry = 0
    res = 0

    if opc == "ADD":
        s = ua + ub
        res = s & mask
        carry = (s >> w) & 1
    elif opc == "SUB":
        d = ua - ub
        res = d & mask
        carry = 0 if d < 0 else 1
    elif opc == "ADD_SAT":
        s = sa + sb
        if s > max_s:
            res, carry = max_s & mask, 1
        elif s < min_s:
            res, carry = min_s & mask, 1
        else:
            res = s & mask
    elif opc == "SUB_SAT":
        d = sa - sb
        if d > max_s:
            res, carry = max_s & mask, 1
        elif d < min_s:
            res, carry = min_s & mask, 1
        else:
            res = d & mask
    elif opc == "MIN":
        res = (sa if sa < sb else sb) & mask
    elif opc == "MAX":
        res = (sa if sa > sb else sb) & mask
    elif opc == "AND":
        res = ua & ub
    elif opc == "OR":
        res = ua | ub
    elif opc == "XOR":
        res = ua ^ ub
    elif opc == "NOT":
        res = (~ub) & mask
    elif opc == "CMP_EQ":
        res = mask if ua == ub else 0
    elif opc == "CMP_LTU":
        res = mask if ua < ub else 0
    elif opc == "CMP_LTS":
        res = mask if sa < sb else 0
    elif opc == "SELECT_MASK":
        res = (ua & um) | (ub & (~um & mask))
    elif opc == "CMP_GTU":
        res = mask if ua > ub else 0
    elif opc == "CMP_GTS":
        res = mask if sa > sb else 0

    nz = 1 if res != 0 else 0
    return res, carry, nz


class MahoragaGoldenSim:
    def __init__(
        self,
        imem_words: List[int],
        imem_depth: int = 1024,
        dmem_depth: int = 4096,
        alu_latency: int = 2,
        bundle_w: int = 128,
        num_buses: int = 8,
        priv_en: bool = False,
        mmu_en: bool = False,
        tlb_entries: int = 16,
        fault_pc: Optional[int] = None,
        irq_pc: Optional[int] = None,
        linux_soc: bool = False,
        ext_ram_words: Optional[List[int]] = None,
        uart_out: Optional[bytearray] = None,
    ):
        self.imem = list(imem_words) + [0] * max(0, imem_depth - len(imem_words))
        self.dmem = [0] * dmem_depth  # 32-bit words
        self.alu_latency = int(alu_latency)
        self.bundle_w = int(bundle_w)
        self.num_buses = int(num_buses)
        self.pc_inc = self.bundle_w // 8
        self.pc_shift = 3 if self.bundle_w == 64 else 4
        self.priv_en = bool(priv_en or mmu_en)
        self.mmu_en = bool(mmu_en)
        self.tlb_entries = int(tlb_entries)
        self.fault_pc = fault_pc
        self.fault_fired = False
        self.irq_pc = irq_pc
        self.irq_fired = False
        self.linux_soc = bool(linux_soc)
        self.ext_ram: List[int] = list(ext_ram_words) if ext_ram_words else [0] * 16384
        self.uart_out = uart_out
        self.clint_mtime = 0
        self.clint_mtimecmp = 0xFFFFFFFFFFFFFFFF
        self.uart_rdata = 0
        self.clint_rdata = 0
        self.ext_rdata = 0
        self.sel_uart_q = 0
        self.sel_clint_q = 0
        self.sel_syscon_q = 0
        self.sel_ext_q = 0
        self.syscon_halt = 0
        self.syscon_code = 0
        # Privilege / Trap CSRs (active only when priv_en=True)
        self.SSTATUS_MASK = 0x000C0122
        self.priv_mode = 3  # PRIV_M
        self.mstatus = 0
        self.mtvec = 0
        self.mepc = 0
        self.mcause = 0
        self.mtval = 0
        self.mie = 0
        self.mscratch = 0
        self.medeleg = 0
        self.mideleg = 0
        self.stvec = 0
        self.sepc = 0
        self.scause = 0
        self.stval = 0
        self.sscratch = 0
        self.satp = 0
        self.sfence_reg = 0
        # Sv32 2-tier TLB & PTW FSM (active only when mmu_en=True)
        self.tlb: List[dict] = [{"valid": 0} for _ in range(self.tlb_entries)]
        self.last_itlb: dict = {"valid": 0}
        self.last_dtlb: dict = {"valid": 0}
        self.l0_i_ctx = 0
        self.l0_i_ex_ok = 0
        self.l0_d_ctx = 0
        self.l0_d_rd_ok = 0
        self.l0_d_wr_ok = 0
        self.tlb_repl = 0
        self.ptw_state = "IDLE"
        self.ptw_va = 0
        self.ptw_fetch = 0
        self.ptw_store = 0
        self.ptw_addr = 0
        self.ptw_rdata = 0

        # Pipeline & GCU state
        self.if_valid = 0
        self.imem_rdata = 0
        self.rep_act = 0
        self.rep_inst = 0
        self.rep_cnt = 0
        self.pc_fetch = 0
        self.pc_exec = 0
        self.link_reg = 0
        self.tbl_base = 0
        self.tbl_stride = 4
        self.tbl_jump_pend = 0
        self.tbl_idx = 0
        self.gcu_a = 0
        self.gcu_csr = 0
        self.gcu_redirect = 0
        self.halted = 0
        self.wcoll_reg = 0
        self.wcoll_sticky = 0
        self.err_sticky = 0
        self.rf_sink_en = 0
        self.rf_sink_idx = 0
        self.flags = {"z": 0, "c": 0, "any": 0, "all": 0, "ev": 0, "b0": 0, "b1": 0}

        # Shared RF (64 x 32: RF_A r0..31 + RF_B r32..63)
        self.rf = [0] * 64
        self.rf_ind_vec = 0  # 15-bit packed for RF_A: [4:0]=RFW0, [9:5]=RFR0, [14:10]=RFR1

        # 2x ALU_SWAR
        self.alu = [
            {"a": 0, "b": 0, "m": 0, "opc": "ADD", "lane": 0, "trig": 0, "res": 0,
             "fwe": 0, "fz": 0, "fc": 0, "fany": 0, "fall": 0}
            for _ in range(2)
        ]

        # 1x SHIFT_PERM (2-stage chunked PEXT)
        self.shf = {"a": 0, "b": 0, "c": 0, "opc": "SLL", "lane": 0, "trig": 0, "res": 0,
                    "pext_pend": 0, "pext_res": 0}

        # 1x MUL_DIV (2-stage pipelined MUL/MAC/DOT + iterative DIV/REM)
        self.mul = {"a": 0, "b": 0, "opc": "MUL", "trig": 0, "acc": 0, "res": 0,
                    "s1_val": 0, "s1_opc": "MUL", "s1_prod": 0, "s1_dot": 0,
                    "div_cnt": 0, "div_res": 0}

        # 2x LSU
        self.lsu = [
            {"base": 0, "wdata": 0, "off": 0, "opc": "LD_W", "req_pend": 0,
             "rsp_pend": 0, "rsp_opc": "LD_W", "rsp_boff": 0, "rdata": 0, "dmem_rdata": 0}
            for _ in range(2)
        ]

        # Reverse DST maps
        self.rev_dst = []
        for b in range(8):
            self.rev_dst.append({v: k for k, v in BUS_DST_MAP[b].items()})
        if self.num_buses < 5:
            self.rev_dst[0][30] = "GCU0.TRIG_JUMP"
            self.rev_dst[0][31] = "GCU0.TRIG_CALL"
            self.rev_dst[1][27] = "LSU0.WDATA"
            self.rev_dst[1][28] = "GCU0.TRIG_TBL_BASE"
            self.rev_dst[1][29] = "GCU0.TRIG_TBL_JUMP"
            for i, op in enumerate(LSU_OPS):
                self.rev_dst[3][15 + i] = f"LSU0.TRIG_{op}"
            for i, op in enumerate(["LR_W", "SC_W", "LR_D", "SC_D"]):
                self.rev_dst[3][25 + i] = f"LSU0.TRIG_{op}"
        else:
            for i, op in enumerate(["LR_W", "SC_W", "LR_D", "SC_D"]):
                self.rev_dst[2][25 + i] = f"LSU0.TRIG_{op}"
                self.rev_dst[1][27 + i] = f"LSU1.TRIG_{op}"

        # Profiling counters for --profile
        self.prof = {
            "cycles": 0,
            "bus": [0] * 8,
            "fu": {"ALU0": 0, "ALU1": 0, "SHIFT_PERM": 0, "MUL_DIV": 0, "LSU0": 0, "LSU1": 0, "GCU": 0},
            "rfw0": 0, "rfw1": 0, "bool_rf": 0, "rf_ind": 0, "repeat": 0,
            "ops": {},
        }

    def eval_guard(self, g: int) -> bool:
        if g == 0:
            return True
        if g == 1:
            return self.flags["z"] == 1
        if g == 2:
            return self.flags["z"] == 0
        if g == 3:
            return self.flags["b0"] == 1
        if g == 4:
            return self.flags["b0"] == 0
        if g == 5:
            return self.flags["any"] == 1
        if g == 6:
            return self.flags["b1"] == 0
        if g == 7:
            return self.flags["b1"] == 1
        return False

    def _decode_g2(self, g2: int) -> int:
        return (0, 3, 4, 7)[g2 & 0x3]

    def decode_bundle(self, inst: int):
        if self.bundle_w == 64:
            fmt = (inst >> 62) & 0x3
            lane = (inst >> 60) & 0x3
            repeat = (inst >> 56) & 0xF
            halt = (inst >> 55) & 0x1
            f_r0 = (inst >> 50) & 0x1F
            f_r1 = (inst >> 45) & 0x1F
            f_w0 = (inst >> 40) & 0x1F
            rfr = [(0, f_r0), (0, f_r1), (0, 32), (0, 32)]
            rfw = ((0, f_w0), (0, 32))
            slots: Dict[int, Tuple[int, str, str]] = {}
            imm = 0

            def dec_slot64(b: int, g: int, s: int, d: int):
                s_name = BUS_SRC_MAP[b][s]
                d_name = self.rev_dst[b].get(d, "NONE")
                slots[b] = (g, s_name, d_name)

            if fmt == 0:  # 2-bus + IMM19
                dec_slot64(0, (inst >> 37) & 0x7, (inst >> 34) & 0x7, (inst >> 29) & 0x1F)
                dec_slot64(1, self._decode_g2((inst >> 27) & 0x3), (inst >> 24) & 0x7, (inst >> 19) & 0x1F)
                imm = u32(sext(inst & ((1 << 19) - 1), 19))
            elif fmt == 1:  # 4-bus compact (G2+S3+D5)
                dec_slot64(0, self._decode_g2((inst >> 38) & 0x3), (inst >> 35) & 0x7, (inst >> 30) & 0x1F)
                dec_slot64(1, self._decode_g2((inst >> 28) & 0x3), (inst >> 25) & 0x7, (inst >> 20) & 0x1F)
                dec_slot64(2, self._decode_g2((inst >> 18) & 0x3), (inst >> 15) & 0x7, (inst >> 10) & 0x1F)
                dec_slot64(3, self._decode_g2((inst >> 8) & 0x3), (inst >> 5) & 0x7, inst & 0x1F)
            elif fmt == 2:  # 1-bus unguarded + IMM32
                dec_slot64(0, 0, (inst >> 37) & 0x7, (inst >> 32) & 0x1F)
                imm = u32(inst & 0xFFFFFFFF)
            return fmt, lane, repeat, halt, rfr, rfw, slots, imm

        fmt = (inst >> 126) & 0x3
        lane = (inst >> 124) & 0x3
        repeat = (inst >> 120) & 0xF
        halt = (inst >> 119) & 0x1

        f_r0 = (inst >> 111) & 0x3F
        f_r1 = (inst >> 105) & 0x3F
        f_r2 = (inst >> 100) & 0x1F
        f_r3 = (inst >> 95) & 0x1F
        f_w0 = (inst >> 89) & 0x3F
        f_w1 = (inst >> 84) & 0x1F
        rfr = [
            ((f_r0 >> 5) & 1, f_r0 & 0x1F),
            ((f_r1 >> 5) & 1, f_r1 & 0x1F),
            (0, 32 + f_r2),
            (0, 32 + f_r3),
        ]
        rfw = (((f_w0 >> 5) & 1, f_w0 & 0x1F), (0, 32 + f_w1))

        slots: Dict[int, Tuple[int, str, str]] = {}
        imm = 0

        def dec_slot(b: int, raw: int, dbits: int):
            g = (raw >> (3 + dbits)) & 0x7
            s = (raw >> dbits) & 0x7
            d = raw & ((1 << dbits) - 1)
            s_name = BUS_SRC_MAP[b][s]
            d_name = self.rev_dst[b].get(d, "NONE")
            slots[b] = (g, s_name, d_name)

        if fmt == 0:
            dec_slot(0, (inst >> 73) & 0x7FF, 5)
            dec_slot(1, (inst >> 62) & 0x7FF, 5)
            dec_slot(2, (inst >> 51) & 0x7FF, 5)
            dec_slot(3, (inst >> 41) & 0x3FF, 4)
            dec_slot(4, (inst >> 31) & 0x3FF, 4)
            dec_slot(6, (inst >> 21) & 0x3FF, 4)
            imm = u32(sext(inst & ((1 << 21) - 1), 21))
        elif fmt == 1:
            dec_slot(0, (inst >> 73) & 0x7FF, 5)
            dec_slot(1, (inst >> 62) & 0x7FF, 5)
            dec_slot(2, (inst >> 51) & 0x7FF, 5)
            dec_slot(3, (inst >> 41) & 0x3FF, 4)
            dec_slot(4, (inst >> 31) & 0x3FF, 4)
            dec_slot(5, (inst >> 21) & 0x3FF, 4)
            dec_slot(6, (inst >> 11) & 0x3FF, 4)
            dec_slot(7, (inst >> 2) & 0x1FF, 3)
            imm = (0, 1, 4, 0xFFFFFFFF)[inst & 0x3]
        elif fmt == 2:
            dec_slot(0, (inst >> 73) & 0x7FF, 5)
            dec_slot(1, (inst >> 62) & 0x7FF, 5)
            dec_slot(4, (inst >> 52) & 0x3FF, 4)
            dec_slot(6, (inst >> 42) & 0x3FF, 4)
            dec_slot(5, (inst >> 32) & 0x3FF, 4)
            imm = u32(inst & 0xFFFFFFFF)

        return fmt, lane, repeat, halt, rfr, rfw, slots, imm

    def compute_lsu_req(self, p: int) -> Tuple[int, int, int, int, int]:
        l = self.lsu[p]
        if l["req_pend"] == 0:
            return 0, 0, 0, 0, 0
        eff = u32(l["base"] + l["off"])
        boff = eff & 0x3
        opc = l["opc"]
        is_st = opc in ("ST_B", "ST_H", "ST_W", "ST_D")
        if not is_st:
            return 1, 0, 0, eff, 0
        wstrb = 0
        wdata = 0
        if opc == "ST_B":
            wstrb = 1 << boff
            wdata = (l["wdata"] & 0xFF) << (boff * 8)
        elif opc == "ST_H":
            wstrb = 0x3 << boff
            wdata = (l["wdata"] & 0xFFFF) << (boff * 8)
        else:
            wstrb = 0xF
            wdata = l["wdata"]
        return 1, 1, wstrb & 0xF, eff, u32(wdata)

    def _sv32_check_perm(self, perm: int, is_fetch: int, is_store: int) -> bool:
        r = (perm >> 1) & 1
        w = (perm >> 2) & 1
        x = (perm >> 3) & 1
        u = (perm >> 4) & 1
        a = (perm >> 6) & 1
        d = (perm >> 7) & 1
        sum_b = (self.mstatus >> 18) & 1
        mxr_b = (self.mstatus >> 19) & 1
        if self.priv_mode == 0 and u == 0:
            return False
        if self.priv_mode == 1 and u == 1 and sum_b == 0:
            return False
        if a == 0:
            return False
        if is_fetch:
            return x == 1
        if is_store:
            return (w == 1) and (d == 1)
        return (r == 1) or (mxr_b == 1 and x == 1)

    def _sv32_entry_match(self, e: dict, va: int) -> bool:
        if not e.get("valid", 0):
            return False
        asid = (self.satp >> 22) & 0x1FF
        if not (e["glob"] or e["asid"] == asid):
            return False
        if e["is_mega"]:
            return (e["vpn"] >> 10) == ((va >> 22) & 0x3FF)
        return e["vpn"] == ((va >> 12) & 0xFFFFF)

    def _sv32_entry_pa(self, e: dict, va: int) -> int:
        if e["is_mega"]:
            return u32(((e["ppn"] & 0xFFC00) << 12) | (va & 0x3FFFFF))
        return u32(((e["ppn"] & 0xFFFFF) << 12) | (va & 0xFFF))

    def _sv32_lookup(self, va: int, is_fetch: int, is_store: int):
        for e in self.tlb:
            if self._sv32_entry_match(e, va):
                return e
        return None

    def _set_l0(self, entry: dict, is_fetch: int) -> None:
        if is_fetch:
            self.last_itlb = entry
            self.l0_i_ctx = self.priv_mode & 0x3
            self.l0_i_ex_ok = 1 if self._sv32_check_perm(entry["perm"], 1, 0) else 0
        else:
            self.last_dtlb = entry
            self.l0_d_ctx = ((self.priv_mode & 0x3) << 2) | (((self.mstatus >> 18) & 1) << 1) | ((self.mstatus >> 19) & 1)
            self.l0_d_rd_ok = 1 if self._sv32_check_perm(entry["perm"], 0, 0) else 0
            self.l0_d_wr_ok = 1 if self._sv32_check_perm(entry["perm"], 0, 1) else 0

    def _sv32_fill(self, va: int, pte: int, is_mega: bool, is_fetch: int) -> None:
        asid = (self.satp >> 22) & 0x1FF
        entry = {
            "valid": 1,
            "is_mega": 1 if is_mega else 0,
            "glob": (pte >> 5) & 1,
            "asid": asid,
            "vpn": (va >> 12) & 0xFFFFF,
            "ppn": (pte >> 10) & 0x3FFFFF,
            "perm": pte & 0xFF,
        }
        self.tlb[self.tlb_repl] = entry
        self._set_l0(entry, is_fetch)
        self.tlb_repl = (self.tlb_repl + 1) % self.tlb_entries

    def step(self, cycle: int) -> str:
        # 1. Combinational state during this cycle
        active_inst = self.rep_inst if self.rep_act else self.imem_rdata
        bundle_val = 1 if (self.if_valid and not self.gcu_redirect and not self.halted) else 0
        fmt, lane, repeat, halt, rfr, rfw, slots, imm = self.decode_bundle(active_inst)

        # Combinational RF reads (RF_A r0..31 with packed 15-bit ind_vec, RF_B r32..63 direct)
        rfr_vals = []
        for p, (ind, idx) in enumerate(rfr):
            if p < 2:
                port_off = (self.rf_ind_vec >> ((p + 1) * 5)) & 0x1F
                eff = ((idx + port_off) & 0x1F) if ind else (idx & 0x1F)
            else:
                eff = 32 + (idx & 0x1F)
            if self.rf_sink_en and eff == self.rf_sink_idx:
                rfr_vals.append(0)
            else:
                rfr_vals.append(self.rf[eff])

        # Evaluate bus moves
        bus_active = 0
        rfw_we = 0
        rfw_data = 0
        rfw1_we = 0
        rfw1_data = 0
        rfw0_in, rfw1_in = rfw
        rfw_off = self.rf_ind_vec & 0x1F
        rfw_eff = ((rfw0_in[1] + rfw_off) & 0x1F) if rfw0_in[0] else (rfw0_in[1] & 0x1F)
        rfw1_eff = 32 + (rfw1_in[1] & 0x1F)
        rf_ind_we, rf_ind_wdata = 0, 0
        b0_we, b0_data = 0, 0
        b1_we, b1_data = 0, 0

        alu_a_we = [0, 0]
        alu_a_d = [0, 0]
        alu_m_we = [0, 0]
        alu_m_d = [0, 0]
        alu_t_we = [0, 0]
        alu_t_op = ["ADD", "ADD"]
        alu_t_b = [0, 0]

        shf_a_we, shf_a_d = 0, 0
        shf_c_we, shf_c_d = 0, 0
        shf_t_we, shf_t_op, shf_t_b = 0, "SLL", 0

        mul_a_we, mul_a_d = 0, 0
        mul_t_we, mul_t_op, mul_t_b = 0, "MUL", 0

        lsu_a_we = [0, 0]
        lsu_a_d = [0, 0]
        lsu_w_we = [0, 0]
        lsu_w_d = [0, 0]
        lsu_t_we = [0, 0]
        lsu_t_op = ["LD_W", "LD_W"]
        lsu_t_off = [0, 0]

        gcu_a_we, gcu_a_d = 0, 0
        gcu_t_we, gcu_t_op, gcu_t_b = 0, "JUMP", 0

        src_vals = {
            "NONE": 0, "IMM": imm,
            "RFR0": rfr_vals[0], "RFR1": rfr_vals[1], "RFR2": rfr_vals[2], "RFR3": rfr_vals[3],
            "ALU0.RES": self.alu[0]["res"], "ALU1.RES": self.alu[1]["res"],
            "SHIFT0.RES": self.shf["res"], "MUL0.RES": self.mul["res"],
            "LSU0.RDATA": self.lsu[0]["rdata"], "LSU1.RDATA": self.lsu[1]["rdata"],
            "GCU0.PC": self.pc_exec, "GCU0.CSR": self.gcu_csr,
            "B0": self.flags["b0"], "B1": self.flags["b1"],
        }

        for b, (g, s_name, d_name) in slots.items():
            if bundle_val and s_name != "NONE" and d_name != "NONE" and self.eval_guard(g):
                bus_active |= (1 << b)
                val = src_vals[s_name]
                if d_name == "RFW0":
                    rfw_we, rfw_data = 1, val
                elif d_name == "RFW1":
                    rfw1_we, rfw1_data = 1, val
                elif d_name == "B0":
                    b0_we, b0_data = 1, val & 1
                elif d_name == "B1":
                    b1_we, b1_data = 1, val & 1
                elif d_name == "RF_IND":
                    rf_ind_we, rf_ind_wdata = 1, val
                elif d_name == "ALU0.A":
                    alu_a_we[0], alu_a_d[0] = 1, val
                elif d_name == "ALU0.M":
                    alu_m_we[0], alu_m_d[0] = 1, val
                elif d_name.startswith("ALU0.TRIG_"):
                    alu_t_we[0], alu_t_op[0], alu_t_b[0] = 1, d_name[10:], val
                elif d_name == "ALU1.A":
                    alu_a_we[1], alu_a_d[1] = 1, val
                elif d_name == "ALU1.M":
                    alu_m_we[1], alu_m_d[1] = 1, val
                elif d_name.startswith("ALU1.TRIG_"):
                    alu_t_we[1], alu_t_op[1], alu_t_b[1] = 1, d_name[10:], val
                elif d_name == "SHIFT0.A":
                    shf_a_we, shf_a_d = 1, val
                elif d_name == "SHIFT0.C":
                    shf_c_we, shf_c_d = 1, val
                elif d_name.startswith("SHIFT0.TRIG_"):
                    shf_t_we, shf_t_op, shf_t_b = 1, d_name[12:], val
                elif d_name == "MUL0.A":
                    mul_a_we, mul_a_d = 1, val
                elif d_name.startswith("MUL0.TRIG_"):
                    mul_t_we, mul_t_op, mul_t_b = 1, d_name[10:], val
                elif d_name == "LSU0.ADDR":
                    lsu_a_we[0], lsu_a_d[0] = 1, val
                elif d_name == "LSU0.WDATA":
                    lsu_w_we[0], lsu_w_d[0] = 1, val
                elif d_name.startswith("LSU0.TRIG_"):
                    lsu_t_we[0], lsu_t_op[0], lsu_t_off[0] = 1, d_name[10:], val
                elif d_name == "LSU1.ADDR":
                    lsu_a_we[1], lsu_a_d[1] = 1, val
                elif d_name == "LSU1.WDATA":
                    lsu_w_we[1], lsu_w_d[1] = 1, val
                elif d_name.startswith("LSU1.TRIG_"):
                    lsu_t_we[1], lsu_t_op[1], lsu_t_off[1] = 1, d_name[10:], val
                elif d_name == "GCU0.A":
                    gcu_a_we, gcu_a_d = 1, val
                elif d_name.startswith("GCU0.TRIG_"):
                    gcu_t_we, gcu_t_op, gcu_t_b = 1, d_name[10:], val

        # Optional privilege / precise-trap evaluation (mirrors fu_gcu.vhd p_trap_eval)
        trap_fire = False
        trap_to_s = False
        trap_is_irq = 0
        trap_cause = 0
        trap_tval = 0
        dmem_fault = 0
        dmem_fault_addr = 0
        irq_timer = 0
        # Optional Sv32 MMU evaluation (mirrors rtl/core/mmu_sv32.vhd 1:1)
        mmu_stall = 0
        mmu_ifault = 0
        mmu_ifaddr = 0
        mmu_dfault = 0
        mmu_dfwe = 0
        mmu_dfaddr = 0
        req0_virt = self.compute_lsu_req(0)
        req0_phys = req0_virt
        ifetch_en = 1 if (not self.halted) else 0
        ifetch_va = self.pc_fetch
        ifetch_pa = ifetch_va
        xlate = self.mmu_en and ((self.satp >> 31) & 1) == 1 and self.priv_mode != 3
        if self.mmu_en:
            d_ctx_now = ((self.priv_mode & 0x3) << 2) | (((self.mstatus >> 18) & 1) << 1) | ((self.mstatus >> 19) & 1)
            i_ctx_now = self.priv_mode & 0x3
            d_hit = xlate and self._sv32_entry_match(self.last_dtlb, req0_virt[3]) and (self.l0_d_ctx == d_ctx_now)
            d_ok = d_hit and ((self.l0_d_wr_ok == 1) if req0_virt[1] else (self.l0_d_rd_ok == 1))
            i_hit = xlate and self._sv32_entry_match(self.last_itlb, ifetch_va) and (self.l0_i_ctx == i_ctx_now)
            i_ok = i_hit and (self.l0_i_ex_ok == 1)
            if self.ptw_state == "IDLE" and xlate:
                if req0_virt[0]:
                    if d_hit and d_ok:
                        req0_phys = (req0_virt[0], req0_virt[1], req0_virt[2], self._sv32_entry_pa(self.last_dtlb, req0_virt[3]), req0_virt[4])
                    else:
                        mmu_stall = 1
                        req0_phys = (0, 0, req0_virt[2], req0_virt[3], req0_virt[4])
                        ifetch_en = 0
                if ifetch_en and not (req0_virt[0] and not (d_hit and d_ok)):
                    if i_hit and i_ok:
                        ifetch_pa = self._sv32_entry_pa(self.last_itlb, ifetch_va)
                    else:
                        mmu_stall = 1
                        req0_phys = (0, 0, req0_virt[2], req0_virt[3], req0_virt[4])
                        ifetch_en = 0
            elif self.ptw_state == "LOOKUP":
                mmu_stall = 1
                ifetch_en = 0
                req0_phys = (0, 0, 0, req0_virt[3], req0_virt[4])
            elif self.ptw_state in ("L1_REQ", "L0_REQ"):
                mmu_stall = 1
                ifetch_en = 0
                req0_phys = (0, 0, 0, self.ptw_addr, req0_virt[4])
            elif self.ptw_state in ("L1_WAIT", "L0_WAIT"):
                mmu_stall = 1
                ifetch_en = 0
                req0_phys = (0, 0, 0, req0_virt[3], req0_virt[4])
            elif self.ptw_state == "FAULT":
                ifetch_en = 0
                req0_phys = (0, 0, req0_virt[2], req0_virt[3], req0_virt[4])
                if self.ptw_fetch:
                    mmu_ifault, mmu_ifaddr = 1, self.ptw_va
                else:
                    mmu_dfault, mmu_dfwe, mmu_dfaddr = 1, self.ptw_store, self.ptw_va

        # If PTW is stalling the core, advance only PTW FSM and emit VAL=0 trace line
        if self.mmu_en and mmu_stall:
            flg_str = f"{self.flags['z']}{self.flags['c']}{self.flags['any']}{self.flags['all']}{self.flags['ev']}"
            trace_line = (
                f"CYC={cycle} VAL=0 PC={self.pc_exec:08X} MOVES={0:0{1 if self.num_buses <= 4 else 2}X} "
                f"RFWE=0 RFWA=00 RFWD=00000000 FLG={flg_str} "
                f"MEMWE0=0 MEMA0={req0_phys[3]:08X} MEMD0={req0_phys[4]:08X} "
                f"MEMWE1=0 MEMA1=00000000 MEMD1=00000000"
            )
            self.prof["cycles"] += 1
            if self.sfence_reg:
                self.tlb = [{"valid": 0} for _ in range(self.tlb_entries)]
                self.last_itlb = {"valid": 0}
                self.last_dtlb = {"valid": 0}
                self.l0_i_ctx = 0
                self.l0_i_ex_ok = 0
                self.l0_d_ctx = 0
                self.l0_d_rd_ok = 0
                self.l0_d_wr_ok = 0
                self.tlb_repl = 0
                self.ptw_state = "IDLE"
                self.sfence_reg = 0
            elif self.ptw_state == "IDLE":
                if req0_virt[0] and not d_ok:
                    self.ptw_va, self.ptw_fetch, self.ptw_store = req0_virt[3], 0, req0_virt[1]
                    self.ptw_state = "FAULT" if d_hit else "LOOKUP"
                else:
                    self.ptw_va, self.ptw_fetch, self.ptw_store = ifetch_va, 1, 0
                    self.ptw_state = "FAULT" if i_hit else "LOOKUP"
            elif self.ptw_state == "LOOKUP":
                hit_e = self._sv32_lookup(self.ptw_va, self.ptw_fetch, self.ptw_store)
                if hit_e is not None:
                    self._set_l0(hit_e, self.ptw_fetch)
                    if self._sv32_check_perm(hit_e["perm"], self.ptw_fetch, self.ptw_store):
                        self.ptw_state = "IDLE"
                    else:
                        self.ptw_state = "FAULT"
                else:
                    self.ptw_addr = u32(((self.satp & 0x3FFFFF) << 12) + (((self.ptw_va >> 22) & 0x3FF) << 2))
                    self.ptw_state = "L1_REQ"
            elif self.ptw_state == "L1_REQ":
                self.ptw_rdata = self.dmem[(self.ptw_addr >> 2) % len(self.dmem)]
                self.ptw_state = "L1_WAIT"
            elif self.ptw_state == "L1_WAIT":
                pte = self.ptw_rdata
                if (pte & 1) == 0 or (((pte >> 1) & 1) == 0 and ((pte >> 2) & 1) == 1):
                    self.ptw_state = "FAULT"
                elif ((pte >> 1) & 1) == 1 or ((pte >> 3) & 1) == 1:
                    if ((pte >> 10) & 0x3FF) != 0:
                        self.ptw_state = "FAULT"
                    else:
                        self._sv32_fill(self.ptw_va, pte, True, self.ptw_fetch)
                        self.ptw_state = "IDLE"
                else:
                    self.ptw_addr = u32((((pte >> 10) & 0x3FFFFF) << 12) + (((self.ptw_va >> 12) & 0x3FF) << 2))
                    self.ptw_state = "L0_REQ"
            elif self.ptw_state == "L0_REQ":
                self.ptw_rdata = self.dmem[(self.ptw_addr >> 2) % len(self.dmem)]
                self.ptw_state = "L0_WAIT"
            elif self.ptw_state == "L0_WAIT":
                pte = self.ptw_rdata
                if (pte & 1) == 0 or (((pte >> 1) & 1) == 0 and ((pte >> 2) & 1) == 1) or (((pte >> 1) & 1) == 0 and ((pte >> 3) & 1) == 0):
                    self.ptw_state = "FAULT"
                else:
                    self._sv32_fill(self.ptw_va, pte, False, self.ptw_fetch)
                    self.ptw_state = "IDLE"
            return trace_line

        if self.mmu_en and self.ptw_state == "FAULT":
            self.ptw_state = "IDLE"

        if self.priv_en and not self.halted and bundle_val:
            if self.fault_pc is not None and not self.fault_fired and self.pc_exec == self.fault_pc:
                dmem_fault = 1
                dmem_fault_addr = 0xDEAD0004
                self.fault_fired = True
            if self.irq_pc is not None and not self.irq_fired and self.pc_exec == self.irq_pc:
                irq_timer = 1
                self.irq_fired = True
            v_csr = gcu_t_b & 0xFF
            m_irq_en = (self.priv_mode != 3) or (((self.mstatus >> 3) & 1) == 1)
            if mmu_ifault:
                trap_fire, trap_cause, trap_tval = True, 12, mmu_ifaddr
            elif mmu_dfault:
                trap_fire, trap_cause, trap_tval = True, (15 if mmu_dfwe else 13), mmu_dfaddr
            elif dmem_fault:
                trap_fire, trap_cause, trap_tval = True, 5, dmem_fault_addr
            elif gcu_t_we and gcu_t_op == "SYS":
                sel = gcu_t_b & 7
                if sel == 0:  # ECALL
                    trap_fire = True
                    trap_cause = 8 if self.priv_mode == 0 else (9 if self.priv_mode == 1 else 11)
                elif sel == 1:  # EBREAK
                    trap_fire, trap_cause, trap_tval = True, 3, self.pc_exec
                elif sel == 2 and self.priv_mode != 3:  # MRET violation
                    trap_fire, trap_cause, trap_tval = True, 2, gcu_t_b
                elif sel == 3 and self.priv_mode == 0:  # SRET violation
                    trap_fire, trap_cause, trap_tval = True, 2, gcu_t_b
                elif sel == 4 and self.priv_mode == 0:  # SFENCE.VMA violation
                    trap_fire, trap_cause, trap_tval = True, 2, gcu_t_b
            elif gcu_t_we and gcu_t_op in ("CSR_RD", "CSR_WR"):
                if 0x4A <= v_csr <= 0x4D:
                    if gcu_t_op == "CSR_WR" or self.priv_mode == 0:
                        trap_fire, trap_cause, trap_tval = True, 2, v_csr
                elif 0x40 <= v_csr <= 0x4F and self.priv_mode != 3:
                    trap_fire, trap_cause, trap_tval = True, 2, v_csr
                elif 0x50 <= v_csr <= 0x5F and self.priv_mode == 0:
                    trap_fire, trap_cause, trap_tval = True, 2, v_csr
            elif (not self.gcu_redirect and not self.tbl_jump_pend and self.rep_cnt == 0 and repeat == 0):
                if irq_timer and ((self.mie >> 7) & 1) and m_irq_en:
                    trap_fire, trap_is_irq, trap_cause = True, 1, 7
            if trap_fire and self.priv_mode != 3:
                if trap_is_irq and ((self.mideleg >> trap_cause) & 1):
                    trap_to_s = True
                elif (not trap_is_irq) and ((self.medeleg >> trap_cause) & 1):
                    trap_to_s = True

        rfw_we_eff = 0 if (self.priv_en and trap_fire) else rfw_we
        rfw1_we_eff = 0 if (self.priv_en and trap_fire) else rfw1_we
        lsu_t_we_eff = [0, 0] if (self.priv_en and trap_fire) else lsu_t_we

        req0 = req0_phys
        req1 = self.compute_lsu_req(1)

        trace_moves = 0 if (self.mmu_en and mmu_ifault) else bus_active
        flg_str = f"{self.flags['z']}{self.flags['c']}{self.flags['any']}{self.flags['all']}{self.flags['ev']}"
        trace_line = (
            f"CYC={cycle} VAL={bundle_val} PC={self.pc_exec:08X} MOVES={trace_moves:0{1 if self.num_buses <= 4 else 2}X} "
            f"RFWE={rfw_we_eff} RFWA={rfw_eff:02d} RFWD={rfw_data:08X} FLG={flg_str} "
            f"MEMWE0={req0[1]} MEMA0={req0[3]:08X} MEMD0={req0[4]:08X} "
            f"MEMWE1={req1[1]} MEMA1={req1[3]:08X} MEMD1={req1[4]:08X}"
        )

        # Update profiling counters
        self.prof["cycles"] += 1
        if bundle_val:
            for b in range(8):
                if (bus_active >> b) & 1:
                    self.prof["bus"][b] += 1
            if alu_t_we[0]:
                self.prof["fu"]["ALU0"] += 1
                self.prof["ops"][f"ALU:{alu_t_op[0]}"] = self.prof["ops"].get(f"ALU:{alu_t_op[0]}", 0) + 1
            if alu_t_we[1]:
                self.prof["fu"]["ALU1"] += 1
                self.prof["ops"][f"ALU:{alu_t_op[1]}"] = self.prof["ops"].get(f"ALU:{alu_t_op[1]}", 0) + 1
            if shf_t_we:
                self.prof["fu"]["SHIFT_PERM"] += 1
                self.prof["ops"][f"SHIFT:{shf_t_op}"] = self.prof["ops"].get(f"SHIFT:{shf_t_op}", 0) + 1
            if mul_t_we:
                self.prof["fu"]["MUL_DIV"] += 1
                self.prof["ops"][f"MUL:{mul_t_op}"] = self.prof["ops"].get(f"MUL:{mul_t_op}", 0) + 1
            if lsu_t_we[0]:
                self.prof["fu"]["LSU0"] += 1
                self.prof["ops"][f"LSU:{lsu_t_op[0]}"] = self.prof["ops"].get(f"LSU:{lsu_t_op[0]}", 0) + 1
            if lsu_t_we[1]:
                self.prof["fu"]["LSU1"] += 1
                self.prof["ops"][f"LSU:{lsu_t_op[1]}"] = self.prof["ops"].get(f"LSU:{lsu_t_op[1]}", 0) + 1
            if gcu_t_we:
                self.prof["fu"]["GCU"] += 1
                self.prof["ops"][f"GCU:{gcu_t_op}"] = self.prof["ops"].get(f"GCU:{gcu_t_op}", 0) + 1
            if rfw_we: self.prof["rfw0"] += 1
            if rfw1_we: self.prof["rfw1"] += 1
            if b0_we or b1_we: self.prof["bool_rf"] += 1
            if rfr[0][0] or rfr[1][0] or (rfw_we and rfw[0][0]): self.prof["rf_ind"] += 1
            if repeat != 0 or self.rep_act: self.prof["repeat"] += 1

        # 2. Clock Edge Updates
        # IMEM sync read
        if not self.halted:
            idx = (self.pc_fetch >> self.pc_shift) % len(self.imem)
            self.imem_rdata = self.imem[idx]

        # DMEM / Linux SoC MMIO + external RAM sync read/write
        if self.linux_soc:
            if self.sel_uart_q:
                rdata_pre0 = self.uart_rdata
            elif self.sel_clint_q:
                rdata_pre0 = self.clint_rdata
            elif self.sel_syscon_q:
                rdata_pre0 = 0
            elif self.sel_ext_q:
                rdata_pre0 = self.ext_rdata
            else:
                rdata_pre0 = self.lsu[0]["dmem_rdata"]
            dmem_rdata_pre = [rdata_pre0, self.lsu[1]["dmem_rdata"]]
        else:
            dmem_rdata_pre = [self.lsu[p]["dmem_rdata"] for p in range(2)]

        idx0 = (req0[3] >> 2) % len(self.dmem)
        idx1 = (req1[3] >> 2) % len(self.dmem)
        bram_en0 = req0[0]
        if self.linux_soc:
            pre_mt = self.clint_mtime
            self.clint_mtime = (self.clint_mtime + 1) & 0xFFFFFFFFFFFFFFFF
            sel_uart = sel_clint = sel_syscon = sel_ext = 0
            if req0[0]:
                ad0 = req0[3]
                if (ad0 & 0xFFFFF000) == 0x10000000:
                    sel_uart = 1
                elif (ad0 & 0xFFFF0000) == 0x11000000:
                    sel_clint = 1
                elif (ad0 & 0xFFFFF000) == 0x11100000:
                    sel_syscon = 1
                elif ad0 & 0x80000000:
                    sel_ext = 1
                bram_en0 = 1 if not (sel_uart or sel_clint or sel_syscon or sel_ext) else 0
                self.sel_uart_q, self.sel_clint_q, self.sel_syscon_q, self.sel_ext_q = (
                    sel_uart, sel_clint, sel_syscon, sel_ext
                )
            if sel_uart:
                off = req0[3] & 0x7
                if req0[1]:
                    if off == 0 and (req0[2] & 1):
                        if self.uart_out is not None:
                            self.uart_out.append(req0[4] & 0xFF)
                else:
                    if off == 0:
                        self.uart_rdata = 0
                    elif off == 5:
                        self.uart_rdata = 0x00006060
                    elif off == 4:
                        self.uart_rdata = 0x00006000
                    else:
                        self.uart_rdata = 0
            if sel_clint:
                off = req0[3] & 0xFFFF
                if req0[1]:
                    if off == 0x4000:
                        self.clint_mtimecmp = (self.clint_mtimecmp & 0xFFFFFFFF00000000) | (req0[4] & 0xFFFFFFFF)
                    elif off == 0x4004:
                        self.clint_mtimecmp = (self.clint_mtimecmp & 0xFFFFFFFF) | ((req0[4] & 0xFFFFFFFF) << 32)
                    elif off == 0xBFF8:
                        self.clint_mtime = (self.clint_mtime & 0xFFFFFFFF00000000) | (req0[4] & 0xFFFFFFFF)
                    elif off == 0xBFFC:
                        self.clint_mtime = (self.clint_mtime & 0xFFFFFFFF) | ((req0[4] & 0xFFFFFFFF) << 32)
                else:
                    if off == 0x4000:
                        self.clint_rdata = self.clint_mtimecmp & 0xFFFFFFFF
                    elif off == 0x4004:
                        self.clint_rdata = (self.clint_mtimecmp >> 32) & 0xFFFFFFFF
                    elif off == 0xBFF8:
                        self.clint_rdata = pre_mt & 0xFFFFFFFF
                    elif off == 0xBFFC:
                        self.clint_rdata = (pre_mt >> 32) & 0xFFFFFFFF
                    else:
                        self.clint_rdata = 0
            if sel_syscon and req0[1]:
                self.syscon_code = req0[4] & 0xFFFFFFFF
                if (self.syscon_code & 0xFFFF) in (0x5555, 0x7777):
                    self.syscon_halt = 1
                    self.halted = 1
            if sel_ext:
                eidx = ((req0[3] & 0x7FFFFFFF) >> 2) % len(self.ext_ram)
                self.ext_rdata = self.ext_ram[eidx]
                if req0[1]:
                    w = self.ext_ram[eidx]
                    for b in range(4):
                        if (req0[2] >> b) & 1:
                            w = (w & ~(0xFF << (b * 8))) | (req0[4] & (0xFF << (b * 8)))
                    self.ext_ram[eidx] = u32(w)

        if bram_en0:
            self.lsu[0]["dmem_rdata"] = self.dmem[idx0]
        if req1[0]:
            self.lsu[1]["dmem_rdata"] = self.dmem[idx1]

        wcoll_pulse = 0
        if req1[0] and req1[1]:
            if bram_en0 and req0[1] and idx0 == idx1:
                wcoll_pulse = 1
            else:
                w = self.dmem[idx1]
                for b in range(4):
                    if (req1[2] >> b) & 1:
                        w = (w & ~(0xFF << (b * 8))) | (req1[4] & (0xFF << (b * 8)))
                self.dmem[idx1] = u32(w)

        if bram_en0 and req0[1]:
            w = self.dmem[idx0]
            for b in range(4):
                if (req0[2] >> b) & 1:
                    w = (w & ~(0xFF << (b * 8))) | (req0[4] & (0xFF << (b * 8)))
            self.dmem[idx0] = u32(w)

        # RF sync write (with packed 15-bit ind_vec for RF_A & CSR_RF_SINK drop)
        if rf_ind_we:
            self.rf_ind_vec = rf_ind_wdata & 0x7FFF
        if rfw_we_eff:
            if not (self.rf_sink_en and rfw_eff == self.rf_sink_idx):
                self.rf[rfw_eff] = rfw_data
        if rfw1_we_eff:
            if not (self.rf_sink_en and rfw1_eff == self.rf_sink_idx):
                self.rf[rfw1_eff] = rfw1_data

        # ALU_SWAR (snapshot pre-edge fwe for GCU concurrency)
        alu_fwe_pre = [(a["fwe"], a["fz"], a["fc"], a["fany"], a["fall"]) for a in self.alu]
        for i in range(2):
            a = self.alu[i]
            if self.alu_latency == 1:
                do_eval = bool(alu_t_we[i])
                ev_a = alu_a_d[i] if alu_a_we[i] else a["a"]
                ev_m = alu_m_d[i] if alu_m_we[i] else a["m"]
                ev_b, ev_op, ev_lane = alu_t_b[i], alu_t_op[i], lane
            else:
                do_eval = bool(a["trig"])
                ev_a, ev_m = a["a"], a["m"]
                ev_b, ev_op, ev_lane = a["b"], a["opc"], a["lane"]
            a["fwe"] = 1 if do_eval else 0
            if do_eval:
                if ev_lane == 0:
                    res, c, nz = eval_alu_lane(32, ev_a, ev_b, ev_m, ev_op)
                    a["res"], a["fc"], a["fany"], a["fall"] = res, c, nz, nz
                elif ev_lane == 1:
                    res, any_f, all_f, c = 0, 0, 1, 0
                    for k in range(2):
                        lr, c, nz = eval_alu_lane(16, ev_a >> (k * 16), ev_b >> (k * 16), ev_m >> (k * 16), ev_op)
                        res |= lr << (k * 16)
                        any_f |= nz
                        all_f &= nz
                    a["res"], a["fc"], a["fany"], a["fall"] = res, c, any_f, all_f
                else:
                    res, any_f, all_f, c = 0, 0, 1, 0
                    for k in range(4):
                        lr, c, nz = eval_alu_lane(8, ev_a >> (k * 8), ev_b >> (k * 8), ev_m >> (k * 8), ev_op)
                        res |= lr << (k * 8)
                        any_f |= nz
                        all_f &= nz
                    a["res"], a["fc"], a["fany"], a["fall"] = res, c, any_f, all_f
                a["fz"] = 1 if a["res"] == 0 else 0

            if alu_a_we[i]:
                a["a"] = alu_a_d[i]
            if alu_m_we[i]:
                a["m"] = alu_m_d[i]
            if self.alu_latency == 2:
                a["trig"] = alu_t_we[i]
                if alu_t_we[i]:
                    a["b"], a["opc"], a["lane"] = alu_t_b[i], alu_t_op[i], lane

        # SHIFT_PERM (stage B for 2-stage PEXT)
        s = self.shf
        if s["pext_pend"]:
            s["res"] = s["pext_res"]
            s["pext_pend"] = 0

        if s["trig"]:
            oa, ob, oc, opc, sl = s["a"], s["b"], s["c"], s["opc"], s["lane"]
            res = 0
            if opc == "PEXT":
                for bit in range(32):
                    if (ob >> bit) & 1:
                        if (oa >> bit) & 1:
                            res |= 1 << bin(ob & ((1 << bit) - 1)).count("1")
                s["pext_res"] = u32(res)
                s["pext_pend"] = 1
            else:
                if opc == "SLL":
                    if sl == 1:
                        sh = ob & 0xF
                        res = (((oa & 0xFFFF) << sh) & 0xFFFF) | ((((oa >> 16) & 0xFFFF) << sh) & 0xFFFF) << 16
                    elif sl == 2:
                        sh = ob & 0x7
                        for k in range(4):
                            res |= (((oa >> (k * 8)) & 0xFF) << sh & 0xFF) << (k * 8)
                    else:
                        res = u32(oa << (ob & 0x1F))
                elif opc == "SRL":
                    if sl == 1:
                        sh = ob & 0xF
                        res = ((oa & 0xFFFF) >> sh) | (((oa >> 16) & 0xFFFF) >> sh) << 16
                    elif sl == 2:
                        sh = ob & 0x7
                        for k in range(4):
                            res |= (((oa >> (k * 8)) & 0xFF) >> sh) << (k * 8)
                    else:
                        res = u32(oa >> (ob & 0x1F))
                elif opc == "SRA":
                    if sl == 1:
                        sh = ob & 0xF
                        res = 0
                        for k in range(2):
                            lv = (oa >> (k * 16)) & 0xFFFF
                            if lv & 0x8000:
                                lv -= 0x10000
                            res |= ((lv >> sh) & 0xFFFF) << (k * 16)
                    elif sl == 2:
                        sh = ob & 0x7
                        res = 0
                        for k in range(4):
                            lv = (oa >> (k * 8)) & 0xFF
                            if lv & 0x80:
                                lv -= 0x100
                            res |= ((lv >> sh) & 0xFF) << (k * 8)
                    else:
                        res = u32(s32(oa) >> (ob & 0x1F))
                elif opc == "ROL":
                    sh = ob & 0x1F
                    res = u32((oa << sh) | (oa >> (32 - sh))) if sh else oa
                elif opc == "ROR":
                    sh = ob & 0x1F
                    res = u32((oa >> sh) | (oa << (32 - sh))) if sh else oa
                elif opc == "BEXT":
                    off, wid = ob & 0x1F, (ob >> 6) & 0x3F
                    res = (oa >> off) & ((1 << wid) - 1)
                elif opc == "BINS":
                    off, wid = ob & 0x1F, (ob >> 6) & 0x3F
                    m = ((1 << wid) - 1) << off
                    res = u32((oa & ~m) | ((oc << off) & m))
                elif opc == "BSWAP":
                    res = ((oa & 0xFF) << 24) | ((oa & 0xFF00) << 8) | ((oa >> 8) & 0xFF00) | ((oa >> 24) & 0xFF)
                elif opc == "SHUFFLE":
                    for k in range(4):
                        sel = (ob >> (k * 2)) & 0x3
                        res |= ((oa >> (sel * 8)) & 0xFF) << (k * 8)
                elif opc == "ZIP":
                    res = (oa & 0xFF) | ((ob & 0xFF) << 8) | (((oa >> 8) & 0xFF) << 16) | (((ob >> 8) & 0xFF) << 24)
                elif opc == "UNZIP":
                    res = (oa & 0xFF) | (((oa >> 16) & 0xFF) << 8) | ((ob & 0xFF) << 16) | (((ob >> 16) & 0xFF) << 24)
                elif opc == "POPCNT":
                    res = bin(oa).count("1")
                elif opc == "CLZ":
                    res = 32 if oa == 0 else (32 - oa.bit_length())
                elif opc == "FIRST_MATCH":
                    res = 0xFFFFFFFF
                    for k in range(4):
                        if (oa >> (k * 8)) & 0xFF:
                            res = k
                            break
                s["res"] = u32(res)

        if shf_a_we:
            s["a"] = shf_a_d
        if shf_c_we:
            s["c"] = shf_c_d
        s["trig"] = shf_t_we
        if shf_t_we:
            s["b"], s["opc"], s["lane"] = shf_t_b, shf_t_op, lane

        # MUL_DIV (Stage 2 + iterative XLEN-cycle divider + Stage 1)
        m = self.mul
        if m["div_cnt"] > 0:
            if m["div_cnt"] == 1:
                m["res"] = m["div_res"]
                m["div_cnt"] = 0
            else:
                m["div_cnt"] -= 1

        if m["s1_val"]:
            s1_opc = m["s1_opc"]
            if s1_opc == "MUL":
                m["res"] = u32(m["s1_prod"])
            elif s1_opc in ("MULH", "MULHU", "MULHSU"):
                m["res"] = u32(m["s1_prod"] >> 32)
            elif s1_opc == "MAC":
                m["acc"] = u32(s32(m["acc"]) + s32(u32(m["s1_prod"])))
                m["res"] = m["acc"]
            elif s1_opc == "DOT":
                m["res"] = u32(m["s1_dot"])
            m["s1_val"] = 0

        if m["trig"]:
            oa, ob, opc = m["a"], m["b"], m["opc"]
            sa, sb = s32(oa), s32(ob)
            if opc in ("MUL", "MULH", "MAC"):
                m["s1_prod"] = sa * sb
                m["s1_opc"] = opc
                m["s1_val"] = 1
            elif opc == "MULHU":
                m["s1_prod"] = oa * ob
                m["s1_opc"] = opc
                m["s1_val"] = 1
            elif opc == "MULHSU":
                m["s1_prod"] = sa * ob
                m["s1_opc"] = opc
                m["s1_val"] = 1
            elif opc == "DOT":
                d = sum(sext((oa >> (k * 8)) & 0xFF, 8) * sext((ob >> (k * 8)) & 0xFF, 8) for k in range(4))
                m["s1_dot"] = u32(d)
                m["s1_opc"] = opc
                m["s1_val"] = 1
            elif opc == "DIV":
                if sb == 0:
                    m["res"] = 0xFFFFFFFF
                elif oa == 0x80000000 and sb == -1:
                    m["res"] = 0x80000000
                else:
                    q = int(sa / sb)  # truncates toward zero like VHDL
                    m["div_res"] = u32(q)
                    m["div_cnt"] = 32
            elif opc == "DIVU":
                if ob == 0:
                    m["res"] = 0xFFFFFFFF
                else:
                    m["div_res"] = u32(oa // ob)
                    m["div_cnt"] = 32
            elif opc == "REM":
                if sb == 0:
                    m["res"] = oa
                elif oa == 0x80000000 and sb == -1:
                    m["res"] = 0
                else:
                    q = int(sa / sb)
                    m["div_res"] = u32(sa - q * sb)
                    m["div_cnt"] = 32
            elif opc == "REMU":
                if ob == 0:
                    m["res"] = oa
                else:
                    m["div_res"] = u32(oa % ob)
                    m["div_cnt"] = 32

        if mul_a_we:
            m["a"] = mul_a_d
        m["trig"] = mul_t_we
        if mul_t_we:
            m["b"], m["opc"] = mul_t_b, mul_t_op

        # LSU
        for p in range(2):
            l = self.lsu[p]
            if l["rsp_pend"]:
                boff = l["rsp_boff"]
                raw = dmem_rdata_pre[p]
                ropc = l["rsp_opc"]
                if ropc == "LD_B":
                    l["rdata"] = u32(sext((raw >> (boff * 8)) & 0xFF, 8))
                elif ropc == "LD_BU":
                    l["rdata"] = (raw >> (boff * 8)) & 0xFF
                elif ropc == "LD_H":
                    l["rdata"] = u32(sext((raw >> (boff * 8)) & 0xFFFF, 16))
                elif ropc == "LD_HU":
                    l["rdata"] = (raw >> (boff * 8)) & 0xFFFF
                else:
                    l["rdata"] = raw

            is_st = l["opc"] in ("ST_B", "ST_H", "ST_W", "ST_D")
            if l["req_pend"] and not is_st:
                l["rsp_pend"] = 1
                l["rsp_opc"] = l["opc"]
                l["rsp_boff"] = u32(l["base"] + l["off"]) & 0x3
            else:
                l["rsp_pend"] = 0

            if lsu_a_we[p]:
                l["base"] = lsu_a_d[p]
            if lsu_w_we[p]:
                l["wdata"] = lsu_w_d[p]
            if lsu_t_we_eff[p]:
                l["off"], l["opc"], l["req_pend"] = lsu_t_off[p], lsu_t_op[p], 1
            else:
                l["req_pend"] = 0

        # GCU (sees pre-edge wcoll_reg from mem_dmem_tdp)
        if self.wcoll_reg:
            self.wcoll_sticky = 1
        self.wcoll_reg = wcoll_pulse
        for i in (1, 0):
            fwe, fz, fc, fany, fall = alu_fwe_pre[i]
            if fwe:
                self.flags["z"] = fz
                self.flags["c"] = fc
                self.flags["any"] = fany
                self.flags["all"] = fall
        if b0_we and (not self.priv_en or not trap_fire):
            self.flags["b0"] = b0_data
        if b1_we and (not self.priv_en or not trap_fire):
            self.flags["b1"] = b1_data
        if gcu_a_we:
            self.gcu_a = gcu_a_d

        if self.mmu_en:
            if self.sfence_reg:
                self.tlb = [{"valid": 0} for _ in range(self.tlb_entries)]
                self.last_itlb = {"valid": 0}
                self.last_dtlb = {"valid": 0}
                self.l0_i_ctx = 0
                self.l0_i_ex_ok = 0
                self.l0_d_ctx = 0
                self.l0_d_rd_ok = 0
                self.l0_d_wr_ok = 0
                self.tlb_repl = 0
                self.ptw_state = "IDLE"
                self.sfence_reg = 0
        trig_br = False
        redir_target = 0
        if self.priv_en and trap_fire:
            cause_word = u32((trap_is_irq << 31) | (trap_cause & 0xF))
            if trap_to_s:
                self.sepc = self.pc_exec
                self.scause = cause_word
                self.stval = u32(trap_tval)
                sie = (self.mstatus >> 1) & 1
                self.mstatus = (self.mstatus & ~((1 << 5) | (1 << 1) | (1 << 8))) | (sie << 5) | ((self.priv_mode & 1) << 8)
                self.priv_mode = 1
                redir_target = self.stvec
            else:
                self.mepc = self.pc_exec
                self.mcause = cause_word
                self.mtval = u32(trap_tval)
                mie_bit = (self.mstatus >> 3) & 1
                self.mstatus = (self.mstatus & ~((1 << 7) | (1 << 3) | (3 << 11))) | (mie_bit << 7) | ((self.priv_mode & 3) << 11)
                self.priv_mode = 3
                redir_target = self.mtvec
            trig_br = True
        elif self.tbl_jump_pend:
            self.tbl_jump_pend = 0
            trig_br = True
            redir_target = u32(self.tbl_base + (self.tbl_idx << self.tbl_stride))
        elif gcu_t_we:
            if gcu_t_op == "JUMP":
                trig_br, redir_target = True, gcu_t_b
            elif gcu_t_op == "CALL":
                self.link_reg = u32(self.pc_exec + 16)
                trig_br, redir_target = True, gcu_t_b
            elif gcu_t_op == "TBL_BASE":
                self.tbl_base = gcu_t_b
                self.tbl_stride = self.gcu_a & 0xF
            elif gcu_t_op == "TBL_JUMP":
                self.tbl_jump_pend = 1
                self.tbl_idx = gcu_t_b
            elif gcu_t_op == "CSR_RD":
                addr = gcu_t_b & 0xFF
                if addr == 0x00:
                    self.gcu_csr = self.wcoll_sticky | (self.halted << 1) | (self.err_sticky << 2)
                elif addr == 0x01:
                    self.gcu_csr = (self.flags["z"] | (self.flags["c"] << 1) |
                                    (self.flags["any"] << 2) | (self.flags["all"] << 3) |
                                    (self.flags["ev"] << 4) | (self.flags["b0"] << 5) |
                                    (self.flags["b1"] << 6))
                elif addr == 0x02:
                    self.gcu_csr = self.link_reg
                elif addr == 0x03:
                    self.gcu_csr = (self.rf_sink_en << 6) | (self.rf_sink_idx & 0x3F)
                elif addr == 0x10:
                    self.gcu_csr = (32 << 24) | (8 << 16) | (2 << 12) | (2 << 8) | (1 << 4) | 1
                elif addr == 0x11:
                    self.gcu_csr = (1 << 0) | (1 << 1) | ((1 if self.priv_en else 0) << 8) | (64 << 8) | (1 << 16)
                    if self.priv_en:
                        # MFEAT1[8] is bit 8; preserve RF_NUM_REGS[15:8] parity with RTL
                        self.gcu_csr = (1 << 0) | (1 << 1) | (65 << 8) | (1 << 16)
                elif self.priv_en and addr == 0x40: self.gcu_csr = self.mstatus
                elif self.priv_en and addr == 0x41: self.gcu_csr = self.mtvec
                elif self.priv_en and addr == 0x42: self.gcu_csr = self.mepc
                elif self.priv_en and addr == 0x43: self.gcu_csr = self.mcause
                elif self.priv_en and addr == 0x44: self.gcu_csr = self.mtval
                elif self.priv_en and addr == 0x45: self.gcu_csr = self.mie
                elif self.priv_en and addr == 0x46: self.gcu_csr = (irq_timer << 7)
                elif self.priv_en and addr == 0x47: self.gcu_csr = self.mscratch
                elif self.priv_en and addr == 0x48: self.gcu_csr = self.medeleg
                elif self.priv_en and addr == 0x49: self.gcu_csr = self.mideleg
                elif addr == 0x4A:
                    bw_enc = 0 if self.bundle_w == 64 else 1
                    self.gcu_csr = ((self.num_buses & 0xF) << 4) | (bw_enc << 8) | ((self.alu_latency & 0x3) << 10) | (64 << 12) | (1 << 20) | (1 << 21)
                elif addr == 0x4B:
                    n_alu = 2 if self.num_buses >= 8 else 1
                    n_lsu = 2 if self.num_buses >= 8 else 1
                    self.gcu_csr = (n_alu & 0xF) | ((n_lsu & 0xF) << 4) | (1 << 8) | (1 << 12) | (1 << 13) | (4 << 16) | (1 << 24)
                elif addr == 0x4C:
                    mmu_m = 1 if self.mmu_en else 0
                    tlb_e = self.tlb_entries if self.mmu_en else 0
                    self.gcu_csr = mmu_m | ((tlb_e & 0x3F) << 2) | ((1 if self.priv_en else 0) << 24)
                elif addr == 0x4D:
                    self.gcu_csr = 0x0070
                elif self.priv_en and addr == 0x50: self.gcu_csr = self.mstatus & self.SSTATUS_MASK
                elif self.priv_en and addr == 0x51: self.gcu_csr = self.stvec
                elif self.priv_en and addr == 0x52: self.gcu_csr = self.sepc
                elif self.priv_en and addr == 0x53: self.gcu_csr = self.scause
                elif self.priv_en and addr == 0x54: self.gcu_csr = self.stval
                elif self.priv_en and addr == 0x55: self.gcu_csr = self.sscratch
                elif self.mmu_en and addr == 0x56: self.gcu_csr = self.satp
                else:
                    self.gcu_csr = 0
            elif gcu_t_op == "CSR_WR":
                addr = gcu_t_b & 0xFF
                if addr == 0x00:
                    if (self.gcu_a & 1) == 0:
                        self.wcoll_sticky = 0
                    if (self.gcu_a & 4) == 0:
                        self.err_sticky = 0
                elif addr == 0x03:
                    self.rf_sink_en = (self.gcu_a >> 6) & 1
                    self.rf_sink_idx = self.gcu_a & 0x3F
                elif self.priv_en:
                    if addr == 0x40: self.mstatus = self.gcu_a
                    elif addr == 0x41: self.mtvec = self.gcu_a
                    elif addr == 0x42: self.mepc = self.gcu_a
                    elif addr == 0x43: self.mcause = self.gcu_a
                    elif addr == 0x44: self.mtval = self.gcu_a
                    elif addr == 0x45: self.mie = self.gcu_a
                    elif addr == 0x47: self.mscratch = self.gcu_a
                    elif addr == 0x48: self.medeleg = self.gcu_a
                    elif addr == 0x49: self.mideleg = self.gcu_a
                    elif addr == 0x50: self.mstatus = (self.mstatus & ~self.SSTATUS_MASK) | (self.gcu_a & self.SSTATUS_MASK)
                    elif addr == 0x51: self.stvec = self.gcu_a
                    elif addr == 0x52: self.sepc = self.gcu_a
                    elif addr == 0x53: self.scause = self.gcu_a
                    elif addr == 0x54: self.stval = self.gcu_a
                    elif addr == 0x55: self.sscratch = self.gcu_a
                    elif addr == 0x56 and self.mmu_en: self.satp = self.gcu_a
            elif gcu_t_op == "SYS" and self.priv_en:
                sel = gcu_t_b & 7
                if sel == 2 and self.priv_mode == 3:  # MRET
                    redir_target = self.mepc
                    self.priv_mode = (self.mstatus >> 11) & 3
                    mpie = (self.mstatus >> 7) & 1
                    self.mstatus = (self.mstatus & ~((1 << 3) | (1 << 7) | (3 << 11))) | (mpie << 3) | (1 << 7)
                    trig_br = True
                elif sel == 3 and self.priv_mode != 0:  # SRET
                    redir_target = self.sepc
                    self.priv_mode = (self.mstatus >> 8) & 1
                    spie = (self.mstatus >> 5) & 1
                    self.mstatus = (self.mstatus & ~((1 << 1) | (1 << 5) | (1 << 8))) | (spie << 1) | (1 << 5)
                    trig_br = True
                elif sel == 4 and self.mmu_en and self.priv_mode != 0:  # SFENCE.VMA
                    self.sfence_reg = 1

        gcu_redir_pre = self.gcu_redirect
        self.gcu_redirect = 1 if trig_br else 0

        rep_last = (self.rep_cnt == 1)
        rep_cnt_pre = self.rep_cnt
        if not self.halted:
            if trig_br:
                self.rep_cnt = 0
                self.pc_fetch = redir_target
            elif bundle_val and halt and self.rep_cnt == 0:
                self.halted = 1
            elif bundle_val and self.rep_cnt != 0:
                self.rep_cnt -= 1
                if self.rep_cnt == 0:
                    self.pc_exec = self.pc_fetch
                    self.pc_fetch = u32(self.pc_fetch + self.pc_inc)
            elif bundle_val and repeat != 0:
                self.rep_cnt = repeat
            else:
                self.pc_exec = self.pc_fetch
                self.pc_fetch = u32(self.pc_fetch + self.pc_inc)

        # Fetch pipeline registers (sees pre-edge gcu_redirect)
        if not self.halted:
            self.if_valid = 1
            if gcu_redir_pre:
                self.rep_act = 0
            else:
                if bundle_val and repeat != 0 and self.rep_act == 0:
                    self.rep_act = 1
                    self.rep_inst = active_inst
                elif self.rep_act and rep_last:
                    self.rep_act = 0

        return trace_line


def main() -> int:
    ap = argparse.ArgumentParser(description="Mahoraga v0 Golden Reference Simulator")
    ap.add_argument("imem_hex", type=Path, help="Input IMEM .hex file")
    ap.add_argument("--dmem", type=Path, default=None, help="Optional input DMEM .hex file")
    ap.add_argument("-t", "--trace", type=Path, default=None, help="Output trace file")
    ap.add_argument("--max-cycles", type=int, default=2000, help="Max simulation cycles")
    ap.add_argument("--imem-depth", type=int, default=1024, help="IMEM depth in bundles")
    ap.add_argument("--dmem-depth", type=int, default=4096, help="DMEM depth in 32-bit words")
    ap.add_argument("--profile", action="store_true", help="Print bus/FU utilization heatmap")
    ap.add_argument("--archfile", type=Path, default=None, help="Optional arch_resolved.json to verify FU/bus usage")
    ap.add_argument("--alu-lat", type=int, choices=[1, 2], default=None, help="Override ALU_SWAR latency (1 or 2 cycles)")
    ap.add_argument("--bundle-w", type=int, choices=[64, 128], default=128, help="Bundle width in bits (64 or 128)")
    ap.add_argument("--num-buses", type=int, default=8, help="Active transport bus count (for MARCH_CFG0/1)")
    ap.add_argument("--priv", action="store_true", help="Enable privilege modes and precise traps (G_PRIV_EN=true)")
    ap.add_argument("--mmu", action="store_true", help="Enable Sv32 MMU/TLB (implies --priv)")
    ap.add_argument("--fault-pc", type=lambda s: int(s, 0), default=None, help="Inject 1-cycle dmem_fault_i at bundle PC")
    ap.add_argument("--irq-pc", type=lambda s: int(s, 0), default=None, help="Inject 1-cycle irq_timer_i at bundle PC")
    ap.add_argument("--linux-soc", action="store_true", help="Enable Linux SoC MMIO (UART 8250, CLINT, syscon, ext RAM)")
    ap.add_argument("--ext-ram", type=Path, default=None, help="Hex file preloaded at 0x8000_0000 for --linux-soc")
    ap.add_argument("--boot-pc", type=lambda s: int(s, 0), default=None, help="Optional guest boot PC written to dmem[2]")
    ap.add_argument("--uart-out", type=Path, default=None, help="Write UART 8250 TX bytes to file")
    args = ap.parse_args()

    arch_cfg = None
    if args.archfile is not None:
        import json
        arch_cfg = json.loads(args.archfile.read_text())
    alu_lat = args.alu_lat if args.alu_lat is not None else (int(arch_cfg.get("alu_latency", arch_cfg.get("G_ALU_LATENCY", 2))) if arch_cfg else 2)
    mmu_en = args.mmu or (bool(arch_cfg.get("mmu_en", False)) if arch_cfg else False)
    priv_en = args.priv or mmu_en or (bool(arch_cfg.get("priv_en", False)) if arch_cfg else False)

    words = [int(line.strip(), 16) for line in args.imem_hex.read_text().splitlines() if line.strip()]
    ext_words = None
    if args.ext_ram and args.ext_ram.exists():
        ext_words = [0] * 16384
        for idx, line in enumerate(ln.strip() for ln in args.ext_ram.read_text().splitlines() if ln.strip()):
            if idx < len(ext_words):
                ext_words[idx] = int(line, 16) & 0xFFFFFFFF
    uart_buf = bytearray() if (args.linux_soc or args.uart_out) else None
    sim = MahoragaGoldenSim(
        words,
        imem_depth=max(args.imem_depth, len(words) + 16),
        dmem_depth=args.dmem_depth,
        alu_latency=alu_lat,
        bundle_w=args.bundle_w,
        num_buses=args.num_buses,
        priv_en=priv_en,
        mmu_en=mmu_en,
        fault_pc=args.fault_pc,
        irq_pc=args.irq_pc,
        linux_soc=args.linux_soc,
        ext_ram_words=ext_words,
        uart_out=uart_buf,
    )
    if args.dmem and args.dmem.exists():
        dwords = [int(line.strip(), 16) for line in args.dmem.read_text().splitlines() if line.strip()]
        for idx, dw in enumerate(dwords):
            if idx < len(sim.dmem):
                sim.dmem[idx] = dw & 0xFFFFFFFF
    if args.boot_pc is not None:
        sim.dmem[2] = args.boot_pc & 0xFFFFFFFF
    traces = []
    for cyc in range(args.max_cycles):
        if sim.halted:
            break
        tr = sim.step(cyc)
        if args.trace is not None:
            traces.append(tr)

    if args.trace is not None:
        args.trace.parent.mkdir(parents=True, exist_ok=True)
        args.trace.write_text("\n".join(traces) + "\n")
    cyc_cnt = sim.prof["cycles"]
    if args.uart_out is not None and uart_buf is not None:
        args.uart_out.parent.mkdir(parents=True, exist_ok=True)
        args.uart_out.write_bytes(bytes(uart_buf))
    if sim.linux_soc:
        print(f"[mahoraga_sim] Simulated {cyc_cnt} cycles (halted={sim.halted}, syscon={sim.syscon_halt}/0x{sim.syscon_code:08X}, uart_tx={len(uart_buf or b'')})")
    else:
        print(f"[mahoraga_sim] Simulated {cyc_cnt} cycles (halted={sim.halted}, dmem[0]=0x{sim.dmem[0]:08X})")
    if args.profile and cyc_cnt > 0:
        bus_denom = int(arch_cfg.get("bus_count", arch_cfg.get("NUM_BUSES", 8))) if arch_cfg else 8
        b_pct = [100.0 * x / cyc_cnt for x in sim.prof["bus"][:bus_denom]]
        avg_b = sum(sim.prof["bus"]) / cyc_cnt
        print("  BUS % : " + " ".join(f"B{i}={p:4.1f}%" for i, p in enumerate(b_pct)) + f" | avg={avg_b:.2f}/{bus_denom}")
        fu_str = " ".join(f"{k}={100.0*v/cyc_cnt:4.1f}%" for k, v in sim.prof["fu"].items())
        print(f"  FU %  : {fu_str}")
        print(f"  RF/CTL: RFW0={100.0*sim.prof['rfw0']/cyc_cnt:4.1f}% RFW1={100.0*sim.prof['rfw1']/cyc_cnt:4.1f}% "
              f"BOOL={100.0*sim.prof['bool_rf']/cyc_cnt:4.1f}% RF_IND={sim.prof['rf_ind']} REPEAT={sim.prof['repeat']}")
        top_ops = sorted(sim.prof["ops"].items(), key=lambda kv: -kv[1])[:10]
        print("  TOP OP: " + ", ".join(f"{k}:{v}" for k, v in top_ops))
    if arch_cfg is not None:
        alu_n = int(arch_cfg.get("alu_count", arch_cfg.get("N_ALU_SWAR", 2)))
        lsu_n = int(arch_cfg.get("lsu_count", arch_cfg.get("N_LSU", 2)))
        mul_n = int(arch_cfg.get("mul_count", arch_cfg.get("N_MUL_DIV", 1)))
        violations = []
        if alu_n < 2 and sim.prof["fu"].get("ALU1", 0) > 0:
            violations.append(f"ALU1 used {sim.prof['fu']['ALU1']}x (alu_count={alu_n})")
        if lsu_n < 2 and sim.prof["fu"].get("LSU1", 0) > 0:
            violations.append(f"LSU1 used {sim.prof['fu']['LSU1']}x (lsu_count={lsu_n})")
        if mul_n == 0 and sim.prof["fu"].get("MUL0", 0) > 0:
            violations.append(f"MUL0 used {sim.prof['fu']['MUL0']}x (mul_count=0)")
        if violations:
            print("[mahoraga_sim] ARCH VIOLATION: " + "; ".join(violations), file=sys.stderr)
            return 2
    return 0 if sim.halted else 1


if __name__ == "__main__":
    sys.exit(main())
