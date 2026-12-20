# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0.6 - Full RV32IMA+Zicsr Emulator (mini-rv32ima Linux Boot Contract)
# Tuned for G_ALU_LATENCY = 1. Runs on rtl/soc/mahoraga_linux_soc.vhd.
#
# Memory Map:
#   0x0000_0000..0x0000_03FF : Emulator scratch / optional boot overrides
#                              dmem[1] = DTB physical address (default 0x80400000)
#   0x0000_1000..0x0000_1FFF : 256-slot direct-mapped decoded cache (16B/slot):
#                              [+0]=tag_pc, [+4]=handler, [+8]=rf_ind, [+12]=imm
#   0x1000_0000              : 8250/16550 UART (THR/RBR, LSR)
#   0x1100_0000              : CLINT (0x4000 mtimecmp, 0xBFF8 mtime)
#   0x1110_0000              : Syscon (0x5555 poweroff, 0x7777 reboot)
#   0x8000_0000+             : Guest Physical RAM (boot PC = 0x8000_0000)
#
# Boot Handoff: x10(a0)=0, x11(a1)=DTB, guest_pc=0x8000_0000
# =============================================================================

start:
    # Hardwire r0 (guest x0) to 0 via CSR_RF_SINK (CSR 0x40 <- 0x03)
    IMM(0x40) -> GCU0.A
    IMM(0x03) -> GCU0.TRIG_CSR_WR

    # Zero guest registers r1..r31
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

    # Load optional DTB address from dmem[1] (offset 4); default 0x80400000
    IMM(0) -> LSU0.ADDR
    IMM(4) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r11
    r11 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(0x80400000) -> r11

    # Emulator state in RF_B (r32..r63):
    #   r32=guest_pc, r33=inst, r34=minstret_lo, r35=tmp/funct3, r36=tmp
    #   r37=rf_ind, r38=imm, r39=mstatus, r40=mtvec, r41=mscratch, r42=mepc
    #   r43=mcause, r44=mtval, r45=mie, r46=mip, r47=lr_valid, r48=lr_addr
    #   r49=PEXT mask (0x01FF8F80), r50=op_tbl, r51=rs1/leaf_imm, r52=rs2/csr
    #   r53=tmp, r54=mcycle_lo, r55=minstret_hi, r56=mcycle_hi, r57=slot_addr
    #   r58=handler_addr, r59=tmp, r60=0x1000, r61=0x0FF0, r62=CLINT, r63=tmp
    IMM(0x80000000) -> r32
    IMM(0) -> r34
    IMM(0x00001800) -> r39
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
    IMM(0) -> r56
    IMM(3) -> r59                   # guest priv_mode: 3=M-mode, 0=U-mode
    IMM(0x1000) -> r60
    IMM(0x0FF0) -> r61
    IMM(0x11000000) -> r62
    IMM(0) -> r63

    # Clear all 256 decoded cache tag slots at 0x1000..0x1FF0 (step 16)
    IMM(0) -> r35
    IMM(0) -> LSU0.WDATA
inv_init_loop:
    r35 -> ALU0.A ; r60 -> ALU0.TRIG_ADD
    ALU0.RES -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_ST_W
    r35 -> ALU0.A ; IMM(16) -> ALU0.TRIG_ADD
    ALU0.RES -> r35 ; ALU0.RES -> ALU0.A ; IMM(4096) -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    B0? IMM(inv_init_loop) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# MAIN DISPATCH LOOP (CLINT timer IRQ poll + 256-slot decoded cache lookup)
# =============================================================================
dispatch:
    # t0: compute slot_off, advance mcycle, test mstatus.MIE (bit 3) & mie.MTIE (bit 7)
    r32 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL      # slot_off (ready t2)
    r39 -> ALU0.A ; IMM(0x08) -> ALU0.TRIG_AND
    ALU0.RES -> r35
    r45 -> ALU1.A ; IMM(0x80) -> ALU1.TRIG_AND
    ALU1.RES -> r36 ; SHIFT0.RES -> ALU0.A ; r61 -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r60 -> ALU0.TRIG_ADD        # slot_addr = 0x1000 + off
    ALU0.RES -> r57 ; r54 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    ALU0.RES -> r54 ; ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0 ; r34 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    B0? r56 -> ALU0.A ; B0? IMM(1) -> ALU0.TRIG_ADD
    B0? ALU0.RES -> r56
    ALU1.RES -> r34 ; ALU1.RES -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B1? r55 -> ALU1.A ; B1? IMM(1) -> ALU1.TRIG_ADD
    B1? ALU1.RES -> r55

    # Skip CLINT poll unless MIE!=0 && MTIE!=0 && (mcycle & 0x0F)==0
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r36 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    r54 -> ALU0.A ; IMM(0x0F) -> ALU0.TRIG_AND
    B1? IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    NOP

poll_clint:
    # Read CLINT mtime_lo/hi (0xBFF8/BFFC) & mtimecmp_lo/hi (0x4000/4004) via LSU0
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
    # Unsigned 64-bit compare: (r52:r51) >= (r36:r53)
    r52 -> ALU0.A ; r36 -> ALU0.TRIG_CMP_GTU
    r52 -> ALU1.A ; r36 -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? IMM(fire_timer_irq) -> GCU0.TRIG_JUMP
    r51 -> ALU0.A ; r53 -> ALU0.TRIG_CMP_LTU
    NB1? IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    ALU0.RES -> B0
    NB0? IMM(fire_timer_irq) -> GCU0.TRIG_JUMP
    NOP
    IMM(dispatch_fetch) -> GCU0.TRIG_JUMP
    NOP

fire_timer_irq:
    r46 -> ALU0.A ; IMM(0x80) -> ALU0.TRIG_OR
    ALU0.RES -> r46
    IMM(0x80000007) -> r43
    IMM(0) -> r44
    IMM(take_trap) -> GCU0.TRIG_JUMP
    NOP

dispatch_fetch:
    # 256-slot cache lookup at r57: [+0]=tag_pc, [+4]=handler, [+8]=rf_ind, [+12]=imm
    r57 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W       # t0: tag (ready t3)
    r57 -> LSU1.ADDR ; IMM(4) -> LSU1.TRIG_LD_W       # t1: handler (ready t4)
    r57 -> LSU0.ADDR ; IMM(8) -> LSU0.TRIG_LD_W       # t2: rf_ind (ready t5)
    r32 -> ALU0.A ; LSU0.RDATA -> ALU0.TRIG_CMP_EQ ; IMM(12) -> LSU1.TRIG_LD_W  # t3: cmp (t4), imm (t6)
    ALU0.RES -> B0 ; LSU1.RDATA -> r58                # t4: B0=hit, r58=handler
    B0? LSU0.RDATA -> RF_IND ; NB0? IMM(cold_decode) -> GCU0.TRIG_JUMP   # t5: miss jumps, hit sets RF_IND
    B0? LSU1.RDATA -> r51 ; B0? r58 -> GCU0.TRIG_JUMP                   # t6: hit loads imm & jumps!
    NOP

# =============================================================================
# COLD DECODE (fetch guest inst from RAM, extract RF_IND, jump via op_tbl)
# =============================================================================
cold_decode:
    r32 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W
    IMM(4) -> GCU0.A
    r50 -> GCU0.TRIG_TBL_BASE
    LSU0.RDATA -> r33
    r33 -> SHIFT0.A ; r49 -> SHIFT0.TRIG_PEXT
    NOP
    NOP
    SHIFT0.RES -> r37
    r33 -> SHIFT0.A ; IMM(0x142) -> SHIFT0.TRIG_BEXT  # opcode[6:2]
    r37 -> RF_IND
    SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP

# Commit decoded slot: r58=handler, r37=rf_ind, r38=imm -> slot[r57], jump r58
cache_commit:
    r32 -> LSU0.WDATA ; r57 -> LSU0.ADDR ; r57 -> LSU1.ADDR
    IMM(0) -> LSU0.TRIG_ST_W ; r58 -> LSU1.WDATA
    IMM(4) -> LSU1.TRIG_ST_W ; r37 -> LSU0.WDATA
    IMM(8) -> LSU0.TRIG_ST_W ; r38 -> LSU1.WDATA
    IMM(12) -> LSU1.TRIG_ST_W ; r37 -> RF_IND
    r38 -> r51 ; r58 -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# OPCODE JUMP TABLE (32 entries x 16B)
# =============================================================================
op_tbl:
    IMM(do_load)    -> GCU0.TRIG_JUMP    # 00: LOAD (0x03)
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 01
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 02
    IMM(do_fence)   -> GCU0.TRIG_JUMP    # 03: FENCE / FENCE.I (0x0F)
    IMM(do_op_imm)  -> GCU0.TRIG_JUMP    # 04: OP-IMM (0x13)
    IMM(do_auipc)   -> GCU0.TRIG_JUMP    # 05: AUIPC (0x17)
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 06
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 07
    IMM(do_store)   -> GCU0.TRIG_JUMP    # 08: STORE (0x23)
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 09
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 10
    IMM(do_amo)     -> GCU0.TRIG_JUMP    # 11: AMO / RV32A (0x2F)
    IMM(do_op)      -> GCU0.TRIG_JUMP    # 12: OP / RV32M (0x33)
    IMM(do_lui)     -> GCU0.TRIG_JUMP    # 13: LUI (0x37)
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 14
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 15
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 16
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 17
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 18
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 19
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 20
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 21
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 22
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 23
    IMM(do_branch)  -> GCU0.TRIG_JUMP    # 24: BRANCH (0x63)
    IMM(do_jalr)    -> GCU0.TRIG_JUMP    # 25: JALR (0x67)
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 26
    IMM(do_jal)     -> GCU0.TRIG_JUMP    # 27: JAL (0x6F)
    IMM(do_system)  -> GCU0.TRIG_JUMP    # 28: SYSTEM (0x73)
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 29
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 30
    IMM(do_illegal) -> GCU0.TRIG_JUMP    # 31

step_next:
    r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# LUI / AUIPC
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

# =============================================================================
# JAL / JALR
# =============================================================================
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

# =============================================================================
# BRANCH
# =============================================================================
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
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_beq) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_bne) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(5) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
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
    B0? r51 -> r32 ; NB0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bne:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_EQ ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    NB0? r51 -> r32 ; B0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_blt:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTS ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    B0? r51 -> r32 ; NB0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bge:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTS ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    NB0? r51 -> r32 ; B0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bltu:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTU ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    B0? r51 -> r32 ; NB0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bgeu:
    RFR0[ind] -> ALU1.A ; RFR1[ind] -> ALU1.TRIG_CMP_LTU ; r32 -> ALU0.A
    ALU1.RES -> B0 ; IMM(4) -> ALU0.TRIG_ADD
    NB0? r51 -> r32 ; B0? ALU0.RES -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# LOAD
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
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_lb) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_lh) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(4) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_lw) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_lbu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    IMM(h_lhu) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

h_lb:
    RFR0[ind] -> LSU0.ADDR ; r51 -> LSU0.TRIG_LD_B
    r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_lh:
    RFR0[ind] -> LSU0.ADDR ; r51 -> LSU0.TRIG_LD_H
    r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_lw:
    RFR0[ind] -> LSU0.ADDR ; r51 -> LSU0.TRIG_LD_W
    r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_lbu:
    RFR0[ind] -> LSU0.ADDR ; r51 -> LSU0.TRIG_LD_BU
    r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_lhu:
    RFR0[ind] -> LSU0.ADDR ; r51 -> LSU0.TRIG_LD_HU
    r32 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# STORE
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
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_sb) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_sh) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    IMM(h_sw) -> r58
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

h_sb:
    RFR0[ind] -> LSU0.ADDR ; RFR1[ind] -> LSU0.WDATA ; r32 -> ALU0.A
    r51 -> LSU0.TRIG_ST_B ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sh:
    RFR0[ind] -> LSU0.ADDR ; RFR1[ind] -> LSU0.WDATA ; r32 -> ALU0.A
    r51 -> LSU0.TRIG_ST_H ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sw:
    RFR0[ind] -> LSU0.ADDR ; RFR1[ind] -> LSU0.WDATA ; r32 -> ALU0.A
    r51 -> LSU0.TRIG_ST_W ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r32 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# OP-IMM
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
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_addi) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_slli) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_slti) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_sltiu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(6) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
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

# =============================================================================
# OP / RV32M
# =============================================================================
do_op:
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    r33 -> ALU0.A ; IMM(0x02000000) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    SHIFT0.RES -> r35
    ALU0.RES -> B0
    IMM(0) -> r38
    NB0? IMM(do_muldiv) -> GCU0.TRIG_JUMP
    NOP

    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B1? IMM(h_sll) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B0? IMM(do_op_addsub) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_slt) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_sltu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(6) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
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
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_mul) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_mulh) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(h_mulhsu) -> r58
    B0? IMM(cache_commit) -> GCU0.TRIG_JUMP
    B1? IMM(h_mulhu) -> r58
    B1? IMM(cache_commit) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(5) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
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
# RV32A (LR.W / SC.W / all 9 AMO*.W)
# =============================================================================
do_amo:
    RFR0[ind] -> r36
    RFR1[ind] -> r52
    r33 -> SHIFT0.A ; IMM(27) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r35
    r35 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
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
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? r51 -> ALU0.A ; B0? r52 -> ALU0.TRIG_ADD
    B0? IMM(amo_wr) -> GCU0.TRIG_JUMP
    B1? r52 -> r53
    B1? IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(8) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? r51 -> ALU0.A ; B0? r52 -> ALU0.TRIG_XOR
    B0? IMM(amo_wr) -> GCU0.TRIG_JUMP
    B1? r51 -> ALU1.A ; B1? r52 -> ALU1.TRIG_OR
    B1? IMM(amo_wr_a1) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(12) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(16) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? r51 -> ALU0.A ; B0? r52 -> ALU0.TRIG_AND
    B0? IMM(amo_wr) -> GCU0.TRIG_JUMP
    B1? IMM(amo_min) -> GCU0.TRIG_JUMP
    r35 -> ALU0.A ; IMM(20) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(24) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(amo_max) -> GCU0.TRIG_JUMP
    B1? IMM(amo_minu) -> GCU0.TRIG_JUMP
    NOP
amo_maxu:
    r51 -> ALU0.A ; r52 -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    B0? r52 -> r53
    NB0? r51 -> r53
    IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    NOP
amo_min:
    r51 -> ALU0.A ; r52 -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> B0
    B0? r51 -> r53
    NB0? r52 -> r53
    IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    NOP
amo_max:
    r51 -> ALU0.A ; r52 -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> B0
    B0? r52 -> r53
    NB0? r51 -> r53
    IMM(amo_wr_r53) -> GCU0.TRIG_JUMP
    NOP
amo_minu:
    r51 -> ALU0.A ; r52 -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    B0? r51 -> r53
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
    ALU0.RES -> B0
    ALU1.RES -> B1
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
# FENCE / FENCE.I (FENCE.I invalidates all 256 decoded cache slots)
# =============================================================================
do_fence:
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(step_next) -> GCU0.TRIG_JUMP
    IMM(0) -> r35 ; IMM(0) -> LSU0.WDATA
fence_i_loop:
    r35 -> ALU0.A ; r60 -> ALU0.TRIG_ADD
    ALU0.RES -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_ST_W
    r35 -> ALU0.A ; IMM(16) -> ALU0.TRIG_ADD
    ALU0.RES -> r35 ; ALU0.RES -> ALU0.A ; IMM(4096) -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    B0? IMM(fence_i_loop) -> GCU0.TRIG_JUMP
    NOP
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# SYSTEM: ECALL / EBREAK / MRET / WFI / CSRRW / CSRRS / CSRRC (+ I variants)
# =============================================================================
do_system:
    r33 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> r35
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? IMM(do_csr) -> GCU0.TRIG_JUMP
    NOP
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r38
    r38 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r38 -> ALU1.A ; IMM(0x302) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? IMM(sys_ecall) -> GCU0.TRIG_JUMP
    B1? IMM(sys_mret) -> GCU0.TRIG_JUMP
    r38 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? IMM(sys_ebreak) -> GCU0.TRIG_JUMP
    # WFI / SFENCE.VMA -> advance PC
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP

sys_ecall:
    r59 -> ALU0.A ; IMM(8) -> ALU0.TRIG_ADD             # 8=U-mode ECALL, 11=M-mode ECALL
    ALU0.RES -> r43
    IMM(0) -> r44
    IMM(take_trap) -> GCU0.TRIG_JUMP
    NOP
sys_ebreak:
    IMM(3) -> r43
    r32 -> r44
    IMM(take_trap) -> GCU0.TRIG_JUMP
    NOP
sys_mret:
    # priv_mode (r59) <= MPP = (mstatus >> 11) & 3
    r39 -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(3) -> ALU0.TRIG_AND
    ALU0.RES -> r59
    # Restore MIE <= MPIE, MPIE <= 1, MPP <= 0 (U-mode)
    r39 -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x08) -> ALU0.TRIG_AND
    ALU0.RES -> r36
    r39 -> ALU0.A ; IMM(0xFFFFE777) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r36 -> ALU0.TRIG_OR
    ALU0.RES -> ALU0.A ; IMM(0x0080) -> ALU0.TRIG_OR
    ALU0.RES -> r39
    r46 -> ALU0.A ; IMM(0xFFFFFF7F) -> ALU0.TRIG_AND
    ALU0.RES -> r46
    r42 -> r32
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
take_trap:
    r32 -> r42
    IMM(0) -> r47
    # Save old priv_mode (r59) into MPP [12:11], switch priv_mode <= 3 (M-mode)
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
# Zicsr: CSRRW / CSRRS / CSRRC (+ I variants)
# =============================================================================
do_csr:
    r33 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRL
    r35 -> ALU0.A ; IMM(4) -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    SHIFT0.RES -> r52
    ALU0.RES -> B0
    B0? RFR0[ind] -> r51
    NB0? r33 -> SHIFT0.A ; NB0? IMM(0x14F) -> SHIFT0.TRIG_BEXT
    NOP
    NB0? SHIFT0.RES -> r51

    # Read CSR -> r53
    IMM(0) -> r53
    r52 -> ALU0.A ; IMM(0x300) -> ALU0.TRIG_CMP_EQ      # mstatus
    ALU0.RES -> B0
    B0? r39 -> r53
    r52 -> ALU1.A ; IMM(0x301) -> ALU1.TRIG_CMP_EQ      # misa (RV32IMA)
    ALU1.RES -> B1
    B1? IMM(0x40001101) -> r53
    r52 -> ALU0.A ; IMM(0x304) -> ALU0.TRIG_CMP_EQ      # mie
    ALU0.RES -> B0
    B0? r45 -> r53
    r52 -> ALU1.A ; IMM(0x305) -> ALU1.TRIG_CMP_EQ      # mtvec
    ALU1.RES -> B1
    B1? r40 -> r53
    r52 -> ALU0.A ; IMM(0x340) -> ALU0.TRIG_CMP_EQ      # mscratch
    ALU0.RES -> B0
    B0? r41 -> r53
    r52 -> ALU1.A ; IMM(0x341) -> ALU1.TRIG_CMP_EQ      # mepc
    ALU1.RES -> B1
    B1? r42 -> r53
    r52 -> ALU0.A ; IMM(0x342) -> ALU0.TRIG_CMP_EQ      # mcause
    ALU0.RES -> B0
    B0? r43 -> r53
    r52 -> ALU1.A ; IMM(0x343) -> ALU1.TRIG_CMP_EQ      # mtval
    ALU1.RES -> B1
    B1? r44 -> r53
    r52 -> ALU0.A ; IMM(0x344) -> ALU0.TRIG_CMP_EQ      # mip
    ALU0.RES -> B0
    B0? r46 -> r53
    r52 -> ALU1.A ; IMM(0xC00) -> ALU1.TRIG_CMP_EQ      # cycle
    ALU1.RES -> B1
    B1? r54 -> r53
    r52 -> ALU0.A ; IMM(0xB00) -> ALU0.TRIG_CMP_EQ      # mcycle
    ALU0.RES -> B0
    B0? r54 -> r53
    r52 -> ALU1.A ; IMM(0xC01) -> ALU1.TRIG_CMP_EQ      # time
    ALU1.RES -> B1
    B1? r54 -> r53
    r52 -> ALU0.A ; IMM(0xC02) -> ALU0.TRIG_CMP_EQ      # instret
    ALU0.RES -> B0
    B0? r34 -> r53
    r52 -> ALU1.A ; IMM(0xB02) -> ALU1.TRIG_CMP_EQ      # minstret
    ALU1.RES -> B1
    B1? r34 -> r53
    r52 -> ALU0.A ; IMM(0xC80) -> ALU0.TRIG_CMP_EQ      # cycleh
    ALU0.RES -> B0
    B0? r56 -> r53
    r52 -> ALU1.A ; IMM(0xB80) -> ALU1.TRIG_CMP_EQ      # mcycleh
    ALU1.RES -> B1
    B1? r56 -> r53
    r52 -> ALU0.A ; IMM(0xC81) -> ALU0.TRIG_CMP_EQ      # timeh
    ALU0.RES -> B0
    B0? r56 -> r53
    r52 -> ALU1.A ; IMM(0xC82) -> ALU1.TRIG_CMP_EQ      # instreth
    ALU1.RES -> B1
    B1? r55 -> r53
    r52 -> ALU0.A ; IMM(0xB82) -> ALU0.TRIG_CMP_EQ      # minstreth
    ALU0.RES -> B0
    B0? r55 -> r53

    # Compute new value in r36 (op = funct3 & 3: 1=RW, 2=RS, 3=RC)
    r35 -> ALU0.A ; IMM(3) -> ALU0.TRIG_AND
    ALU0.RES -> r35
    r35 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    r35 -> ALU1.A ; IMM(2) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> B0
    ALU1.RES -> B1
    B0? r51 -> r36
    B1? r53 -> ALU1.A ; B1? r51 -> ALU1.TRIG_OR
    B1? ALU1.RES -> r36
    r35 -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? r51 -> ALU0.A
    B0? IMM(0xFFFFFFFF) -> ALU0.TRIG_XOR
    B0? ALU0.RES -> ALU0.A ; B0? r53 -> ALU0.TRIG_AND
    B0? ALU0.RES -> r36

    # Write old CSR value to rd
    r53 -> r0[ind]

    # Store new value r36 into selected RW CSR
    r52 -> ALU0.A ; IMM(0x300) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? r36 -> r39
    r52 -> ALU1.A ; IMM(0x304) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B1? r36 -> r45
    r52 -> ALU0.A ; IMM(0x305) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? r36 -> r40
    r52 -> ALU1.A ; IMM(0x340) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B1? r36 -> r41
    r52 -> ALU0.A ; IMM(0x341) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? r36 -> r42
    r52 -> ALU1.A ; IMM(0x342) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B1? r36 -> r43
    r52 -> ALU0.A ; IMM(0x343) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? r36 -> r44
    r52 -> ALU1.A ; IMM(0x344) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B1? r36 -> r46
    IMM(step_next) -> GCU0.TRIG_JUMP
    NOP
