# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.5.1 - Native Adaptation RV32I Guest Emulator (ADAPT_ID=3)
# Uses PEXT->RF_IND, CSR_RF_SINK (x0=r0), GCU.TBL_JUMP, and dual ALU_SWAR.
# Expected checksum in r1 and DMEM[0]: 0xFB03B709 (guest_insns=1835)

start:
    # Enable CSR_RF_SINK on r0 (0x40)
    IMM(0x40) -> GCU0.A
    IMM(0x03) -> GCU0.TRIG_CSR_WR
    # Zero guest registers r1..r31
    IMM(0) -> r1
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
    # Zero guest RAM DMEM[0..255] (1 KB)
    IMM(0) -> r33
zero_mem_loop:
    IMM(0) -> LSU0.WDATA
    r33 -> LSU0.TRIG_ST_W
    r33 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r33 ; ALU0.RES -> ALU0.A ; IMM(1024) -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    NZ? IMM(zero_mem_loop) -> GCU0.TRIG_JUMP
    NOP

    # Populate rv32i_guest_rom[58] at DMEM[0x400..0x4E4]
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

    IMM(0) -> r33                        # guest_PC = 0
    IMM(0) -> r34                        # guest_insns = 0
    IMM(4) -> GCU0.A
    IMM(op_tbl) -> r44
    IMM(0xFFF00000) -> r45
    IMM(0x40000000) -> r46
    IMM(opi_tbl) -> r47
    IMM(op_r_tbl) -> r48
    IMM(br_tbl) -> r49
    r44 -> GCU0.TRIG_TBL_BASE
    IMM(0x01FF8F80) -> r42               # PEXT mask for [rd|rs1|rs2]

fetch_loop:
    # addr = 0x400 + (pc & 0xFC); r43 = current_pc; r33 = pc + 4
    r33 -> ALU0.A ; IMM(0xFC) -> ALU0.TRIG_AND ; r33 -> r43
    r33 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    r34 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    ALU0.RES -> LSU0.ADDR ; IMM(0x400) -> LSU0.TRIG_LD_W ; ALU1.RES -> r33
    ALU1.RES -> r34 ; r44 -> GCU0.TRIG_TBL_BASE # insns++, restore op_tbl
    NOP
    LSU0.RDATA -> r35
    r35 -> SHIFT0.A ; r42 -> SHIFT0.TRIG_PEXT # PEXT ready +9
    r35 -> ALU0.A ; IMM(0x00100073) -> ALU0.TRIG_CMP_EQ # EBREAK ready +9
    r35 -> SHIFT0.A ; IMM(0x142) -> SHIFT0.TRIG_BEXT # BEXT ready +10
    SHIFT0.RES -> RF_IND                 # 1-move packed RF_IND!
    NZ? IMM(emu_halt) -> GCU0.TRIG_JUMP
    SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP

op_tbl:
    IMM(exec_load) -> GCU0.TRIG_JUMP     # 00: LOAD (0x03)
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 01
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 02
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 03
    IMM(exec_op_imm) -> GCU0.TRIG_JUMP   # 04: OP-IMM (0x13)
    IMM(exec_auipc) -> GCU0.TRIG_JUMP    # 05: AUIPC (0x17)
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 06
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 07
    IMM(exec_store) -> GCU0.TRIG_JUMP    # 08: STORE (0x23)
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 09
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 10
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 11
    IMM(exec_op) -> GCU0.TRIG_JUMP       # 12: OP (0x33)
    IMM(exec_lui) -> GCU0.TRIG_JUMP      # 13: LUI (0x37)
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 14
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 15
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 16
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 17
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 18
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 19
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 20
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 21
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 22
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 23
    IMM(exec_branch) -> GCU0.TRIG_JUMP   # 24: BRANCH (0x63)
    IMM(exec_jalr) -> GCU0.TRIG_JUMP     # 25: JALR (0x67)
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 26
    IMM(exec_jal) -> GCU0.TRIG_JUMP      # 27: JAL (0x6F)
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 28
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 29
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 30
    IMM(fetch_loop) -> GCU0.TRIG_JUMP      # 31

exec_lui:
    r35 -> ALU0.A ; IMM(0xFFFFF000) -> r37
    r37 -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

exec_auipc:
    r35 -> ALU0.A ; IMM(0xFFFFF000) -> r37
    r37 -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A ; r43 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

exec_jal:
    r33 -> r0[ind] ; r35 -> SHIFT0.A ; IMM(0x7FE00000) -> r38
    r38 -> SHIFT0.TRIG_PEXT
    r35 -> ALU0.A ; IMM(0x000FF000) -> r38
    r38 -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    ALU0.RES -> r40
    r35 -> SHIFT0.A ; IMM(0x054) -> SHIFT0.TRIG_BEXT
    SHIFT0.RES -> r39
    SHIFT0.RES -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> ALU0.A ; r40 -> ALU0.TRIG_OR
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> r39
    NOP
    NZ? r39 -> ALU0.A ; NZ? r45 -> ALU0.TRIG_OR
    NOP
    NOP
    NZ? ALU0.RES -> r39
    r43 -> ALU0.A ; r39 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r33
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

exec_jalr:
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    r33 -> r0[ind]
    SHIFT0.RES -> ALU0.A ; r0[ind] -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A ; IMM(-2) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r33
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

exec_op_imm:
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA ; r0[ind] -> r39
    r35 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    SHIFT0.RES -> r37 ; r47 -> GCU0.TRIG_TBL_BASE
    SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP
opi_tbl:
    IMM(opi_addi) -> GCU0.TRIG_JUMP
    IMM(opi_slli) -> GCU0.TRIG_JUMP
    IMM(opi_slti) -> GCU0.TRIG_JUMP
    IMM(opi_sltiu) -> GCU0.TRIG_JUMP
    IMM(opi_xori) -> GCU0.TRIG_JUMP
    IMM(opi_sri) -> GCU0.TRIG_JUMP
    IMM(opi_ori) -> GCU0.TRIG_JUMP
    IMM(opi_andi) -> GCU0.TRIG_JUMP
opi_addi:
    r39 -> ALU0.A ; r37 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
opi_slli:
    r39 -> SHIFT0.A ; r37 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
opi_slti:
    r39 -> ALU0.A ; r37 -> ALU0.TRIG_CMP_LTS
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
opi_sltiu:
    r39 -> ALU0.A ; r37 -> ALU0.TRIG_CMP_LTU
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
opi_xori:
    r39 -> ALU0.A ; r37 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
opi_sri:
    r35 -> ALU0.A ; r46 -> ALU0.TRIG_AND
    NOP
    NOP
    NZ? r39 -> SHIFT0.A ; NZ? r37 -> SHIFT0.TRIG_SRA
    Z? r39 -> SHIFT0.A ; Z? r37 -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
opi_ori:
    r39 -> ALU0.A ; r37 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
opi_andi:
    r39 -> ALU0.A ; r37 -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

exec_op:
    r35 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    r48 -> GCU0.TRIG_TBL_BASE ; RFR0[ind] -> r31 ; RFR1[ind] -> r40
    r31 -> r39 ; SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP
op_r_tbl:
    IMM(op_addsub) -> GCU0.TRIG_JUMP
    IMM(op_sll) -> GCU0.TRIG_JUMP
    IMM(op_slt) -> GCU0.TRIG_JUMP
    IMM(op_sltu) -> GCU0.TRIG_JUMP
    IMM(op_xor) -> GCU0.TRIG_JUMP
    IMM(op_sr) -> GCU0.TRIG_JUMP
    IMM(op_or) -> GCU0.TRIG_JUMP
    IMM(op_and) -> GCU0.TRIG_JUMP
op_addsub:
    r35 -> ALU0.A ; r46 -> ALU0.TRIG_AND
    NOP
    NOP
    NZ? r39 -> ALU0.A ; NZ? r40 -> ALU0.TRIG_SUB
    Z? r39 -> ALU0.A ; Z? r40 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
op_sll:
    r39 -> SHIFT0.A ; r40 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
op_slt:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTS
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
op_sltu:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTU
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
op_xor:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
op_sr:
    r35 -> ALU0.A ; r46 -> ALU0.TRIG_AND
    NOP
    NOP
    NZ? r39 -> SHIFT0.A ; NZ? r40 -> SHIFT0.TRIG_SRA
    Z? r39 -> SHIFT0.A ; Z? r40 -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
op_or:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
op_and:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

exec_branch:
    r35 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT
    r49 -> GCU0.TRIG_TBL_BASE ; RFR0[ind] -> r31 ; RFR1[ind] -> r40
    r31 -> r39 ; SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP
br_tbl:
    IMM(br_beq) -> GCU0.TRIG_JUMP
    IMM(br_bne) -> GCU0.TRIG_JUMP
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    IMM(br_blt) -> GCU0.TRIG_JUMP
    IMM(br_bge) -> GCU0.TRIG_JUMP
    IMM(br_bltu) -> GCU0.TRIG_JUMP
    IMM(br_bgeu) -> GCU0.TRIG_JUMP
br_beq:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_EQ
    IMM(br_eval_nz) -> GCU0.TRIG_JUMP
    NOP
br_bne:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_EQ
    IMM(br_eval_z) -> GCU0.TRIG_JUMP
    NOP
br_blt:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTS
    IMM(br_eval_nz) -> GCU0.TRIG_JUMP
    NOP
br_bge:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTS
    IMM(br_eval_z) -> GCU0.TRIG_JUMP
    NOP
br_bltu:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTU
    IMM(br_eval_nz) -> GCU0.TRIG_JUMP
    NOP
br_bgeu:
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTU
    IMM(br_eval_z) -> GCU0.TRIG_JUMP
    NOP
br_eval_nz:
    NOP
    NZ? IMM(br_taken) -> GCU0.TRIG_JUMP
    NOP
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP
br_eval_z:
    NOP
    Z? IMM(br_taken) -> GCU0.TRIG_JUMP
    NOP
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

br_taken:
    r35 -> SHIFT0.A ; IMM(0x108) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    r35 -> SHIFT0.A ; IMM(0x199) -> SHIFT0.TRIG_BEXT
    SHIFT0.RES -> r37
    SHIFT0.RES -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r37 -> ALU0.TRIG_OR
    r35 -> SHIFT0.A ; IMM(0x047) -> SHIFT0.TRIG_BEXT
    ALU0.RES -> r37
    SHIFT0.RES -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r37 -> ALU0.TRIG_OR
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> r37
    NOP
    NZ? r37 -> ALU0.A
    NZ? IMM(0xFFF00000) -> r38
    NZ? r38 -> ALU0.TRIG_OR
    NOP
    NZ? ALU0.RES -> r37
    r43 -> ALU0.A ; r37 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r33
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

exec_load:
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    r0[ind] -> ALU0.A
    SHIFT0.RES -> r37
    r37 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A ; IMM(0x3FC) -> ALU0.TRIG_AND
    IMM(0) -> LSU0.ADDR
    ALU0.RES -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r0[ind]
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

exec_store:
    r0[ind] -> r39                       # rs1
    r35 -> SHIFT0.A ; IMM(0x154) -> SHIFT0.TRIG_BEXT # rs2
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> RF_IND
    r0[ind] -> LSU0.WDATA                # rs2
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(-32) -> ALU0.TRIG_AND
    r35 -> SHIFT0.A ; IMM(0x147) -> SHIFT0.TRIG_BEXT
    ALU0.RES -> r37
    SHIFT0.RES -> ALU0.A ; r37 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> ALU0.A ; r39 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A ; IMM(0x3FC) -> ALU0.TRIG_AND
    IMM(0) -> LSU0.ADDR
    ALU0.RES -> LSU0.TRIG_ST_W
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

next_pc4:
    r33 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r33
    IMM(fetch_loop) -> GCU0.TRIG_JUMP
    NOP

emu_halt:
    # bench_mix32(r10, r34)
    r10 -> ALU0.A ; r34 -> ALU0.TRIG_XOR
    IMM(0x85EBCA6B) -> r37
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
    NOP
    ALU0.RES -> r1 ; ALU0.RES -> LSU0.WDATA ; IMM(0) -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
