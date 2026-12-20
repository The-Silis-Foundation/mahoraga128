# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0.6 - Full RV32IMA+Zicsr + S-Mode + Sv32 MMU + Built-in SBI Emulator
# Tuned for G_ALU_LATENCY = 1. Runs on rtl/soc/mahoraga_linux_soc.vhd
# with G_IMEM_ADDR_W >= 12 (4096 bundles) and G_DMEM_ADDR_W >= 14 (64 KiB).
#
# Internal BRAM Map (64 KiB, 0x0000..0xFFFF):
#   0x0000 : magic/result
#   0x0004 : DTB physical address (default 0x8000_1000)
#   0x0008 : Boot guest PC (default 0x8000_0000; 0x8040_0000 for vmlinux.bin)
#   0x0010 : stvec         0x0014 : sscratch      0x0018 : sepc
#   0x001C : scause        0x0020 : stval         0x0024 : minstret_hi
#   0x0028 : mcycle_hi     0x002C : medeleg       0x0030 : mideleg
#   0x0034 : mcounteren    0x0038 : scounteren
#   0x0040..0x0058 : xlate save/return slots (0x4C=amo_rs2, 0x50=ret, 0x54=va)
#   0x005C..0x0070 : L0 micro-TLB tags/pa_base (rd, wr, it)
#   0x0400..0x07FF : 64-entry direct-mapped ITLB (16B/entry)
#   0x0800..0x0BFF : 64-entry direct-mapped DTLB (16B/entry)
#   0x2000..0x9FFF : 2048-slot direct-mapped decoded cache (16B/slot)
#
# External Memory Map (LSU0 only):
#   0x1000_0000 : 8250/16550 UART (THR/RBR, LSR)
#   0x1100_0000 : CLINT (0x4000 mtimecmp, 0xBFF8 mtime)
#   0x1110_0000 : Syscon (0x5555 poweroff, 0x7777 reboot)
#   0x8000_0000+: Guest Physical RAM
#
# RF_B Register Map (r32..r63):
#   r32=guest_pc  r33=inst        r34=minstret_lo r35=tmp/va
#   r36=tmp       r37=rf_ind      r38=imm         r39=mstatus/sstatus
#   r40=mtvec     r41=mscratch    r42=mepc        r43=mcause/trap_cause
#   r44=mtval     r45=mie/sie     r46=mip/sip     r47=lr_valid
#   r48=lr_pa     r49=PEXT_mask   r50=op_tbl      r51=rs1/leaf_imm
#   r52=rs2/csr   r53=xlate_pa    r54=mcycle_lo   r55=tmp
#   r56=satp      r57=slot_addr   r58=handler     r59=priv(3=M,1=S,0=U)
#   r60=0x2000    r61=0x7FF0      r62=0x11000000  r63=xlate_type(0=L,1=S,2=X)
#
# Boot Handoff: starts in S-mode (priv=1, satp=0), a0=0, a1=DTB, pc=boot_pc.
# Built-in SBI handles S-mode ECALLs (v0.1 legacy + v0.2 Base/TIME/SRST).
# =============================================================================

start:
    # Hardwire guest x0 (r0) to 0 via CSR_RF_SINK (CSR 0x40 <- 0x03)
    IMM(0x40) -> GCU0.A
    IMM(0x03) -> GCU0.TRIG_CSR_WR

    IMM(0) -> r1 ; IMM(0) -> r32
    IMM(0) -> r2
    IMM(0) -> r3
    IMM(0) -> r4
    IMM(0) -> r5
    IMM(0) -> r6
    IMM(0) -> r7
    IMM(0) -> r8
    IMM(0) -> r9
    IMM(0) -> r10
    IMM(0) -> r11
    IMM(0) -> r12
    IMM(0) -> r13
    IMM(0) -> r14
    IMM(0) -> r15
    IMM(0) -> r16
    IMM(0) -> r17
    IMM(0) -> r18
    IMM(0) -> r19
    IMM(0) -> r20
    IMM(0) -> r21
    IMM(0) -> r22
    IMM(0) -> r23
    IMM(0) -> r24
    IMM(0) -> r25
    IMM(0) -> r26
    IMM(0) -> r27
    IMM(0) -> r28
    IMM(0) -> r29
    IMM(0) -> r30
    IMM(0) -> r31

    # Load optional DTB PA from dmem[1] (offset 4); default 0x80001000
    IMM(0) -> LSU1.ADDR
    IMM(4) -> LSU1.TRIG_LD_W
    IMM(0) -> LSU0.ADDR
    IMM(8) -> LSU0.TRIG_LD_W
    NOP
    LSU1.RDATA -> r11
    LSU0.RDATA -> r32
    r11 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r32 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(0x80001000) -> r11
    B1? IMM(0x80000000) -> r32

    # Initialize architectural & emulator state
    IMM(0) -> r34
    IMM(0x00000100) -> r39          # mstatus (SPP=1, SIE=0)
    IMM(0) -> r40
    IMM(0) -> r41
    IMM(0) -> r42
    IMM(0) -> r43
    IMM(0) -> r44
    IMM(0) -> r45
    IMM(0) -> r46
    IMM(0) -> r47
    IMM(0) -> r48
    IMM(0x01FF8F80) -> r49
    IMM(op_tbl) -> r50
    IMM(0) -> r54
    IMM(0) -> r55
    IMM(0) -> r56                   # satp = 0 (Bare)
    IMM(1) -> r59                   # Start in S-mode (1) for Linux / SBI
    IMM(0x2000) -> r60
    IMM(0x7FF0) -> r61
    IMM(0x11000000) -> r62
    IMM(0) -> r63

    # Clear S-mode CSRs & scratch in internal BRAM
    IMM(0) -> LSU1.ADDR
    IMM(0) -> LSU1.WDATA
    IMM(0x10) -> LSU1.TRIG_ST_W   # stvec
    IMM(0x14) -> LSU1.TRIG_ST_W   # sscratch
    IMM(0x18) -> LSU1.TRIG_ST_W   # sepc
    IMM(0x1C) -> LSU1.TRIG_ST_W   # scause
    IMM(0x20) -> LSU1.TRIG_ST_W   # stval
    IMM(0x24) -> LSU1.TRIG_ST_W   # minstret_hi
    IMM(0x28) -> LSU1.TRIG_ST_W   # mcycle_hi
    IMM(0x0000FFFF) -> LSU1.WDATA
    IMM(0x2C) -> LSU1.TRIG_ST_W   # medeleg
    IMM(0x00000222) -> LSU1.WDATA
    IMM(0x30) -> LSU1.TRIG_ST_W   # mideleg
    IMM(0xFFFFFFFF) -> LSU1.WDATA
    IMM(0x34) -> LSU1.TRIG_ST_W   # mcounteren
    IMM(0x38) -> LSU1.TRIG_ST_W   # scounteren

    # Flush TLBs, L0 micro-TLBs, and 2048-slot decoded cache
    IMM(start_done) -> LSU1.WDATA
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(flush_all) -> GCU0.TRIG_JUMP
    NOP
start_done:
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# MAIN DISPATCH LOOP (periodic CLINT poll + 2048-slot decoded cache lookup)
# =============================================================================
dispatch:
    # t0: slot_off = (guest_pc << 2) & 0x7FF0, bump mcycle/minstret
    r32 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    r54 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    ALU0.RES -> r54 ; ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0 ; r34 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    SHIFT0.RES -> ALU0.A ; r61 -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r60 -> ALU0.TRIG_ADD
    ALU0.RES -> r57
    ALU1.RES -> r34 ; ALU1.RES -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B0? IMM(bump_cycle_hi) -> GCU0.TRIG_JUMP
    B1? IMM(bump_instret_hi) -> GCU0.TRIG_JUMP
    # Poll CLINT every 64 cycles if sie.STIE (bit 5) != 0 and (priv==0 || sstatus.SIE)
    r54 -> ALU0.A ; IMM(0x3F) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    r45 -> ALU0.A ; IMM(0x20) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    r59 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(poll_clint) -> GCU0.TRIG_JUMP
    r39 -> ALU0.A ; IMM(0x02) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    IMM(poll_clint) -> GCU0.TRIG_JUMP
    NOP

bump_cycle_hi:
    IMM(0) -> LSU1.ADDR
    IMM(0x28) -> LSU1.TRIG_LD_W
    NOP
    NOP
    LSU1.RDATA -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    ALU0.RES -> LSU1.WDATA
    IMM(0x28) -> LSU1.TRIG_ST_W
    B1? IMM(bump_instret_hi) -> GCU0.TRIG_JUMP
    IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    NOP

bump_instret_hi:
    IMM(0) -> LSU1.ADDR
    IMM(0x24) -> LSU1.TRIG_LD_W
    NOP
    NOP
    LSU1.RDATA -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    ALU0.RES -> LSU1.WDATA
    IMM(0x24) -> LSU1.TRIG_ST_W
    IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    NOP

poll_clint:
    r62 -> LSU0.ADDR ; IMM(0xBFF8) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r51
    IMM(0xBFFC) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r52
    IMM(0x4000) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r53
    IMM(0x4004) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r36
    # Compare unsigned 64-bit: (r52:r51) >= (r36:r53)
    r52 -> ALU0.A ; r36 -> ALU0.TRIG_CMP_GTU
    r52 -> ALU1.A ; r36 -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(fire_stimer_irq) -> GCU0.TRIG_JUMP
    r51 -> ALU0.A ; r53 -> ALU0.TRIG_CMP_LTU
    NB1? IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    ALU0.RES -> B0
    NB0? IMM(fire_stimer_irq) -> GCU0.TRIG_JUMP
    IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    NOP

fire_stimer_irq:
    r46 -> ALU0.A ; IMM(0x20) -> ALU0.TRIG_OR
    ALU0.RES -> r46
    IMM(0x80000005) -> r43
    IMM(0) -> r44
    IMM(take_trap_s) -> GCU0.TRIG_JUMP
    NOP

dispatch_fetch:
    # tag = guest_pc | (priv_mode & 3)  (isolates U=0, S=1, M=3 cleanly!)
    r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r32 -> ALU0.TRIG_OR
    ALU0.RES -> r35
    r57 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W # t0: tag (ready t3)
    r57 -> LSU1.ADDR ; IMM(4) -> LSU1.TRIG_LD_W # t1: handler (ready t4)
    r57 -> LSU0.ADDR ; IMM(8) -> LSU0.TRIG_LD_W # t2: rf_ind (ready t5)
    r35 -> ALU0.A ; LSU0.RDATA -> ALU0.TRIG_CMP_EQ ; IMM(12) -> LSU1.TRIG_LD_W
    ALU0.RES -> B0 ; LSU1.RDATA -> r58
    B0? LSU0.RDATA -> RF_IND ; NB0? IMM(cold_decode) -> GCU0.TRIG_JUMP
    B0? LSU1.RDATA -> r51 ; B0? r58 -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# COLD DECODE (translate guest_pc if Sv32 active, fetch inst, table jump)
# =============================================================================
cold_decode:
    r32 -> r35
    r32 -> r53
    r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU1.RES -> B0 ; ALU0.RES -> B1
    NB0? IMM(cold_decode_pa) -> GCU0.TRIG_JUMP
    B1? IMM(cold_decode_pa) -> GCU0.TRIG_JUMP
    IMM(2) -> r63
    IMM(cold_decode_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_it_fast) -> GCU0.TRIG_JUMP
    NOP

cold_decode_pa:
    r53 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W
    IMM(4) -> GCU0.A
    r50 -> GCU0.TRIG_TBL_BASE
    LSU0.RDATA -> r33
    r33 -> SHIFT0.A ; r49 -> SHIFT0.TRIG_PEXT
    NOP
    NOP
    SHIFT0.RES -> r37
    r33 -> SHIFT0.A ; IMM(0x142) -> SHIFT0.TRIG_BEXT
    r37 -> RF_IND
    SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP

cache_commit:
    # tag = r32 | (r59 & 3)
    r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r32 -> ALU0.TRIG_OR
    ALU0.RES -> LSU0.WDATA ; r57 -> LSU0.ADDR ; r57 -> LSU1.ADDR
    IMM(0) -> LSU0.TRIG_ST_W ; r58 -> LSU1.WDATA
    IMM(4) -> LSU1.TRIG_ST_W ; r37 -> LSU0.WDATA
    IMM(8) -> LSU0.TRIG_ST_W ; r38 -> LSU1.WDATA
    IMM(12) -> LSU1.TRIG_ST_W ; r37 -> RF_IND
    r38 -> r51 ; r58 -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# SV32 TRANSLATION SUBROUTINES (L0 micro-TLB -> 64-entry L1 TLB -> 2-level PTW)
# Inputs : r35 = VA, r63 = access (0=load, 1=store, 2=fetch), dmem[0x50] = ret
# Output : r53 = PA (preserves r32, r37, r39, r49, r50, r54, r56..r62)
# Faults : jumps directly to take_trap with cause 12/13/15, tval = VA
# =============================================================================
# Compute L0 tag into r36: (va>>12) | ((priv&1)<<20) | (sum<<21) | (mxr<<22) | 0x80000000
xlate_it_fast:
    r35 -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_SRL
    r59 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU0.RES -> r36 ; SHIFT0.RES -> ALU0.A ; IMM(0x80000000) -> ALU0.TRIG_OR
    ALU0.RES -> r55
    r36 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SLL
    IMM(0) -> LSU1.ADDR
    IMM(0x6C) -> LSU1.TRIG_LD_W
    SHIFT0.RES -> ALU0.A ; r55 -> ALU0.TRIG_OR
    ALU0.RES -> r36
    LSU1.RDATA -> ALU0.A ; r36 -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_slow) -> GCU0.TRIG_JUMP
    IMM(0x70) -> LSU1.TRIG_LD_W
    IMM(0x50) -> LSU1.TRIG_LD_W
    r35 -> ALU0.A ; IMM(0xFFF) -> ALU0.TRIG_AND
    LSU1.RDATA -> ALU1.A ; ALU0.RES -> ALU1.TRIG_OR
    LSU1.RDATA -> r58
    ALU1.RES -> r53
    r58 -> GCU0.TRIG_JUMP
    NOP

xlate_rd_fast:
    r35 -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_SRL
    r39 -> ALU0.A ; IMM(0x000C0000) -> ALU0.TRIG_AND # SUM[18], MXR[19]
    ALU0.RES -> r36 ; SHIFT0.RES -> ALU0.A ; IMM(0x80000000) -> ALU0.TRIG_OR
    ALU0.RES -> r55
    r36 -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SLL # move [19:18] -> [22:21]
    r59 -> ALU1.A ; IMM(1) -> ALU1.TRIG_AND
    SHIFT0.RES -> ALU0.A ; r55 -> ALU0.TRIG_OR
    ALU0.RES -> r55
    ALU1.RES -> r36
    r36 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SLL
    IMM(0) -> LSU1.ADDR
    IMM(0x5C) -> LSU1.TRIG_LD_W
    SHIFT0.RES -> ALU0.A ; r55 -> ALU0.TRIG_OR
    ALU0.RES -> r36
    LSU1.RDATA -> ALU0.A ; r36 -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_slow) -> GCU0.TRIG_JUMP
    IMM(0x60) -> LSU1.TRIG_LD_W
    IMM(0x50) -> LSU1.TRIG_LD_W
    r35 -> ALU0.A ; IMM(0xFFF) -> ALU0.TRIG_AND
    LSU1.RDATA -> ALU1.A ; ALU0.RES -> ALU1.TRIG_OR
    LSU1.RDATA -> r58
    ALU1.RES -> r53
    r58 -> GCU0.TRIG_JUMP
    NOP

xlate_wr_fast:
    r35 -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_SRL
    r39 -> ALU0.A ; IMM(0x00040000) -> ALU0.TRIG_AND # SUM[18]
    ALU0.RES -> r36 ; SHIFT0.RES -> ALU0.A ; IMM(0x80000000) -> ALU0.TRIG_OR
    ALU0.RES -> r55
    r36 -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SLL # move [18] -> [21]
    r59 -> ALU1.A ; IMM(1) -> ALU1.TRIG_AND
    SHIFT0.RES -> ALU0.A ; r55 -> ALU0.TRIG_OR
    ALU0.RES -> r55
    ALU1.RES -> r36
    r36 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SLL
    IMM(0) -> LSU1.ADDR
    IMM(0x64) -> LSU1.TRIG_LD_W
    SHIFT0.RES -> ALU0.A ; r55 -> ALU0.TRIG_OR
    ALU0.RES -> r36
    LSU1.RDATA -> ALU0.A ; r36 -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_slow) -> GCU0.TRIG_JUMP
    IMM(0x68) -> LSU1.TRIG_LD_W
    IMM(0x50) -> LSU1.TRIG_LD_W
    r35 -> ALU0.A ; IMM(0xFFF) -> ALU0.TRIG_AND
    LSU1.RDATA -> ALU1.A ; ALU0.RES -> ALU1.TRIG_OR
    LSU1.RDATA -> r58
    ALU1.RES -> r53
    r58 -> GCU0.TRIG_JUMP
    NOP

xlate_slow:
    # Save VA (r35) and L0 tag (r36)
    IMM(0) -> LSU1.ADDR
    r35 -> LSU1.WDATA
    IMM(0x54) -> LSU1.TRIG_ST_W
    r36 -> LSU1.WDATA
    IMM(0x58) -> LSU1.TRIG_ST_W
    # L1 TLB index: ((va >> 12) & 0x3F) << 4 + (0x400 if fetch else 0x800)
    r35 -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_SRL
    r63 -> ALU1.A ; IMM(2) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B0 ; SHIFT0.RES -> ALU0.A
    IMM(0x80000000) -> ALU0.TRIG_OR
    ALU0.RES -> r51                                     # vpn_tag = (va>>12)|0x80000000
    SHIFT0.RES -> ALU0.A ; IMM(0x3F) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SLL
    NOP
    B0? IMM(0x0400) -> ALU0.A
    NB0? IMM(0x0800) -> ALU0.A
    SHIFT0.RES -> r53
    r53 -> ALU0.TRIG_ADD
    ALU0.RES -> r52                                     # tlb_entry_addr
    r52 -> LSU1.ADDR ; IMM(0) -> LSU1.TRIG_LD_W
    IMM(4) -> LSU1.TRIG_LD_W
    IMM(8) -> LSU1.TRIG_LD_W
    LSU1.RDATA -> ALU0.A ; r51 -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0 ; LSU1.RDATA -> r53 # pa_base
    LSU1.RDATA -> r55                                   # perm
    NB0? IMM(ptw_walk) -> GCU0.TRIG_JUMP
    IMM(xlate_check_perm) -> GCU0.TRIG_JUMP
    NOP

ptw_walk:
    # Level 1 PTE addr = ((satp & 0x3FFFFF) << 12) + (((va >> 22) & 0x3FF) << 2)
    r56 -> ALU0.A ; IMM(0x003FFFFF) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_SLL
    r35 -> SHIFT0.A
    SHIFT0.RES -> r53                                   # table_pa
    IMM(22) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x3FF) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r53 -> ALU0.TRIG_ADD
    ALU0.RES -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r55                                   # l1_pte
    # Fault if V==0 or (R==0 && W==1)
    r55 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    r55 -> ALU0.A ; IMM(6) -> ALU0.TRIG_AND # R|W bits [2:1]
    ALU0.RES -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ # W=1, R=0
    ALU0.RES -> B0
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    # Check leaf (R==1 or X==1, bits [3:1] & 0xA != 0)
    r55 -> ALU0.A ; IMM(0x0A) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(ptw_l0) -> GCU0.TRIG_JUMP
    # 4 MiB megapage: check PPN[9:0] (bits [19:10]) == 0 and PPN[21:20] (bits [31:30]) == 0
    r55 -> ALU0.A ; IMM(0xC00FFC00) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    # pa_base = ((pte >> 10) & 0xFFC00) << 12 | (va & 0x003FF000)
    r55 -> ALU0.A ; IMM(0xFFF00000) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL # bits [31:20] -> [31:22]
    r35 -> ALU0.A ; IMM(0x003FF000) -> ALU0.TRIG_AND
    SHIFT0.RES -> ALU1.A ; ALU0.RES -> ALU1.TRIG_OR
    ALU1.RES -> r53
    r55 -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND
    ALU0.RES -> r55
    IMM(xlate_fill_check) -> GCU0.TRIG_JUMP
    NOP

ptw_l0:
    # Check pointer PPN[21:20] == 0
    r55 -> ALU0.A ; IMM(0xC0000000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    # l0_table = ((pte >> 10) << 12) = (pte & 0x3FFFFC00) << 2
    r55 -> ALU0.A ; IMM(0x3FFFFC00) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    r35 -> SHIFT0.A
    SHIFT0.RES -> r53
    IMM(12) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x3FF) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r53 -> ALU0.TRIG_ADD
    ALU0.RES -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r55                                   # l0_pte
    # Fault if V==0 or (R==0 && W==1) or (R==0 && X==0) or PPN[21:20]!=0
    r55 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    r55 -> ALU0.A ; IMM(6) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    r55 -> ALU0.A ; IMM(0x0A) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    r55 -> ALU0.A ; IMM(0xC0000000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    # pa_base = (pte & 0x3FFFFC00) << 2
    r55 -> ALU0.A ; IMM(0x3FFFFC00) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    r55 -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND
    SHIFT0.RES -> r53
    ALU0.RES -> r55

xlate_fill_check:
    # Check perm BEFORE filling TLB (so faulting A=0/D=0 PTEs never pollute TLB!)
    # Save flag r38=1 to indicate PTW fill needed after check
    IMM(1) -> r38
    IMM(xlate_perm_core) -> GCU0.TRIG_JUMP
    NOP

xlate_check_perm:
    IMM(0) -> r38

xlate_perm_core:
    # r55 = perm [7:0] = D,A,G,U,X,W,R,V ; r63 = 0(L)/1(S)/2(X) ; r59 = priv
    # 1. A bit (0x40) must be 1
    r55 -> ALU0.A ; IMM(0x40) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    # 2. U-mode requires U=1 (0x10)
    r59 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r55 -> ALU1.A ; IMM(0x10) -> ALU1.TRIG_AND
    ALU0.RES -> B0 ; ALU1.RES -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B0? IMM(xlate_chk_u) -> GCU0.TRIG_JUMP
    IMM(xlate_chk_s) -> GCU0.TRIG_JUMP
    NOP
xlate_chk_u:
    B1? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    IMM(xlate_perm_rwx) -> GCU0.TRIG_JUMP
    NOP
xlate_chk_s:
    # 3. S-mode with U=1 faults on fetch OR when sstatus.SUM (bit 18) == 0
    r59 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_perm_rwx) -> GCU0.TRIG_JUMP
    B1? IMM(xlate_perm_rwx) -> GCU0.TRIG_JUMP          # U==0, S-mode OK
    # U==1 and S-mode:
    r63 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r39 -> ALU1.A ; IMM(0x00040000) -> ALU1.TRIG_AND
    ALU0.RES -> B0 ; ALU1.RES -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    B1? IMM(xlate_fault) -> GCU0.TRIG_JUMP

xlate_perm_rwx:
    r63 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r63 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(xlate_chk_x) -> GCU0.TRIG_JUMP
    B1? IMM(xlate_chk_w) -> GCU0.TRIG_JUMP
    # Load: R (0x02) or (MXR && X (0x08))
    r55 -> ALU0.A ; IMM(0x02) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_ok) -> GCU0.TRIG_JUMP
    r39 -> ALU0.A ; IMM(0x00080000) -> ALU0.TRIG_AND
    r55 -> ALU1.A ; IMM(0x08) -> ALU1.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU1.RES -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    B1? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    IMM(xlate_ok) -> GCU0.TRIG_JUMP
    NOP
xlate_chk_x:
    r55 -> ALU0.A ; IMM(0x08) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    IMM(xlate_ok) -> GCU0.TRIG_JUMP
    NOP
xlate_chk_w:
    # Store: W (0x04) && D (0x80)
    r55 -> ALU0.A ; IMM(0x84) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0x84) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(xlate_fault) -> GCU0.TRIG_JUMP
    NOP

xlate_ok:
    # Fill L1 TLB if r38==1
    r38 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(xlate_fill_l0) -> GCU0.TRIG_JUMP
    r52 -> LSU1.ADDR ; r51 -> LSU1.WDATA
    IMM(0) -> LSU1.TRIG_ST_W
    r53 -> LSU1.WDATA
    IMM(4) -> LSU1.TRIG_ST_W
    r55 -> LSU1.WDATA
    IMM(8) -> LSU1.TRIG_ST_W

xlate_fill_l0:
    # Reload L0 tag from 0x58
    IMM(0) -> LSU1.ADDR
    IMM(0x58) -> LSU1.TRIG_LD_W
    NOP
    NOP
    LSU1.RDATA -> r36
    r63 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r63 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> LSU1.WDATA
    B0? IMM(0x5C) -> LSU1.TRIG_ST_W
    B0? r53 -> LSU1.WDATA
    B0? IMM(0x60) -> LSU1.TRIG_ST_W
    B1? r36 -> LSU1.WDATA
    B1? IMM(0x64) -> LSU1.TRIG_ST_W
    B1? r53 -> LSU1.WDATA
    B1? IMM(0x68) -> LSU1.TRIG_ST_W
    r63 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? r36 -> LSU1.WDATA
    B0? IMM(0x6C) -> LSU1.TRIG_ST_W
    B0? r53 -> LSU1.WDATA
    B0? IMM(0x70) -> LSU1.TRIG_ST_W
    # Return pa = r53 | (va & 0xFFF) to dmem[0x50]
    IMM(0x50) -> LSU1.TRIG_LD_W
    r35 -> ALU0.A ; IMM(0xFFF) -> ALU0.TRIG_AND
    r53 -> ALU1.A ; ALU0.RES -> ALU1.TRIG_OR
    LSU1.RDATA -> r58
    ALU1.RES -> r53
    r58 -> GCU0.TRIG_JUMP
    NOP

xlate_fault:
    r35 -> r44                                          # tval = VA
    r63 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r63 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    IMM(13) -> r43                                      # Default: Load page fault
    B0? IMM(12) -> r43                                  # Inst page fault
    B1? IMM(15) -> r43                                  # Store/AMO page fault
    IMM(take_trap) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# FLUSH SUBROUTINE (clears L0, ITLB, DTLB, 2048-slot decoded cache)
# Returns to dmem[0x50]. Preserves r32, r37, r56, r59..r62.
# =============================================================================
flush_all:
    IMM(0) -> LSU1.ADDR ; IMM(0) -> LSU1.WDATA
    IMM(0x5C) -> LSU1.TRIG_ST_W
    IMM(0x64) -> LSU1.TRIG_ST_W
    IMM(0x6C) -> LSU1.TRIG_ST_W
    # Clear 64 ITLB (0x0400..0x07F0) and 64 DTLB (0x0800..0x0BF0)
    IMM(0) -> r35
flush_tlb_loop:
    r35 -> ALU0.A ; IMM(0x0400) -> ALU0.TRIG_ADD
    r35 -> ALU1.A ; IMM(0x0800) -> ALU1.TRIG_ADD
    ALU0.RES -> LSU1.ADDR ; IMM(0) -> LSU1.TRIG_ST_W
    ALU1.RES -> LSU1.ADDR
    IMM(0) -> LSU1.TRIG_ST_W
    r35 -> ALU0.A ; IMM(16) -> ALU0.TRIG_ADD
    ALU0.RES -> r35 ; ALU0.RES -> ALU0.A ; IMM(1024) -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    B0? IMM(flush_tlb_loop) -> GCU0.TRIG_JUMP
    NOP
flush_icache_only:
    IMM(0) -> r35
    IMM(0xFFFFFFFF) -> LSU1.WDATA
flush_ic_loop:
    r35 -> ALU0.A ; r60 -> ALU0.TRIG_ADD
    ALU0.RES -> LSU1.ADDR ; IMM(0) -> LSU1.TRIG_ST_W
    r35 -> ALU0.A ; IMM(16) -> ALU0.TRIG_ADD
    ALU0.RES -> r35 ; ALU0.RES -> ALU0.A ; IMM(0x8000) -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    B0? IMM(flush_ic_loop) -> GCU0.TRIG_JUMP
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_LD_W
    NOP
    NOP
    LSU1.RDATA -> r58
    r58 -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# OPCODE JUMP TABLE (32 entries x 16B)
# =============================================================================
op_tbl:
    IMM(do_load)    -> GCU0.TRIG_JUMP    # 00: LOAD
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_fence)   -> GCU0.TRIG_JUMP    # 03: FENCE / FENCE.I
    IMM(do_op_imm)  -> GCU0.TRIG_JUMP    # 04: OP-IMM
    IMM(do_auipc)   -> GCU0.TRIG_JUMP    # 05: AUIPC
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_store)   -> GCU0.TRIG_JUMP    # 08: STORE
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_amo)     -> GCU0.TRIG_JUMP    # 11: AMO / RV32A
    IMM(do_op)      -> GCU0.TRIG_JUMP    # 12: OP / RV32M
    IMM(do_lui)     -> GCU0.TRIG_JUMP    # 13: LUI
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_branch)  -> GCU0.TRIG_JUMP    # 24: BRANCH
    IMM(do_jalr)    -> GCU0.TRIG_JUMP    # 25: JALR
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_jal)     -> GCU0.TRIG_JUMP    # 27: JAL
    IMM(do_system)  -> GCU0.TRIG_JUMP    # 28: SYSTEM
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP
    IMM(do_illegal) -> GCU0.TRIG_JUMP

step_next:
    r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# LUI / AUIPC / JAL / JALR / BRANCH
# =============================================================================
do_lui:
    r33 -> ALU0.A ; IMM(0xFFFFF000) -> ALU0.TRIG_AND
    ALU0.RES -> r38
    IMM(h_lui) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
h_lui:
    r51 -> r0[ind] ; r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
do_auipc:
    r33 -> ALU0.A ; IMM(0xFFFFF000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r32 -> ALU0.TRIG_ADD
    ALU0.RES -> r38
    IMM(h_lui) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
do_jal:
    r33 -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0xFFF00000) -> ALU0.TRIG_AND
    ALU0.RES -> r38
    r33 -> ALU0.A ; IMM(0x000FF000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_OR
    ALU0.RES -> r38
    r33 -> SHIFT0.A ; IMM(9) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x00000800) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_OR
    ALU0.RES -> r38
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x000007FE) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_OR
    ALU0.RES -> r38
    r32 -> ALU0.A ; r38 -> ALU0.TRIG_ADD
    ALU0.RES -> r38
    IMM(h_jal) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
h_jal:
    r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r0[ind] ; r51 -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
do_jalr:
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> r38
    IMM(h_jalr) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
h_jalr:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> ALU0.A ; IMM(0xFFFFFFFE) -> ALU0.TRIG_AND
    ALU0.RES -> r36 ; r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r0[ind] ; r36 -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

do_branch:
    r33 -> SHIFT0.A ; IMM(19) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0xFFFFF000) -> ALU0.TRIG_AND
    ALU0.RES -> r38
    r33 -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x00000800) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_OR
    ALU0.RES -> r38
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x000007E0) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_OR
    ALU0.RES -> r38
    r33 -> SHIFT0.A ; IMM(7) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x0000001E) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_OR
    ALU0.RES -> r38
    r32 -> ALU0.A ; r38 -> ALU0.TRIG_ADD
    ALU0.RES -> r38
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> r35
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_beq) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_bne) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(5) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_blt) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_bge) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(6) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(h_bltu) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    NB0? IMM(h_bgeu) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

h_beq:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_EQ ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    B0? r51 -> r32
    NB0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bne:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_EQ ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    NB0? r51 -> r32
    B0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_blt:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTS ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    B0? r51 -> r32
    NB0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bge:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTS ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    NB0? r51 -> r32
    B0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bltu:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTU ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    B0? r51 -> r32
    NB0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bgeu:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTU ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    NB0? r51 -> r32
    B0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# LOAD (with Sv32 fast-path bypass & L0 DTLB)
# =============================================================================
do_load:
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> r38
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> r35
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_lb) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_lh) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(4) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_lw) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_lbu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    IMM(h_lhu) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

h_lb:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r35
    ALU0.RES -> r53 ; r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU1.RES -> B0 ; r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B1 ; NB0? IMM(h_lb_pa) -> GCU0.TRIG_JUMP
    B1? IMM(h_lb_pa) -> GCU0.TRIG_JUMP
    IMM(0) -> r63
    IMM(h_lb_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_rd_fast) -> GCU0.TRIG_JUMP
    NOP
h_lb_pa:
    r53 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_B ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_lh:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r35
    ALU0.RES -> r53 ; r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU1.RES -> B0 ; r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B1 ; NB0? IMM(h_lh_pa) -> GCU0.TRIG_JUMP
    B1? IMM(h_lh_pa) -> GCU0.TRIG_JUMP
    IMM(0) -> r63
    IMM(h_lh_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_rd_fast) -> GCU0.TRIG_JUMP
    NOP
h_lh_pa:
    r53 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_H ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_lw:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r35
    ALU0.RES -> r53 ; r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU1.RES -> B0 ; r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B1 ; NB0? IMM(h_lw_pa) -> GCU0.TRIG_JUMP
    B1? IMM(h_lw_pa) -> GCU0.TRIG_JUMP
    IMM(0) -> r63
    IMM(h_lw_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_rd_fast) -> GCU0.TRIG_JUMP
    NOP
h_lw_pa:
    r53 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_lbu:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r35
    ALU0.RES -> r53 ; r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU1.RES -> B0 ; r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B1 ; NB0? IMM(h_lbu_pa) -> GCU0.TRIG_JUMP
    B1? IMM(h_lbu_pa) -> GCU0.TRIG_JUMP
    IMM(0) -> r63
    IMM(h_lbu_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_rd_fast) -> GCU0.TRIG_JUMP
    NOP
h_lbu_pa:
    r53 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_BU ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_lhu:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r35
    ALU0.RES -> r53 ; r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU1.RES -> B0 ; r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B1 ; NB0? IMM(h_lhu_pa) -> GCU0.TRIG_JUMP
    B1? IMM(h_lhu_pa) -> GCU0.TRIG_JUMP
    IMM(0) -> r63
    IMM(h_lhu_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_rd_fast) -> GCU0.TRIG_JUMP
    NOP
h_lhu_pa:
    r53 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_HU ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# STORE (with Sv32 fast-path bypass & L0 DTLB)
# =============================================================================
do_store:
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0xFFFFFFE0) -> ALU0.TRIG_AND
    ALU0.RES -> r38
    r33 -> SHIFT0.A ; IMM(7) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x1F) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_OR
    ALU0.RES -> r38
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> r35
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_sb) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_sh) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    IMM(h_sw) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

h_sb:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r35
    ALU0.RES -> r53 ; r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU1.RES -> B0 ; r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B1 ; NB0? IMM(h_sb_pa) -> GCU0.TRIG_JUMP
    B1? IMM(h_sb_pa) -> GCU0.TRIG_JUMP
    IMM(1) -> r63
    IMM(h_sb_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_wr_fast) -> GCU0.TRIG_JUMP
    NOP
h_sb_pa:
    r53 -> LSU0.ADDR ; RFR1[ind] -> LSU0.WDATA
    r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    IMM(0) -> LSU0.TRIG_ST_B ; ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_sh:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r35
    ALU0.RES -> r53 ; r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU1.RES -> B0 ; r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B1 ; NB0? IMM(h_sh_pa) -> GCU0.TRIG_JUMP
    B1? IMM(h_sh_pa) -> GCU0.TRIG_JUMP
    IMM(1) -> r63
    IMM(h_sh_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_wr_fast) -> GCU0.TRIG_JUMP
    NOP
h_sh_pa:
    r53 -> LSU0.ADDR ; RFR1[ind] -> LSU0.WDATA
    r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    IMM(0) -> LSU0.TRIG_ST_H ; ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_sw:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r35
    ALU0.RES -> r53 ; r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU1.RES -> B0 ; r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B1 ; NB0? IMM(h_sw_pa) -> GCU0.TRIG_JUMP
    B1? IMM(h_sw_pa) -> GCU0.TRIG_JUMP
    IMM(1) -> r63
    IMM(h_sw_pa) -> LSU1.WDATA
    IMM(0) -> LSU1.ADDR
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(xlate_wr_fast) -> GCU0.TRIG_JUMP
    NOP
h_sw_pa:
    r53 -> LSU0.ADDR ; RFR1[ind] -> LSU0.WDATA
    r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    IMM(0) -> LSU0.TRIG_ST_W ; ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# OP-IMM / OP / RV32M
# =============================================================================
do_op_imm:
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> r38
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> r35
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_addi) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_slli) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_slti) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_sltiu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(6) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_xori) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_ori) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(7) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(h_andi) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r33 -> ALU0.A ; IMM(0x40000000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(h_srli) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    NB0? IMM(h_srai) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

h_addi:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    ALU0.RES -> r0[ind] ; ALU1.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_slti:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_CMP_LTS ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    ALU0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND ; ALU1.RES -> r32
    ALU0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sltiu:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_CMP_LTU ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    ALU0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND ; ALU1.RES -> r32
    ALU0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_xori:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_XOR ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    ALU0.RES -> r0[ind] ; ALU1.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_ori:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_OR ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    ALU0.RES -> r0[ind] ; ALU1.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_andi:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_AND ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    ALU0.RES -> r0[ind] ; ALU1.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_slli:
    RFR0[ind] -> SHIFT0.A ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    r51 -> SHIFT0.TRIG_SLL ; ALU1.RES -> r32
    NOP
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
h_srli:
    RFR0[ind] -> SHIFT0.A ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    r51 -> SHIFT0.TRIG_SRL ; ALU1.RES -> r32
    NOP
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
h_srai:
    RFR0[ind] -> SHIFT0.A ; r32 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    r51 -> SHIFT0.TRIG_SRA ; ALU1.RES -> r32
    NOP
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP

do_op:
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    r33 -> ALU0.A ; IMM(0x02000000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    SHIFT0.RES -> r35 ; ALU0.RES -> B0
    IMM(0) -> r38
    NB0? IMM(do_muldiv) -> GCU0.TRIG_JUMP
    NOP
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B1? IMM(h_sll) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B0? IMM(do_op_addsub) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_slt) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_sltu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(6) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_xor) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_or) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(7) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(h_and) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r33 -> ALU0.A ; IMM(0x40000000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(h_srl) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    NB0? IMM(h_sra) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
do_op_addsub:
    r33 -> ALU0.A ; IMM(0x40000000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(h_add) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    NB0? IMM(h_sub) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
do_muldiv:
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_mul) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_mulh) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_mulhsu) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_mulhu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(5) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(h_div) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_divu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(6) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(h_rem) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    NB0? IMM(h_remu) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

h_add:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_ADD ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD ; ALU1.RES -> r0[ind]
    ALU0.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sub:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_SUB ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD ; ALU1.RES -> r0[ind]
    ALU0.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_slt:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTS ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD ; ALU1.RES -> ALU1.A
    ALU0.RES -> r32 ; IMM(1) -> ALU1.TRIG_AND
    ALU1.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sltu:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTU ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD ; ALU1.RES -> ALU1.A
    ALU0.RES -> r32 ; IMM(1) -> ALU1.TRIG_AND
    ALU1.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_xor:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_XOR ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD ; ALU1.RES -> r0[ind]
    ALU0.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_or:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_OR ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD ; ALU1.RES -> r0[ind]
    ALU0.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_and:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_AND ; r32 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD ; ALU1.RES -> r0[ind]
    ALU0.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sll:
    RFR0[ind] -> SHIFT0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> SHIFT0.TRIG_SLL ; IMM(4) -> ALU1.TRIG_ADD
    ALU1.RES -> r32
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
h_srl:
    RFR0[ind] -> SHIFT0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> SHIFT0.TRIG_SRL ; IMM(4) -> ALU1.TRIG_ADD
    ALU1.RES -> r32
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
h_sra:
    RFR0[ind] -> SHIFT0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> SHIFT0.TRIG_SRA ; IMM(4) -> ALU1.TRIG_ADD
    ALU1.RES -> r32
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
h_mul:
    RFR0[ind] -> MUL0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> MUL0.TRIG_MUL ; IMM(4) -> ALU1.TRIG_ADD
    ALU1.RES -> r32
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_mulh:
    RFR0[ind] -> MUL0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> MUL0.TRIG_MULH ; IMM(4) -> ALU1.TRIG_ADD
    ALU1.RES -> r32
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_mulhsu:
    RFR0[ind] -> MUL0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> MUL0.TRIG_MULHSU ; IMM(4) -> ALU1.TRIG_ADD
    ALU1.RES -> r32
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_mulhu:
    RFR0[ind] -> MUL0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> MUL0.TRIG_MULHU ; IMM(4) -> ALU1.TRIG_ADD
    ALU1.RES -> r32
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_div:
    RFR0[ind] -> MUL0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> MUL0.TRIG_DIV ; IMM(4) -> ALU1.TRIG_ADD
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    NOP
    ALU1.RES -> r32 ; MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_divu:
    RFR0[ind] -> MUL0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> MUL0.TRIG_DIVU ; IMM(4) -> ALU1.TRIG_ADD
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    NOP
    ALU1.RES -> r32 ; MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_rem:
    RFR0[ind] -> MUL0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> MUL0.TRIG_REM ; IMM(4) -> ALU1.TRIG_ADD
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    NOP
    ALU1.RES -> r32 ; MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_remu:
    RFR0[ind] -> MUL0.A ; RFR1[ind] -> r52 ; r32 -> ALU1.A
    r52 -> MUL0.TRIG_REMU ; IMM(4) -> ALU1.TRIG_ADD
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    NOP
    ALU1.RES -> r32 ; MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# RV32A (with Sv32 translation; LR=load perm, SC/AMO=store perm; PA in r48)
# =============================================================================
do_amo:
    RFR0[ind] -> r35
    RFR0[ind] -> r53
    IMM(0) -> LSU1.ADDR
    RFR1[ind] -> r52
    r52 -> LSU1.WDATA
    IMM(0x4C) -> LSU1.TRIG_ST_W
    r33 -> SHIFT0.A ; IMM(27) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r36
    r36 -> LSU1.WDATA
    IMM(0x40) -> LSU1.TRIG_ST_W
    r56 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU1.RES -> B0 ; ALU0.RES -> B1
    NB0? IMM(amo_pa) -> GCU0.TRIG_JUMP
    B1? IMM(amo_pa) -> GCU0.TRIG_JUMP
    # LR.W (funct5=2) checks load perm (0), SC/AMO checks store perm (1)
    r36 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    IMM(amo_pa) -> LSU1.WDATA
    IMM(0x50) -> LSU1.TRIG_ST_W
    B0? IMM(0) -> r63
    NB0? IMM(1) -> r63
    B0? IMM(xlate_rd_fast) -> GCU0.TRIG_JUMP
    IMM(xlate_wr_fast) -> GCU0.TRIG_JUMP
    NOP

amo_pa:
    IMM(0) -> LSU1.ADDR
    IMM(0x40) -> LSU1.TRIG_LD_W
    IMM(0x4C) -> LSU1.TRIG_LD_W
    NOP
    LSU1.RDATA -> r35                                   # funct5
    LSU1.RDATA -> r52                                   # rs2
    r53 -> r36                                          # physical addr
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(amo_lr) -> GCU0.TRIG_JUMP
    B1? IMM(amo_sc) -> GCU0.TRIG_JUMP
    NOP
    r36 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r51
    r51 -> r0[ind]
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r51 -> ALU0.A ; B0? r52 -> ALU0.TRIG_ADD
    B0? IMM(amo_wr) -> GCU0.TRIG_JUMP
    B1? r52 -> r53 ; B1? IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(8) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r51 -> ALU0.A ; B0? r52 -> ALU0.TRIG_XOR
    B0? IMM(amo_wr) -> GCU0.TRIG_JUMP
    B1? r51 -> ALU1.A ; B1? r52 -> ALU1.TRIG_OR
    B1? IMM(amo_wr_a1) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(12) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(16) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r51 -> ALU0.A ; B0? r52 -> ALU0.TRIG_AND
    B0? IMM(amo_wr) -> GCU0.TRIG_JUMP
    B1? IMM(amo_min) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(20) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(24) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(amo_max) -> GCU0.TRIG_JUMP
    B1? IMM(amo_minu) -> GCU0.TRIG_JUMP
    NOP
amo_maxu:
    r51 -> ALU0.A ; r52 -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0 ; B0? r52 -> r53
    NB0? r51 -> r53
    IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    NOP
amo_min:
    r51 -> ALU0.A ; r52 -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> B0 ; B0? r51 -> r53
    NB0? r52 -> r53
    IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    NOP
amo_max:
    r51 -> ALU0.A ; r52 -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> B0 ; B0? r52 -> r53
    NB0? r51 -> r53
    IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    NOP
amo_minu:
    r51 -> ALU0.A ; r52 -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0 ; B0? r51 -> r53
    NB0? r52 -> r53
    IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    NOP
amo_wr:
    ALU0.RES -> r53
    IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    NOP
amo_wr_a1:
    ALU1.RES -> r53
amo_wr_r53:
    r36 -> LSU0.ADDR ; r53 -> LSU0.WDATA ; IMM(0) -> LSU0.TRIG_ST_W
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP
amo_lr:
    r36 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W
    r36 -> r48
    IMM(1) -> r47
    LSU0.RDATA -> r0[ind]
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP
amo_sc:
    r47 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r36 -> ALU1.A ; r48 -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(amo_sc_fail) -> GCU0.TRIG_JUMP
    NB1? IMM(amo_sc_fail) -> GCU0.TRIG_JUMP
    NOP
    r36 -> LSU0.ADDR ; r52 -> LSU0.WDATA ; IMM(0) -> LSU0.TRIG_ST_W
    IMM(0) -> r47 ; IMM(0) -> r0[ind]
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP
amo_sc_fail:
    IMM(0) -> r47
    IMM(1) -> r0[ind]
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# FENCE / FENCE.I
# =============================================================================
do_fence:
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(step_next) -> GCU0.TRIG_JUMP
    IMM(0) -> LSU1.ADDR
    IMM(step_next) -> LSU1.WDATA
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(flush_icache_only) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# SYSTEM: ECALL (SBI in S-mode!), EBREAK, MRET, SRET, SFENCE.VMA, WFI, Zicsr
# =============================================================================
do_system:
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> r35
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(do_csr) -> GCU0.TRIG_JUMP
    NOP
    # Check SFENCE.VMA ((inst >> 25) == 0x09)
    r33 -> SHIFT0.A ; IMM(25) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x09) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(sys_sfence_vma) -> GCU0.TRIG_JUMP
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r38
    r38 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r38 -> ALU1.A ; IMM(0x102) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(sys_ecall) -> GCU0.TRIG_JUMP
    B1? IMM(sys_sret) -> GCU0.TRIG_JUMP
    r38 -> ALU0.A ; IMM(0x302) -> ALU0.TRIG_CMP_EQ
    r38 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(sys_mret) -> GCU0.TRIG_JUMP
    B1? IMM(sys_ebreak) -> GCU0.TRIG_JUMP
    # WFI -> advance PC
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP

sys_sfence_vma:
    r59 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(do_illegal) -> GCU0.TRIG_JUMP
    r33 -> SHIFT0.A ; IMM(0x14F) -> SHIFT0.TRIG_BEXT # rs1[19:15]
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(sfence_all) -> GCU0.TRIG_JUMP
    # Single-VA invalidation: clear L0 + matching ITLB/DTLB slot; clear icache only if ITLB hit
    RFR0[ind] -> SHIFT0.A
    IMM(12) -> SHIFT0.TRIG_SRL
    IMM(0) -> LSU1.ADDR ; IMM(0) -> LSU1.WDATA
    IMM(0x5C) -> LSU1.TRIG_ST_W
    IMM(0x64) -> LSU1.TRIG_ST_W
    IMM(0x6C) -> LSU1.TRIG_ST_W
    SHIFT0.RES -> ALU0.A ; IMM(0x80000000) -> ALU0.TRIG_OR
    ALU0.RES -> r51
    SHIFT0.RES -> ALU0.A ; IMM(0x3F) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x0400) -> ALU0.TRIG_ADD
    SHIFT0.RES -> ALU1.A ; IMM(0x0800) -> ALU1.TRIG_ADD
    ALU0.RES -> r52
    ALU1.RES -> r53
    r52 -> LSU1.ADDR ; IMM(0) -> LSU1.TRIG_LD_W
    r53 -> LSU1.ADDR ; IMM(0) -> LSU1.TRIG_LD_W
    NOP
    LSU1.RDATA -> ALU0.A ; r51 -> ALU0.TRIG_CMP_EQ
    LSU1.RDATA -> ALU1.A ; r51 -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? r52 -> LSU1.ADDR ; B0? IMM(0) -> LSU1.WDATA
    B0? IMM(0) -> LSU1.TRIG_ST_W
    B1? r53 -> LSU1.ADDR ; B1? IMM(0) -> LSU1.WDATA
    B1? IMM(0) -> LSU1.TRIG_ST_W
    NB0? IMM(step_next) -> GCU0.TRIG_JUMP
    IMM(0) -> LSU1.ADDR
    IMM(step_next) -> LSU1.WDATA
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(flush_icache_only) -> GCU0.TRIG_JUMP
    NOP
sfence_all:
    IMM(0) -> LSU1.ADDR
    IMM(step_next) -> LSU1.WDATA
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(flush_all) -> GCU0.TRIG_JUMP
    NOP

sys_ecall:
    # S-mode ECALL (priv == 1) -> Built-in SBI!
    r59 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(sbi_dispatch) -> GCU0.TRIG_JUMP
    r59 -> ALU0.A ; IMM(8) -> ALU0.TRIG_ADD # 8=U, 11=M
    ALU0.RES -> r43
    IMM(0) -> r44
    IMM(take_trap) -> GCU0.TRIG_JUMP
    NOP

sys_ebreak:
    IMM(3) -> r43
    r32 -> r44
    IMM(take_trap) -> GCU0.TRIG_JUMP
    NOP

sys_sret:
    r59 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(do_illegal) -> GCU0.TRIG_JUMP
    # priv_mode (r59) <= SPP = (mstatus >> 8) & 1
    r39 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU0.RES -> r59
    # SIE <= SPIE (bit 5 -> bit 1), SPIE <= 1 (bit 5), SPP <= 0 (bit 8)
    r39 -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x02) -> ALU0.TRIG_AND
    ALU0.RES -> r36
    r39 -> ALU0.A ; IMM(0xFFFFFEDD) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r36 -> ALU0.TRIG_OR
    ALU0.RES -> ALU0.A ; IMM(0x0020) -> ALU0.TRIG_OR
    ALU0.RES -> r39
    IMM(0) -> LSU1.ADDR # sepc
    IMM(0x18) -> LSU1.TRIG_LD_W
    NOP
    NOP
    LSU1.RDATA -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

sys_mret:
    r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(do_illegal) -> GCU0.TRIG_JUMP
    r39 -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(3) -> ALU0.TRIG_AND
    ALU0.RES -> r59
    r39 -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x08) -> ALU0.TRIG_AND
    ALU0.RES -> r36
    r39 -> ALU0.A ; IMM(0xFFFFE777) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r36 -> ALU0.TRIG_OR
    ALU0.RES -> ALU0.A ; IMM(0x0080) -> ALU0.TRIG_OR
    ALU0.RES -> r39
    r42 -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# BUILT-IN SBI (v0.1 Legacy 0x00..0x08 + v0.2 Base/TIME/SRST)
# Args: a7(r17)=EID, a6(r16)=FID, a0(r10), a1(r11)
# =============================================================================
sbi_dispatch:
    r17 -> ALU0.A ; IMM(0x01) -> ALU0.TRIG_CMP_EQ # putchar
    r17 -> ALU1.A ; IMM(0x00) -> ALU1.TRIG_CMP_EQ # set_timer
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(sbi_putchar) -> GCU0.TRIG_JUMP
    B1? IMM(sbi_set_timer) -> GCU0.TRIG_JUMP
    r17 -> ALU0.A ; IMM(0x02) -> ALU0.TRIG_CMP_EQ # getchar
    r17 -> ALU1.A ; IMM(0x08) -> ALU1.TRIG_CMP_EQ # shutdown
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(sbi_getchar) -> GCU0.TRIG_JUMP
    B1? IMM(sbi_shutdown) -> GCU0.TRIG_JUMP
    r17 -> ALU0.A ; IMM(0x03) -> ALU0.TRIG_CMP_EQ # clear_ipi
    r17 -> ALU1.A ; IMM(0x04) -> ALU1.TRIG_CMP_EQ # send_ipi
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(sbi_clear_ipi) -> GCU0.TRIG_JUMP
    B1? IMM(sbi_ok0) -> GCU0.TRIG_JUMP
    r17 -> ALU0.A ; IMM(0x05) -> ALU0.TRIG_CMP_EQ # remote_fence_i
    r17 -> ALU1.A ; IMM(0x06) -> ALU1.TRIG_CMP_EQ # remote_sfence_vma
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(sbi_fence_i) -> GCU0.TRIG_JUMP
    B1? IMM(sbi_sfence) -> GCU0.TRIG_JUMP
    r17 -> ALU0.A ; IMM(0x07) -> ALU0.TRIG_CMP_EQ # remote_sfence_vma_asid
    r17 -> ALU1.A ; IMM(0x10) -> ALU1.TRIG_CMP_EQ # Base extension
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(sbi_sfence) -> GCU0.TRIG_JUMP
    B1? IMM(sbi_base) -> GCU0.TRIG_JUMP
    r17 -> ALU0.A ; IMM(0x54494D45) -> ALU0.TRIG_CMP_EQ # TIME extension
    r17 -> ALU1.A ; IMM(0x53525354) -> ALU1.TRIG_CMP_EQ # SRST extension
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(sbi_set_timer) -> GCU0.TRIG_JUMP
    B1? IMM(sbi_srst) -> GCU0.TRIG_JUMP
    IMM(0xFFFFFFFE) -> r10                              # SBI_ERR_NOT_SUPPORTED
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP

sbi_putchar:
    IMM(0x10000000) -> LSU0.ADDR ; r10 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_B
    IMM(0) -> r10
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP
sbi_getchar:
    IMM(0x10000000) -> LSU0.ADDR
    IMM(5) -> LSU0.TRIG_LD_BU
    NOP
    NOP
    LSU0.RDATA -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(0xFFFFFFFF) -> r10
    B0? IMM(step_next) -> GCU0.TRIG_JUMP
    IMM(0) -> LSU0.TRIG_LD_BU
    NOP
    NOP
    LSU0.RDATA -> r10
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP
sbi_set_timer:
    r62 -> LSU0.ADDR ; r10 -> LSU0.WDATA
    IMM(0x4000) -> LSU0.TRIG_ST_W
    r11 -> LSU0.WDATA
    IMM(0x4004) -> LSU0.TRIG_ST_W
    r46 -> ALU0.A ; IMM(0xFFFFFFDF) -> ALU0.TRIG_AND # clear STIP (bit 5)
    ALU0.RES -> r46
    IMM(0) -> r10
    IMM(0) -> r11
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP
sbi_clear_ipi:
    r46 -> ALU0.A ; IMM(0xFFFFFFFD) -> ALU0.TRIG_AND # clear SSIP (bit 1)
    ALU0.RES -> r46
sbi_ok0:
    IMM(0) -> r10
    IMM(0) -> r11
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP
sbi_fence_i:
    IMM(0) -> r10 ; IMM(0) -> LSU1.ADDR
    IMM(step_next) -> LSU1.WDATA
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(flush_icache_only) -> GCU0.TRIG_JUMP
    NOP
sbi_sfence:
    IMM(0) -> r10 ; IMM(0) -> LSU1.ADDR
    IMM(step_next) -> LSU1.WDATA
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(flush_all) -> GCU0.TRIG_JUMP
    NOP
sbi_srst:
    r10 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    IMM(0x11100000) -> LSU0.ADDR
    B0? IMM(0x7777) -> LSU0.WDATA
    NB0? IMM(0x5555) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    HALT
sbi_shutdown:
    IMM(0x11100000) -> LSU0.ADDR
    IMM(0x5555) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    HALT
sbi_base:
    r10 -> r35 ; IMM(0) -> r10
    IMM(0) -> r11
    r16 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ # spec version 0.2
    r16 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ # impl id
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(0x00000002) -> r11
    B0? IMM(step_next) -> GCU0.TRIG_JUMP
    B1? IMM(0x4D41484F) -> r11
    B1? IMM(step_next) -> GCU0.TRIG_JUMP
    r16 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ # impl ver
    r16 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ # probe_ext
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(1) -> r11
    B0? IMM(step_next) -> GCU0.TRIG_JUMP
    NB1? IMM(step_next) -> GCU0.TRIG_JUMP
    # probe_ext(r35): return 1 for 0..8, 0x10, TIME, SRST
    r35 -> ALU0.A ; IMM(9) -> ALU0.TRIG_CMP_LTU
    r35 -> ALU1.A ; IMM(0x10) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(1) -> r11
    B0? IMM(step_next) -> GCU0.TRIG_JUMP
    B1? IMM(1) -> r11
    B1? IMM(step_next) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(0x54494D45) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(0x53525354) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(1) -> r11
    B1? IMM(1) -> r11
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# TRAPS (delegate to S-mode via medeleg/mideleg; preserve priv_mode/SPP/SPIE)
# =============================================================================
take_trap:
    IMM(0) -> r47
    # Interrupt bit? (r43 bit 31)
    r43 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> B0
    B0? IMM(take_trap_s) -> GCU0.TRIG_JUMP
    # Check priv_mode <= 1 && ((medeleg >> cause) & 1)
    r59 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(take_trap_m) -> GCU0.TRIG_JUMP
    IMM(0) -> LSU1.ADDR
    IMM(0x2C) -> LSU1.TRIG_LD_W   # medeleg
    NOP
    NOP
    LSU1.RDATA -> SHIFT0.A ; r43 -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(take_trap_s) -> GCU0.TRIG_JUMP
    IMM(take_trap_m) -> GCU0.TRIG_JUMP
    NOP

take_trap_s:
    IMM(0) -> r47 ; IMM(0) -> LSU1.ADDR
    r32 -> LSU1.WDATA # sepc
    IMM(0x18) -> LSU1.TRIG_ST_W
    r43 -> LSU1.WDATA # scause
    IMM(0x1C) -> LSU1.TRIG_ST_W
    r44 -> LSU1.WDATA # stval
    IMM(0x20) -> LSU1.TRIG_ST_W
    # SPP <= priv_mode & 1 (bit 8), SPIE <= SIE (bit 1 -> bit 5), SIE <= 0, priv <= 1
    r59 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL
    r39 -> SHIFT0.A ; IMM(1) -> r59
    SHIFT0.RES -> r35
    IMM(4) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x20) -> ALU0.TRIG_AND
    ALU0.RES -> r36
    r39 -> ALU0.A ; IMM(0xFFFFFEDD) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r36 -> ALU0.TRIG_OR
    ALU0.RES -> ALU0.A ; r35 -> ALU0.TRIG_OR
    ALU0.RES -> r39
    IMM(0x10) -> LSU1.TRIG_LD_W                      # stvec
    NOP
    NOP
    LSU1.RDATA -> ALU0.A ; IMM(0xFFFFFFFC) -> ALU0.TRIG_AND
    ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

take_trap_m:
    r32 -> r42
    IMM(0) -> r47
    r59 -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SLL
    IMM(3) -> r59
    SHIFT0.RES -> r35
    r39 -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x80) -> ALU0.TRIG_AND
    ALU0.RES -> r36
    r39 -> ALU0.A ; IMM(0xFFFFE777) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r36 -> ALU0.TRIG_OR
    ALU0.RES -> ALU0.A ; r35 -> ALU0.TRIG_OR
    ALU0.RES -> r39
    r40 -> ALU0.A ; IMM(0xFFFFFFFC) -> ALU0.TRIG_AND
    ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

do_illegal:
    IMM(2) -> r43
    r33 -> r44
    IMM(take_trap) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# Zicsr (M-mode + S-mode CSRs + counters + satp change flush)
# =============================================================================
do_csr:
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRL
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    SHIFT0.RES -> r52 ; ALU0.RES -> B0
    B0? RFR0[ind] -> r51
    NB0? r33 -> SHIFT0.A ; NB0? IMM(0x14F) -> SHIFT0.TRIG_BEXT
    NOP
    NB0? SHIFT0.RES -> r51

    # Save old satp / read CSR -> r53 (single IMM per bundle, LSU1.ADDR=0)
    IMM(0) -> r53 ; IMM(0) -> LSU1.ADDR
    r52 -> ALU0.A ; IMM(0x100) -> ALU0.TRIG_CMP_EQ # sstatus
    r52 -> ALU1.A ; IMM(0x104) -> ALU1.TRIG_CMP_EQ # sie
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r39 -> ALU0.A ; B0? IMM(0x000C0122) -> ALU0.TRIG_AND
    B1? r45 -> ALU1.A ; B1? IMM(0x00000222) -> ALU1.TRIG_AND
    B0? ALU0.RES -> r53
    B1? ALU1.RES -> r53
    r52 -> ALU0.A ; IMM(0x105) -> ALU0.TRIG_CMP_EQ # stvec
    r52 -> ALU1.A ; IMM(0x106) -> ALU1.TRIG_CMP_EQ # scounteren
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(0x10) -> LSU1.TRIG_LD_W
    B1? IMM(0x38) -> LSU1.TRIG_LD_W
    NOP
    NOP
    B0? LSU1.RDATA -> r53
    B1? LSU1.RDATA -> r53
    r52 -> ALU0.A ; IMM(0x140) -> ALU0.TRIG_CMP_EQ # sscratch
    r52 -> ALU1.A ; IMM(0x141) -> ALU1.TRIG_CMP_EQ # sepc
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(0x14) -> LSU1.TRIG_LD_W
    B1? IMM(0x18) -> LSU1.TRIG_LD_W
    NOP
    NOP
    B0? LSU1.RDATA -> r53
    B1? LSU1.RDATA -> r53
    r52 -> ALU0.A ; IMM(0x142) -> ALU0.TRIG_CMP_EQ # scause
    r52 -> ALU1.A ; IMM(0x143) -> ALU1.TRIG_CMP_EQ # stval
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(0x1C) -> LSU1.TRIG_LD_W
    B1? IMM(0x20) -> LSU1.TRIG_LD_W
    NOP
    NOP
    B0? LSU1.RDATA -> r53
    B1? LSU1.RDATA -> r53
    r52 -> ALU0.A ; IMM(0x144) -> ALU0.TRIG_CMP_EQ # sip
    r52 -> ALU1.A ; IMM(0x180) -> ALU1.TRIG_CMP_EQ # satp
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r46 -> ALU0.A ; B0? IMM(0x00000222) -> ALU0.TRIG_AND
    B0? ALU0.RES -> r53
    B1? r56 -> r53
    r52 -> ALU0.A ; IMM(0x300) -> ALU0.TRIG_CMP_EQ # mstatus
    r52 -> ALU1.A ; IMM(0x301) -> ALU1.TRIG_CMP_EQ # misa (RV32IMASU)
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r39 -> r53
    B1? IMM(0x40141101) -> r53
    r52 -> ALU0.A ; IMM(0x302) -> ALU0.TRIG_CMP_EQ # medeleg
    r52 -> ALU1.A ; IMM(0x303) -> ALU1.TRIG_CMP_EQ # mideleg
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(0x2C) -> LSU1.TRIG_LD_W
    B1? IMM(0x30) -> LSU1.TRIG_LD_W
    NOP
    NOP
    B0? LSU1.RDATA -> r53
    B1? LSU1.RDATA -> r53
    r52 -> ALU0.A ; IMM(0x304) -> ALU0.TRIG_CMP_EQ # mie
    r52 -> ALU1.A ; IMM(0x305) -> ALU1.TRIG_CMP_EQ # mtvec
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r45 -> r53
    B1? r40 -> r53
    r52 -> ALU0.A ; IMM(0x340) -> ALU0.TRIG_CMP_EQ # mscratch
    r52 -> ALU1.A ; IMM(0x341) -> ALU1.TRIG_CMP_EQ # mepc
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r41 -> r53
    B1? r42 -> r53
    r52 -> ALU0.A ; IMM(0x342) -> ALU0.TRIG_CMP_EQ # mcause
    r52 -> ALU1.A ; IMM(0x343) -> ALU1.TRIG_CMP_EQ # mtval
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r43 -> r53
    B1? r44 -> r53
    r52 -> ALU0.A ; IMM(0x344) -> ALU0.TRIG_CMP_EQ # mip
    r52 -> ALU1.A ; IMM(0xC00) -> ALU1.TRIG_CMP_EQ # cycle
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r46 -> r53
    B1? r54 -> r53
    r52 -> ALU0.A ; IMM(0xB00) -> ALU0.TRIG_CMP_EQ # mcycle
    r52 -> ALU1.A ; IMM(0xC02) -> ALU1.TRIG_CMP_EQ # instret
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r54 -> r53
    B1? r34 -> r53
    r52 -> ALU0.A ; IMM(0xB02) -> ALU0.TRIG_CMP_EQ # minstret
    r52 -> ALU1.A ; IMM(0xC01) -> ALU1.TRIG_CMP_EQ # time (from CLINT mtime_lo)
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r34 -> r53
    B1? r62 -> LSU0.ADDR ; B1? IMM(0xBFF8) -> LSU0.TRIG_LD_W
    NOP
    NOP
    B1? LSU0.RDATA -> r53
    r52 -> ALU0.A ; IMM(0xC81) -> ALU0.TRIG_CMP_EQ # timeh (from CLINT mtime_hi)
    r52 -> ALU1.A ; IMM(0xC80) -> ALU1.TRIG_CMP_EQ # cycleh
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r62 -> LSU0.ADDR ; B0? IMM(0xBFFC) -> LSU0.TRIG_LD_W
    B1? IMM(0x28) -> LSU1.TRIG_LD_W
    NOP
    NOP
    B0? LSU0.RDATA -> r53
    B1? LSU1.RDATA -> r53
    r52 -> ALU0.A ; IMM(0xC82) -> ALU0.TRIG_CMP_EQ # instreth
    ALU0.RES -> B0
    B0? IMM(0x24) -> LSU1.TRIG_LD_W
    NOP
    NOP
    B0? LSU1.RDATA -> r53

    # Compute new value in r36 (op = funct3 & 3: 1=RW, 2=RS, 3=RC)
    r35 -> ALU0.A ; IMM(3) -> ALU0.TRIG_AND
    ALU0.RES -> r35
    r35 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(2) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r51 -> r36
    B1? r53 -> ALU1.A ; B1? r51 -> ALU1.TRIG_OR
    B1? ALU1.RES -> r36
    r35 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? r51 -> ALU0.A ; B0? IMM(0xFFFFFFFF) -> ALU0.TRIG_XOR
    B0? ALU0.RES -> ALU0.A ; B0? r53 -> ALU0.TRIG_AND
    B0? ALU0.RES -> r36

    # Write old value to rd
    r53 -> r0[ind]

    # Skip CSR write if (op >= 2 && rs1_field == 0)
    r33 -> SHIFT0.A ; IMM(0x14F) -> SHIFT0.TRIG_BEXT
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0 ; SHIFT0.RES -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B0? IMM(csr_do_write) -> GCU0.TRIG_JUMP
    B1? IMM(step_next) -> GCU0.TRIG_JUMP
    NOP

csr_do_write:
    IMM(0) -> LSU1.ADDR
    # Store new value r36 into RW CSRs
    r52 -> ALU0.A ; IMM(0x100) -> ALU0.TRIG_CMP_EQ # sstatus
    r52 -> ALU1.A ; IMM(0x104) -> ALU1.TRIG_CMP_EQ # sie
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> ALU0.A ; B0? IMM(0x000C0122) -> ALU0.TRIG_AND
    B1? r36 -> ALU1.A ; B1? IMM(0x00000222) -> ALU1.TRIG_AND
    B0? ALU0.RES -> r55
    B0? r39 -> ALU0.A ; B0? IMM(0xFFF3FEDD) -> ALU0.TRIG_AND
    B0? ALU0.RES -> ALU0.A ; B0? r55 -> ALU0.TRIG_OR
    B0? ALU0.RES -> r39
    B1? ALU1.RES -> r55
    B1? r45 -> ALU1.A ; B1? IMM(0xFFFFFDDD) -> ALU1.TRIG_AND
    B1? ALU1.RES -> ALU1.A ; B1? r55 -> ALU1.TRIG_OR
    B1? ALU1.RES -> r45
    r52 -> ALU0.A ; IMM(0x105) -> ALU0.TRIG_CMP_EQ # stvec
    r52 -> ALU1.A ; IMM(0x106) -> ALU1.TRIG_CMP_EQ # scounteren
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> LSU1.WDATA
    B0? IMM(0x10) -> LSU1.TRIG_ST_W
    B1? r36 -> LSU1.WDATA
    B1? IMM(0x38) -> LSU1.TRIG_ST_W
    r52 -> ALU0.A ; IMM(0x140) -> ALU0.TRIG_CMP_EQ # sscratch
    r52 -> ALU1.A ; IMM(0x141) -> ALU1.TRIG_CMP_EQ # sepc
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> LSU1.WDATA
    B0? IMM(0x14) -> LSU1.TRIG_ST_W
    B1? r36 -> LSU1.WDATA
    B1? IMM(0x18) -> LSU1.TRIG_ST_W
    r52 -> ALU0.A ; IMM(0x142) -> ALU0.TRIG_CMP_EQ # scause
    r52 -> ALU1.A ; IMM(0x143) -> ALU1.TRIG_CMP_EQ # stval
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> LSU1.WDATA
    B0? IMM(0x1C) -> LSU1.TRIG_ST_W
    B1? r36 -> LSU1.WDATA
    B1? IMM(0x20) -> LSU1.TRIG_ST_W
    r52 -> ALU0.A ; IMM(0x144) -> ALU0.TRIG_CMP_EQ # sip (only SSIP[1] writable)
    ALU0.RES -> B0
    B0? r36 -> ALU0.A ; B0? IMM(2) -> ALU0.TRIG_AND
    B0? ALU0.RES -> r55
    B0? r46 -> ALU0.A ; B0? IMM(0xFFFFFFFD) -> ALU0.TRIG_AND
    B0? ALU0.RES -> ALU0.A ; B0? r55 -> ALU0.TRIG_OR
    B0? ALU0.RES -> r46
    r52 -> ALU0.A ; IMM(0x180) -> ALU0.TRIG_CMP_EQ # satp (flush TLB + icache on change!)
    ALU0.RES -> B0
    B0? IMM(csr_write_satp) -> GCU0.TRIG_JUMP
    r52 -> ALU0.A ; IMM(0x300) -> ALU0.TRIG_CMP_EQ
    r52 -> ALU1.A ; IMM(0x302) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> r39
    B1? r36 -> LSU1.WDATA
    B1? IMM(0x2C) -> LSU1.TRIG_ST_W
    r52 -> ALU0.A ; IMM(0x303) -> ALU0.TRIG_CMP_EQ
    r52 -> ALU1.A ; IMM(0x304) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> LSU1.WDATA
    B0? IMM(0x30) -> LSU1.TRIG_ST_W
    B1? r36 -> r45
    r52 -> ALU0.A ; IMM(0x305) -> ALU0.TRIG_CMP_EQ
    r52 -> ALU1.A ; IMM(0x340) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> r40
    B1? r36 -> r41
    r52 -> ALU0.A ; IMM(0x341) -> ALU0.TRIG_CMP_EQ
    r52 -> ALU1.A ; IMM(0x342) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> r42
    B1? r36 -> r43
    r52 -> ALU0.A ; IMM(0x343) -> ALU0.TRIG_CMP_EQ
    r52 -> ALU1.A ; IMM(0x344) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r36 -> r44
    B1? r36 -> r46
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP

csr_write_satp:
    r36 -> ALU1.A ; r56 -> ALU1.TRIG_CMP_EQ
    r36 -> r56
    ALU1.RES -> B1
    B1? IMM(step_next) -> GCU0.TRIG_JUMP
satp_flush:
    IMM(0) -> LSU1.ADDR
    IMM(step_next) -> LSU1.WDATA
    IMM(0x50) -> LSU1.TRIG_ST_W
    IMM(flush_all) -> GCU0.TRIG_JUMP
    NOP
