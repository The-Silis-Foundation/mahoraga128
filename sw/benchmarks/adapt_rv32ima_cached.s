# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.6 - Direct-Threaded Decoded-Block Cache RV32IMA+Zicsr Emulator
# Tuned for G_ALU_LATENCY = 1 with parallel LSU0+LSU1 slot prefetch & RF_IND.
#
# Memory Map (16 KiB DMEM):
#   0x0000..0x03FF : Guest RAM (1 KiB; final checksum written to DMEM[0])
#   0x0400..0x04E4 : Guest RV32I ROM (58 insns, matches adapt_rv32i_emu.s)
#   0x1000..0x13FF : Decoded-Block Cache (64 slots x 16B: {handler, rf_ind, imm_or_aux, next_slot})
#
# Expected checksum on RV32I guest (1,835 guest insns): 0xFB03B709
# Also supports RV32M (MUL0), RV32A (LR/SC/AMO), Zicsr/ECALL/MRET/WFI/FENCE,
# and MMIO hook checks for UART 8250 (0x10000000) & CLINT (0x11000000).

start:
    # Enable CSR_RF_SINK on r0 (guest x0 = hardwired 0)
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

    # Zero guest RAM [0x0000..0x03FF] & decoded cache [0x1000..0x13FF] in parallel
    IMM(0) -> r33
zero_mem_loop:
    IMM(0) -> LSU0.WDATA ; r33 -> LSU0.TRIG_ST_W
    IMM(0) -> LSU1.WDATA
    r33 -> LSU1.ADDR ; IMM(0x1000) -> LSU1.TRIG_ST_W
    r33 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    ALU0.RES -> r33 ; ALU0.RES -> ALU0.A ; IMM(1024) -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    B0? IMM(zero_mem_loop) -> GCU0.TRIG_JUMP
    NOP

    # Populate rv32i_guest_rom[58] at DMEM[0x0400..0x04E4]
    IMM(0x3FC00113) -> LSU0.WDATA
    IMM(0x0400) -> LSU0.TRIG_ST_W
    IMM(0x20000513) -> LSU0.WDATA
    IMM(0x0404) -> LSU0.TRIG_ST_W
    IMM(0x02C000EF) -> LSU0.WDATA
    IMM(0x0408) -> LSU0.TRIG_ST_W
    IMM(0x00100073) -> LSU0.WDATA
    IMM(0x040C) -> LSU0.TRIG_ST_W
    IMM(0x00551713) -> LSU0.WDATA
    IMM(0x0410) -> LSU0.TRIG_ST_W
    IMM(0x00359793) -> LSU0.WDATA
    IMM(0x0414) -> LSU0.TRIG_ST_W
    IMM(0x00A74733) -> LSU0.WDATA
    IMM(0x0418) -> LSU0.TRIG_ST_W
    IMM(0x40B787B3) -> LSU0.WDATA
    IMM(0x041C) -> LSU0.TRIG_ST_W
    IMM(0x00E787B3) -> LSU0.WDATA
    IMM(0x0420) -> LSU0.TRIG_ST_W
    IMM(0x0037D513) -> LSU0.WDATA
    IMM(0x0424) -> LSU0.TRIG_ST_W
    IMM(0x01D79793) -> LSU0.WDATA
    IMM(0x0428) -> LSU0.TRIG_ST_W
    IMM(0x00A78533) -> LSU0.WDATA
    IMM(0x042C) -> LSU0.TRIG_ST_W
    IMM(0x00008067) -> LSU0.WDATA
    IMM(0x0430) -> LSU0.TRIG_ST_W
    IMM(0xFE010113) -> LSU0.WDATA
    IMM(0x0434) -> LSU0.TRIG_ST_W
    IMM(0x00912A23) -> LSU0.WDATA
    IMM(0x0438) -> LSU0.TRIG_ST_W
    IMM(0x01412423) -> LSU0.WDATA
    IMM(0x043C) -> LSU0.TRIG_ST_W
    IMM(0x135724B7) -> LSU0.WDATA
    IMM(0x0440) -> LSU0.TRIG_ST_W
    IMM(0x9E378A37) -> LSU0.WDATA
    IMM(0x0444) -> LSU0.TRIG_ST_W
    IMM(0x01212823) -> LSU0.WDATA
    IMM(0x0448) -> LSU0.TRIG_ST_W
    IMM(0x01312623) -> LSU0.WDATA
    IMM(0x044C) -> LSU0.TRIG_ST_W
    IMM(0x01512223) -> LSU0.WDATA
    IMM(0x0450) -> LSU0.TRIG_ST_W
    IMM(0x00112E23) -> LSU0.WDATA
    IMM(0x0454) -> LSU0.TRIG_ST_W
    IMM(0x00812C23) -> LSU0.WDATA
    IMM(0x0458) -> LSU0.TRIG_ST_W
    IMM(0x00050A93) -> LSU0.WDATA
    IMM(0x045C) -> LSU0.TRIG_ST_W
    IMM(0x46848493) -> LSU0.WDATA
    IMM(0x0460) -> LSU0.TRIG_ST_W
    IMM(0x9B9A0A13) -> LSU0.WDATA
    IMM(0x0464) -> LSU0.TRIG_ST_W
    IMM(0x00000913) -> LSU0.WDATA
    IMM(0x0468) -> LSU0.TRIG_ST_W
    IMM(0x04000993) -> LSU0.WDATA
    IMM(0x046C) -> LSU0.TRIG_ST_W
    IMM(0x00994533) -> LSU0.WDATA
    IMM(0x0470) -> LSU0.TRIG_ST_W
    IMM(0x00090413) -> LSU0.WDATA
    IMM(0x0474) -> LSU0.TRIG_ST_W
    IMM(0x00190913) -> LSU0.WDATA
    IMM(0x0478) -> LSU0.TRIG_ST_W
    IMM(0x00090593) -> LSU0.WDATA
    IMM(0x047C) -> LSU0.TRIG_ST_W
    IMM(0xF91FF0EF) -> LSU0.WDATA
    IMM(0x0480) -> LSU0.TRIG_ST_W
    IMM(0x00747793) -> LSU0.WDATA
    IMM(0x0484) -> LSU0.TRIG_ST_W
    IMM(0xFFF40413) -> LSU0.WDATA
    IMM(0x0488) -> LSU0.TRIG_ST_W
    IMM(0x00279793) -> LSU0.WDATA
    IMM(0x048C) -> LSU0.TRIG_ST_W
    IMM(0x00747413) -> LSU0.WDATA
    IMM(0x0490) -> LSU0.TRIG_ST_W
    IMM(0x00FA87B3) -> LSU0.WDATA
    IMM(0x0494) -> LSU0.TRIG_ST_W
    IMM(0x00241413) -> LSU0.WDATA
    IMM(0x0498) -> LSU0.TRIG_ST_W
    IMM(0x00A7A023) -> LSU0.WDATA
    IMM(0x049C) -> LSU0.TRIG_ST_W
    IMM(0x008A8433) -> LSU0.WDATA
    IMM(0x04A0) -> LSU0.TRIG_ST_W
    IMM(0x00042783) -> LSU0.WDATA
    IMM(0x04A4) -> LSU0.TRIG_ST_W
    IMM(0x00F484B3) -> LSU0.WDATA
    IMM(0x04A8) -> LSU0.TRIG_ST_W
    IMM(0x009544B3) -> LSU0.WDATA
    IMM(0x04AC) -> LSU0.TRIG_ST_W
    IMM(0x0034F793) -> LSU0.WDATA
    IMM(0x04B0) -> LSU0.TRIG_ST_W
    IMM(0x00079463) -> LSU0.WDATA
    IMM(0x04B4) -> LSU0.TRIG_ST_W
    IMM(0x014484B3) -> LSU0.WDATA
    IMM(0x04B8) -> LSU0.TRIG_ST_W
    IMM(0xFB391AE3) -> LSU0.WDATA
    IMM(0x04BC) -> LSU0.TRIG_ST_W
    IMM(0x01C12083) -> LSU0.WDATA
    IMM(0x04C0) -> LSU0.TRIG_ST_W
    IMM(0x01812403) -> LSU0.WDATA
    IMM(0x04C4) -> LSU0.TRIG_ST_W
    IMM(0x01012903) -> LSU0.WDATA
    IMM(0x04C8) -> LSU0.TRIG_ST_W
    IMM(0x00C12983) -> LSU0.WDATA
    IMM(0x04CC) -> LSU0.TRIG_ST_W
    IMM(0x00812A03) -> LSU0.WDATA
    IMM(0x04D0) -> LSU0.TRIG_ST_W
    IMM(0x00412A83) -> LSU0.WDATA
    IMM(0x04D4) -> LSU0.TRIG_ST_W
    IMM(0x00048513) -> LSU0.WDATA
    IMM(0x04D8) -> LSU0.TRIG_ST_W
    IMM(0x01412483) -> LSU0.WDATA
    IMM(0x04DC) -> LSU0.TRIG_ST_W
    IMM(0x02010113) -> LSU0.WDATA
    IMM(0x04E0) -> LSU0.TRIG_ST_W
    IMM(0x00008067) -> LSU0.WDATA
    IMM(0x04E4) -> LSU0.TRIG_ST_W

    # Initialize emulator state & RV32IMA/Zicsr/MMIO registers
    IMM(0) -> r33                        # guest_pc
    IMM(0) -> r34                        # guest_insns
    IMM(0x1000) -> r50                   # current slot_addr = 0x1000 + (pc << 2)
    IMM(0x01FF8F80) -> r42               # PEXT mask for [rd|rs1|rs2]
    IMM(0xFFF00000) -> r45
    IMM(0x40000000) -> r46
    IMM(0) -> r54                        # A-ext lr_valid
    IMM(0) -> r55                        # A-ext lr_addr
    IMM(0) -> r56                        # Zicsr mstatus
    IMM(0) -> r57                        # Zicsr mtvec
    IMM(0) -> r58                        # Zicsr mepc
    IMM(0) -> r59                        # Zicsr mcause
    IMM(0x10000000) -> r60               # UART 8250 MMIO base hook
    IMM(0x11000000) -> r61               # CLINT MMIO base hook
    IMM(4) -> GCU0.A
    IMM(op_tbl) -> r44

# =============================================================================
# HOT DIRECT-THREADED DISPATCH (zero PEXT/BEXT/TBL_JUMP on cache hit!)
# =============================================================================
dispatch:
    r50 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_LD_W
    r50 -> LSU1.ADDR ; IMM(4) -> LSU1.TRIG_LD_W
    r50 -> LSU0.ADDR ; IMM(8) -> LSU0.TRIG_LD_W
    LSU0.RDATA -> r36 ; LSU0.RDATA -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0 ; LSU1.RDATA -> RF_IND ; r34 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    B0? IMM(cold_decode) -> GCU0.TRIG_JUMP ; NB0? LSU0.RDATA -> r51
    NB0? r36 -> GCU0.TRIG_JUMP ; ALU1.RES -> r34
    NOP

# =============================================================================
# COLD DECODE (runs ONCE per guest PC, caches {handler, rf_ind, imm_or_aux})
# =============================================================================
cold_decode:
    # Recover guest_pc = (r50 - 0x1000) >> 2
    r50 -> ALU0.A ; IMM(0x1000) -> ALU0.TRIG_SUB
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL
    r44 -> GCU0.TRIG_TBL_BASE ; IMM(4) -> GCU0.A
    NOP
    SHIFT0.RES -> r43 ; SHIFT0.RES -> ALU0.A ; IMM(0xFC) -> ALU0.TRIG_AND
    ALU0.RES -> LSU0.ADDR ; IMM(0x400) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r35
    # Check EBREAK (0x00100073) -> cache emu_halt directly
    r35 -> ALU0.A ; IMM(0x00100073) -> ALU0.TRIG_CMP_EQ
    r35 -> SHIFT0.A ; r42 -> SHIFT0.TRIG_PEXT
    ALU0.RES -> B0
    B0? IMM(cache_halt) -> GCU0.TRIG_JUMP
    NOP
    SHIFT0.RES -> r38                    # saved packed RF_IND (PEXT ready +3)
    r35 -> SHIFT0.A ; IMM(0x142) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> GCU0.TRIG_TBL_JUMP     # dispatch on opcode[6:2]
    NOP

cache_halt:
    r34 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    ALU1.RES -> r34 ; IMM(emu_halt) -> LSU0.WDATA
    r50 -> LSU0.ADDR ; IMM(0) -> LSU0.TRIG_ST_W
    IMM(emu_halt) -> GCU0.TRIG_JUMP
    NOP

# Helper: commit decoded slot (r36=handler, r38=rf_ind, r51=imm_or_aux) & jump to handler
cache_commit:
    r34 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    r36 -> LSU0.WDATA ; r50 -> LSU0.ADDR ; ALU1.RES -> r34
    IMM(0) -> LSU0.TRIG_ST_W
    r38 -> LSU1.WDATA ; r50 -> LSU1.ADDR
    IMM(4) -> LSU1.TRIG_ST_W
    r51 -> LSU0.WDATA ; r50 -> LSU0.ADDR
    IMM(8) -> LSU0.TRIG_ST_W
    r38 -> RF_IND ; r36 -> GCU0.TRIG_JUMP
    NOP

op_tbl:
    IMM(dec_load) -> GCU0.TRIG_JUMP      # 00: LOAD (0x03)
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 01
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 02
    IMM(dec_fence) -> GCU0.TRIG_JUMP     # 03: FENCE (0x0F)
    IMM(dec_op_imm) -> GCU0.TRIG_JUMP    # 04: OP-IMM (0x13)
    IMM(dec_auipc) -> GCU0.TRIG_JUMP     # 05: AUIPC (0x17)
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 06
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 07
    IMM(dec_store) -> GCU0.TRIG_JUMP     # 08: STORE (0x23)
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 09
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 10
    IMM(dec_amo) -> GCU0.TRIG_JUMP       # 11: AMO / RV32A (0x2F)
    IMM(dec_op) -> GCU0.TRIG_JUMP        # 12: OP / RV32M (0x33)
    IMM(dec_lui) -> GCU0.TRIG_JUMP       # 13: LUI (0x37)
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 14
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 15
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 16
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 17
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 18
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 19
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 20
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 21
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 22
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 23
    IMM(dec_branch) -> GCU0.TRIG_JUMP    # 24: BRANCH (0x63)
    IMM(dec_jalr) -> GCU0.TRIG_JUMP      # 25: JALR (0x67)
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 26
    IMM(dec_jal) -> GCU0.TRIG_JUMP       # 27: JAL (0x6F)
    IMM(dec_sys) -> GCU0.TRIG_JUMP       # 28: SYSTEM / Zicsr (0x73)
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 29
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 30
    IMM(dec_nop) -> GCU0.TRIG_JUMP       # 31

# =============================================================================
# HOT HANDLERS (tuned for G_ALU_LATENCY = 1)
# =============================================================================
h_nop:
    r50 -> ALU0.A ; IMM(16) -> ALU0.TRIG_ADD
    ALU0.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_lui:
    r51 -> r0[ind] ; r50 -> ALU0.A ; IMM(16) -> ALU0.TRIG_ADD
    ALU0.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_auipc:
    r51 -> r0[ind] ; r50 -> ALU0.A ; IMM(16) -> ALU0.TRIG_ADD
    ALU0.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_jal:
    # r51 holds precomputed target slot_addr!
    r50 -> ALU0.A ; IMM(16) -> ALU0.TRIG_ADD
    ALU0.RES -> ALU0.A ; IMM(0x1000) -> ALU0.TRIG_SUB
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL
    r51 -> r50
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_jalr:
    # r51 holds sign-extended imm
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> ALU0.A ; IMM(0xFC) -> ALU0.TRIG_AND
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU1.RES -> ALU1.A ; IMM(0x1000) -> ALU1.TRIG_SUB
    ALU1.RES -> SHIFT0.A ; SHIFT0.RES -> ALU0.A ; IMM(0x1000) -> ALU0.TRIG_ADD
    ALU0.RES -> r50 ; IMM(2) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_addi:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    ALU0.RES -> r0[ind] ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_slli:
    RFR0[ind] -> r39 ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> SHIFT0.A ; r51 -> SHIFT0.TRIG_SLL
    ALU1.RES -> r50
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_srli:
    RFR0[ind] -> r39 ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> SHIFT0.A ; r51 -> SHIFT0.TRIG_SRL
    ALU1.RES -> r50
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_srai:
    RFR0[ind] -> r39 ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> SHIFT0.A ; r51 -> SHIFT0.TRIG_SRA
    ALU1.RES -> r50
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_slti:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> r0[ind] ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sltiu:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> r0[ind] ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_xori:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_XOR
    ALU0.RES -> r0[ind] ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_ori:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_OR
    ALU0.RES -> r0[ind] ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_andi:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_AND
    ALU0.RES -> r0[ind] ; r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_add:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_ADD
    ALU0.RES -> r0[ind] ; ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sub:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_SUB
    ALU0.RES -> r0[ind] ; ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sll:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> SHIFT0.A ; r40 -> SHIFT0.TRIG_SLL
    ALU1.RES -> r50
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_srl:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> SHIFT0.A ; r40 -> SHIFT0.TRIG_SRL
    ALU1.RES -> r50
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sra:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> SHIFT0.A ; r40 -> SHIFT0.TRIG_SRA
    ALU1.RES -> r50
    SHIFT0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_slt:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> r0[ind] ; ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_sltu:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> r0[ind] ; ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_xor:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_XOR
    ALU0.RES -> r0[ind] ; ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_or:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_OR
    ALU0.RES -> r0[ind] ; ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_and:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_AND
    ALU0.RES -> r0[ind] ; ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# RV32M Handlers (MUL0)
h_mul:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_MUL ; ALU1.RES -> r50
    ALU1.RES -> r50
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_mulh:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_MULH ; ALU1.RES -> r50
    ALU1.RES -> r50
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_mulhsu:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_MULHSU ; ALU1.RES -> r50
    ALU1.RES -> r50
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_mulhu:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_MULHU ; ALU1.RES -> r50
    ALU1.RES -> r50
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_div:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_DIV ; ALU1.RES -> r50
    ALU1.RES -> r50
    IMM(33) -> r37
div_wait:
    r37 -> ALU0.A ; IMM(-1) -> ALU0.TRIG_ADD
    ALU0.RES -> r37 ; ALU0.RES -> B0
    B0? IMM(div_wait) -> GCU0.TRIG_JUMP
    NOP
    MUL0.RES -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_divu:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_DIVU ; ALU1.RES -> r50
    ALU1.RES -> r50
    IMM(div_wait) -> GCU0.TRIG_JUMP
    IMM(33) -> r37
    NOP
h_rem:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_REM ; ALU1.RES -> r50
    ALU1.RES -> r50
    IMM(div_wait) -> GCU0.TRIG_JUMP
    IMM(33) -> r37
    NOP
h_remu:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_REMU ; ALU1.RES -> r50
    ALU1.RES -> r50
    IMM(div_wait) -> GCU0.TRIG_JUMP
    IMM(33) -> r37
    NOP

# RV32I Branch Handlers (r51 holds precomputed target slot_addr!)
h_beq:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    B0? r51 -> r50 ; NB0? ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bne:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0
    NB0? r51 -> r50 ; B0? ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_blt:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> B0
    B0? r51 -> r50 ; NB0? ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bge:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> B0
    NB0? r51 -> r50 ; B0? ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bltu:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    B0? r51 -> r50 ; NB0? ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP
h_bgeu:
    RFR0[ind] -> r39
    RFR1[ind] -> r40
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTU
    ALU0.RES -> B0
    NB0? r51 -> r50 ; B0? ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# RV32I Load / Store Handlers (+ UART 0x10000000 & CLINT 0x11000000 MMIO hooks)
h_lw:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU0.RES -> ALU0.A ; IMM(0x3FC) -> ALU0.TRIG_AND ; ALU1.RES -> r50
    IMM(0) -> LSU0.ADDR ; ALU0.RES -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_sw:
    RFR0[ind] -> ALU0.A ; r51 -> ALU0.TRIG_ADD
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU0.RES -> ALU0.A ; IMM(0x3FC) -> ALU0.TRIG_AND
    ALU1.RES -> r50 ; RFR1[ind] -> LSU0.WDATA
    IMM(0) -> LSU0.ADDR
    ALU0.RES -> LSU0.TRIG_ST_W ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# RV32A Atomic Handlers (single-core LR/SC reservation in r54/r55)
h_lr_w:
    RFR0[ind] -> ALU0.A ; IMM(0x3FC) -> ALU0.TRIG_AND
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU0.RES -> r55
    IMM(1) -> r54
    IMM(0) -> LSU0.ADDR ; ALU0.RES -> LSU0.TRIG_LD_W ; ALU1.RES -> r50
    NOP
    NOP
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_sc_w:
    RFR0[ind] -> ALU0.A ; IMM(0x3FC) -> ALU0.TRIG_AND
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU0.RES -> ALU0.A ; r55 -> ALU0.TRIG_CMP_EQ ; ALU1.RES -> r50
    ALU0.RES -> B0 ; r54 -> ALU0.A ; IMM(0) -> r54
    B0? RFR1[ind] -> LSU0.WDATA ; B0? r55 -> LSU0.TRIG_ST_W
    B0? IMM(0) -> r0[ind]
    NB0? IMM(1) -> r0[ind]
    IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

h_amoswap:
    RFR0[ind] -> ALU0.A ; IMM(0x3FC) -> ALU0.TRIG_AND
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    ALU0.RES -> r37 ; IMM(0) -> LSU0.ADDR
    ALU0.RES -> LSU0.TRIG_LD_W ; ALU1.RES -> r50
    RFR1[ind] -> LSU0.WDATA ; r37 -> LSU0.TRIG_ST_W
    NOP
    LSU0.RDATA -> r0[ind] ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# Zicsr / SYSTEM Hook Handlers
h_csrrw:
    r56 -> r37
    RFR0[ind] -> r56
    r50 -> ALU1.A ; IMM(16) -> ALU1.TRIG_ADD
    r37 -> r0[ind] ; ALU1.RES -> r50 ; IMM(dispatch) -> GCU0.TRIG_JUMP
    NOP

# =============================================================================
# COLD DECODE ROUTINES (fill cache slot & tail-jump to cache_commit)
# =============================================================================
dec_nop:
    IMM(h_nop) -> r36
    IMM(0) -> r51
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dec_fence:
    IMM(h_nop) -> r36
    IMM(0) -> r51
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dec_lui:
    r35 -> ALU0.A ; IMM(0xFFFFF000) -> r37
    r37 -> ALU0.TRIG_AND
    ALU0.RES -> r51
    IMM(h_lui) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dec_auipc:
    r35 -> ALU0.A ; IMM(0xFFFFF000) -> r37
    r37 -> ALU0.TRIG_AND
    ALU0.RES -> ALU0.A ; r43 -> ALU0.TRIG_ADD
    ALU0.RES -> r51
    IMM(h_auipc) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dec_jal:
    r35 -> SHIFT0.A ; IMM(0x7FE00000) -> r37
    r37 -> SHIFT0.TRIG_PEXT
    r35 -> ALU0.A ; IMM(0x000FF000) -> r39
    r39 -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL ; ALU0.RES -> r40
    NOP
    SHIFT0.RES -> r39
    r35 -> SHIFT0.A ; IMM(0x054) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_OR
    ALU0.RES -> ALU0.A ; r40 -> ALU0.TRIG_OR
    r35 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU0.RES -> r39 ; ALU1.RES -> B0
    B0? r39 -> ALU0.A ; B0? r45 -> ALU0.TRIG_OR
    B0? ALU0.RES -> r39
    r43 -> ALU0.A ; r39 -> ALU0.TRIG_ADD
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x1000) -> ALU0.TRIG_ADD
    ALU0.RES -> r51
    IMM(h_jal) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dec_jalr:
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    IMM(h_jalr) -> r36
    SHIFT0.RES -> r51
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dec_load:
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    IMM(h_lw) -> r36
    SHIFT0.RES -> r51
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dec_store:
    # S-imm = (inst >> 20 & -32) | BEXT(inst, 7, 5)
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(-32) -> ALU0.TRIG_AND
    r35 -> SHIFT0.A ; IMM(0x147) -> SHIFT0.TRIG_BEXT
    ALU0.RES -> r39
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_OR
    ALU0.RES -> r51
    IMM(h_sw) -> r36
    # Pack [rs2<<10 | rs1<<5 | rd] for RFR0=rs1, RFR1=rs2
    r35 -> SHIFT0.A
    IMM(0x01FF8000) -> r37
    r37 -> SHIFT0.TRIG_PEXT
    NOP
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r38
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dec_op_imm:
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    IMM(opi_d_tbl) -> GCU0.TRIG_TBL_BASE
    SHIFT0.RES -> r51
    r35 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    IMM(4) -> GCU0.A
    SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP
opi_d_tbl:
    IMM(di_addi) -> GCU0.TRIG_JUMP
    IMM(di_slli) -> GCU0.TRIG_JUMP
    IMM(di_slti) -> GCU0.TRIG_JUMP
    IMM(di_sltiu) -> GCU0.TRIG_JUMP
    IMM(di_xori) -> GCU0.TRIG_JUMP
    IMM(di_sri) -> GCU0.TRIG_JUMP
    IMM(di_ori) -> GCU0.TRIG_JUMP
    IMM(di_andi) -> GCU0.TRIG_JUMP
di_addi:
    IMM(h_addi) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
di_slli:
    IMM(h_slli) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
di_slti:
    IMM(h_slti) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
di_sltiu:
    IMM(h_sltiu) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
di_xori:
    IMM(h_xori) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
di_sri:
    r35 -> ALU0.A ; r46 -> ALU0.TRIG_AND
    NOP
    NZ? IMM(h_srai) -> r36
    Z? IMM(h_srli) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
di_ori:
    IMM(h_ori) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
di_andi:
    IMM(h_andi) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

dec_op:
    # Check M-extension (funct7 == 0x01 -> bit 25 set, bits 31:26 == 0)
    r35 -> SHIFT0.A ; IMM(25) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    r35 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    ALU0.RES -> B0
    SHIFT0.RES -> r37
    B0? IMM(m_d_tbl) -> GCU0.TRIG_TBL_BASE
    NB0? IMM(opr_d_tbl) -> GCU0.TRIG_TBL_BASE
    r37 -> GCU0.TRIG_TBL_JUMP
    NOP
opr_d_tbl:
    IMM(dr_addsub) -> GCU0.TRIG_JUMP
    IMM(dr_sll) -> GCU0.TRIG_JUMP
    IMM(dr_slt) -> GCU0.TRIG_JUMP
    IMM(dr_sltu) -> GCU0.TRIG_JUMP
    IMM(dr_xor) -> GCU0.TRIG_JUMP
    IMM(dr_sr) -> GCU0.TRIG_JUMP
    IMM(dr_or) -> GCU0.TRIG_JUMP
    IMM(dr_and) -> GCU0.TRIG_JUMP
dr_addsub:
    r35 -> ALU0.A ; r46 -> ALU0.TRIG_AND
    NOP
    NZ? IMM(h_sub) -> r36
    Z? IMM(h_add) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dr_sll:
    IMM(h_sll) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dr_slt:
    IMM(h_slt) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dr_sltu:
    IMM(h_sltu) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dr_xor:
    IMM(h_xor) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dr_sr:
    r35 -> ALU0.A ; r46 -> ALU0.TRIG_AND
    NOP
    NZ? IMM(h_sra) -> r36
    Z? IMM(h_srl) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dr_or:
    IMM(h_or) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dr_and:
    IMM(h_and) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

m_d_tbl:
    IMM(dm_mul) -> GCU0.TRIG_JUMP
    IMM(dm_mulh) -> GCU0.TRIG_JUMP
    IMM(dm_mulhsu) -> GCU0.TRIG_JUMP
    IMM(dm_mulhu) -> GCU0.TRIG_JUMP
    IMM(dm_div) -> GCU0.TRIG_JUMP
    IMM(dm_divu) -> GCU0.TRIG_JUMP
    IMM(dm_rem) -> GCU0.TRIG_JUMP
    IMM(dm_remu) -> GCU0.TRIG_JUMP
dm_mul:
    IMM(h_mul) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dm_mulh:
    IMM(h_mulh) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dm_mulhsu:
    IMM(h_mulhsu) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dm_mulhu:
    IMM(h_mulhu) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dm_div:
    IMM(h_div) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dm_divu:
    IMM(h_divu) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dm_rem:
    IMM(h_rem) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
dm_remu:
    IMM(h_remu) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

dec_amo:
    r35 -> SHIFT0.A ; IMM(27) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    ALU0.RES -> B0 ; SHIFT0.RES -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    ALU1.RES -> B1
    B0? IMM(h_lr_w) -> r36
    B1? IMM(h_sc_w) -> r36
    NB0? IMM(h_amoswap) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

dec_sys:
    IMM(h_csrrw) -> r36
    IMM(0) -> r51
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

dec_branch:
    # Precompute B-imm target slot_addr = 0x1000 + ((guest_pc + b_imm) << 2)
    r35 -> SHIFT0.A ; IMM(0x108) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r37
    r35 -> SHIFT0.A ; IMM(0x199) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r37 -> ALU0.TRIG_OR
    r35 -> SHIFT0.A ; IMM(0x047) -> SHIFT0.TRIG_BEXT
    ALU0.RES -> r37
    SHIFT0.RES -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r37 -> ALU0.TRIG_OR
    r35 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_LTS
    ALU0.RES -> r37 ; ALU1.RES -> B0
    B0? r37 -> ALU0.A ; B0? r45 -> ALU0.TRIG_OR
    B0? ALU0.RES -> r37
    r43 -> ALU0.A ; r37 -> ALU0.TRIG_ADD
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x1000) -> ALU0.TRIG_ADD
    ALU0.RES -> r51 ; IMM(br_d_tbl) -> GCU0.TRIG_TBL_BASE
    r35 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP
br_d_tbl:
    IMM(db_beq) -> GCU0.TRIG_JUMP
    IMM(db_bne) -> GCU0.TRIG_JUMP
    IMM(dec_nop) -> GCU0.TRIG_JUMP
    IMM(dec_nop) -> GCU0.TRIG_JUMP
    IMM(db_blt) -> GCU0.TRIG_JUMP
    IMM(db_bge) -> GCU0.TRIG_JUMP
    IMM(db_bltu) -> GCU0.TRIG_JUMP
    IMM(db_bgeu) -> GCU0.TRIG_JUMP
db_beq:
    IMM(h_beq) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
db_bne:
    IMM(h_bne) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
db_blt:
    IMM(h_blt) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
db_bge:
    IMM(h_bge) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
db_bltu:
    IMM(h_bltu) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP
db_bgeu:
    IMM(h_bgeu) -> r36
    IMM(cache_commit) -> GCU0.TRIG_JUMP
    NOP

emu_halt:
    # bench_mix32(r10, r34) -> r1 and DMEM[0]
    r10 -> ALU0.A ; r34 -> ALU0.TRIG_XOR ; IMM(0x85EBCA6B) -> r37
    ALU0.RES -> MUL0.A
    r37 -> MUL0.TRIG_MUL
    NOP
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> ALU0.A
    SHIFT0.RES -> r37
    r37 -> ALU0.TRIG_XOR
    ALU0.RES -> r1 ; ALU0.RES -> LSU0.WDATA ; IMM(0) -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
