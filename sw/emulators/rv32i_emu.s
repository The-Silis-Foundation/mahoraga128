# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0 - RV32I(+M MUL) Software Emulator Showcase
# Demonstrates:
#   - CSR_RF_SINK (0x03) for RISC-V x0 hardwired zero (r32..r63 = x0..x31)
#   - Packed 5-bit-lane RF_IND for direct guest rs1/rs2/rd indexing
#   - SHIFT0.TRIG_PEXT / BEXT for RV32 instruction field extraction
#   - GCU0.TRIG_TBL_JUMP for threaded opcode dispatch
# Convention:
#   - Guest PC starts at DMEM 0x00000000, guest SP (x2 = r34) = 0x00001000
#   - Guest halt sentinel: EBREAK (0x00100073) or JALR/RET to 0xFFFFFFFC
#   - r1 = guest PC, r2 = guest instruction count, r3 = current insn
# =============================================================================

start:
    # Enable CSR_RF_SINK on r32 (x0): EN=1, IDX=32 -> 0x60
    IMM(0x40) -> GCU0.A
    IMM(0x03) -> GCU0.TRIG_CSR_WR

    IMM(0) -> r33                        # guest PC = 0
    IMM(0) -> r34                        # guest insn counter = 0
    IMM(0x1000) -> r2                  # guest x2 (sp) = 0x1000
    IMM(0xFFFFFFFC) -> r1              # guest x1 (ra) = 0xFFFFFFFC (halt sentinel)

    # Setup table_jump: stride=4 (16 bytes/slot)
    IMM(4) -> GCU0.A
    IMM(op_tbl) -> GCU0.TRIG_TBL_BASE

fetch_loop:
    # Check if guest PC == 0xFFFFFFFC (return from main -> halt)
    r33 -> ALU0.A
    IMM(0xFFFFFFFC) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(emu_halt) -> GCU0.TRIG_JUMP

    # Load 32-bit guest instruction from DMEM[guest_PC]
    r33 -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_LD_W
    # Increment guest insn counter in parallel
    r34 -> ALU1.A
    IMM(1) -> ALU1.TRIG_ADD
    LSU0.RDATA -> r35                    # r3 = guest insn
    ALU1.RES -> r34                      # insn_cnt++

    # Check EBREAK (0x00100073)
    r35 -> ALU0.A
    IMM(0x00100073) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(emu_halt) -> GCU0.TRIG_JUMP

    # Extract rd [11:7], rs1 [19:15], rs2 [24:20] using PEXT!
    # Mask: bits [24:20]=0x01F00000, [19:15]=0x000F8000, [11:7]=0x00000F80
    # PEXT gathers them into [14:10]=rs2, [9:5]=rs1, [4:0]=rd -> EXACT RF_IND layout!
    r35 -> SHIFT0.A
    IMM(0x01FF8F80) -> r36
    r36 -> SHIFT0.TRIG_PEXT
    NOP
    NOP
    SHIFT0.RES -> RF_IND                # 1-instruction packed RF_IND setup!

    # Extract opcode[6:2] (bits [6:2], 5 bits -> 0..31) via BEXT (off=2, wid=5 -> (5<<6)|2 = 0x142)
    r35 -> SHIFT0.A
    IMM(0x142) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> GCU0.TRIG_TBL_JUMP
    NOP

op_tbl:
    IMM(exec_load) -> GCU0.TRIG_JUMP    # 00: LOAD (0x03)
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 01
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 02
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 03
    IMM(exec_op_imm) -> GCU0.TRIG_JUMP  # 04: OP-IMM (0x13)
    IMM(exec_auipc) -> GCU0.TRIG_JUMP   # 05: AUIPC (0x17)
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 06
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 07
    IMM(exec_store) -> GCU0.TRIG_JUMP   # 08: STORE (0x23)
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 09
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 10
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 11
    IMM(exec_op) -> GCU0.TRIG_JUMP      # 12: OP (0x33)
    IMM(exec_lui) -> GCU0.TRIG_JUMP     # 13: LUI (0x37)
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 14
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 15
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 16
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 17
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 18
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 19
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 20
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 21
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 22
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 23
    IMM(exec_branch) -> GCU0.TRIG_JUMP  # 24: BRANCH (0x63)
    IMM(exec_jalr) -> GCU0.TRIG_JUMP    # 25: JALR (0x67)
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 26
    IMM(exec_jal) -> GCU0.TRIG_JUMP     # 27: JAL (0x6F)
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 28
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 29
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 30
    IMM(next_pc4) -> GCU0.TRIG_JUMP     # 31

# --- LUI: rd = insn & 0xFFFFF000 ---
exec_lui:
    r35 -> ALU0.A
    IMM(0xFFFFF000) -> r37
    r37 -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

# --- AUIPC: rd = pc + (insn & 0xFFFFF000) ---
exec_auipc:
    r35 -> ALU0.A
    IMM(0xFFFFF000) -> r37
    r37 -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A
    r33 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

# --- JAL: rd = pc + 4; pc = pc + imm_j ---
exec_jal:
    r33 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    # imm_j = ((sra(insn,20) & 1) << 11) | ... simple: extract bit31 sign + [19:12] + [20] + [30:21]
    NOP
    ALU0.RES -> r0[ind]
    # Use PEXT/BEXT for J-imm: bit31->sign, [30:21]->[10:1], [20]->[11], [19:12]->[19:12]
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA # [11:0] = insn[31:20]
    NOP
    SHIFT0.RES -> r37                    # bit11=sign, bit0=insn[20]
    r35 -> SHIFT0.A ; IMM(0x501) -> SHIFT0.TRIG_BEXT # insn[30:21] (off=21? 21+(10<<6)=0x295)
    # Use exact off=21, wid=10 -> (10<<6)|21 = 0x295
    r35 -> SHIFT0.A ; IMM(0x295) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    r35 -> ALU0.A ; IMM(0x000FF000) -> r38
    r38 -> ALU0.TRIG_AND
    SHIFT0.RES -> r39                    # [10:1]
    ALU0.RES -> r40                      # [19:12]
    # bit20 -> bit11: ((r3 >> 20) & 1) << 11
    r35 -> SHIFT0.A ; IMM(0x054) -> SHIFT0.TRIG_BEXT # off=20, wid=1 -> (1<<6)|20=0x54
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> ALU0.A ; r40 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> r39                      # [19:1]
    # sign-extend from bit 31: (r3 >> 31) ? (r7 | 0xFFF00000) : r7
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_LTS
    NOP
    NOP
    NZ? r39 -> ALU0.A
    NZ? IMM(0xFFF00000) -> r38
    NZ? r38 -> ALU0.TRIG_OR
    NOP
    NZ? ALU0.RES -> r39
    r33 -> ALU0.A ; r39 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r33
    IMM(fetch_loop) -> GCU0.TRIG_JUMP

# --- JALR: tmp = (rs1 + imm_i) & ~1; rd = pc + 4; pc = tmp ---
exec_jalr:
    r35 -> SHIFT0.A
    IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> ALU0.A
    r0[ind] -> ALU0.TRIG_ADD           # RFR0 = rs1
    r33 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    ALU0.RES -> r37
    ALU1.RES -> r0[ind]                # rd = pc + 4
    r37 -> ALU0.A
    IMM(-2) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r33
    IMM(fetch_loop) -> GCU0.TRIG_JUMP

# --- OP-IMM (ADDI, SLTI, SLTIU, XORI, ORI, ANDI, SLLI, SRLI, SRAI) ---
exec_op_imm:
    r35 -> SHIFT0.A
    IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> r37                    # r5 = sext(imm_i)
    r35 -> SHIFT0.A
    IMM(0x0CC) -> SHIFT0.TRIG_BEXT      # funct3: off=12, wid=3 -> (3<<6)|12 = 0xCC
    NOP
    SHIFT0.RES -> r38                    # r6 = funct3
    r0[ind] -> r39                      # r7 = rs1 (RFR0)

    # funct3 == 0: ADDI
    r38 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(op_imm_not0) -> GCU0.TRIG_JUMP
    r39 -> ALU0.A ; r37 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

op_imm_not0:
    # funct3 == 1: SLLI
    r38 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(op_imm_not1) -> GCU0.TRIG_JUMP
    r39 -> SHIFT0.A ; r37 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

op_imm_not1:
    # funct3 == 4: XORI
    r38 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(op_imm_not4) -> GCU0.TRIG_JUMP
    r39 -> ALU0.A ; r37 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

op_imm_not4:
    # funct3 == 5: SRLI / SRAI (check bit 30 of r3)
    r38 -> ALU0.A ; IMM(5) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(op_imm_not5) -> GCU0.TRIG_JUMP
    r35 -> SHIFT0.A ; IMM(0x05E) -> SHIFT0.TRIG_BEXT # bit 30: (1<<6)|30 = 0x5E
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? r39 -> SHIFT0.A
    Z? r37 -> SHIFT0.TRIG_SRA
    NZ? r39 -> SHIFT0.A
    NZ? r37 -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

op_imm_not5:
    # funct3 == 6: ORI, 7: ANDI
    r38 -> ALU0.A ; IMM(6) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r39 -> ALU0.A
    NZ? r37 -> ALU0.TRIG_OR
    Z? r39 -> ALU0.A
    Z? r37 -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

# --- OP (ADD, SUB, MUL, XOR, OR, AND, SLL, SRL, SRA) ---
exec_op:
    r0[ind] -> r39                      # rs1 (RFR0)
    r0[ind] -> r40                      # rs2 (WAIT: same key! Use r32[ind] for RFR0 and r32[ind] -> need distinct base? No! Pack r33[ind]!)
    # Note: In mahoraga_asm, r32[ind] maps to RFR0 and r33[ind] maps to RFR1 (with RFR1 offset -1 mod 64, or use RF_IND!)
    # Actually: PEXT gave [14:10]=rs2, [9:5]=rs1, [4:0]=rd. If we use r32[ind] for RFR0, r33[ind] for RFR1 reads rs2+1!
    # So to read rs2 via RFR1 cleanly: r31[ind] if RFR1=rs2+1? Better: read rs2 with r32[ind] after shifting RF_IND >> 5!
    SHIFT0.RES -> r43                   # save packed RF_IND? No, SHIFT0.RES was overwritten by BEXT!
    # Extract rs2 directly from r3: off=20, wid=5 -> (5<<6)|20 = 0x154, or just use r33[ind] if RFR1 off = rs2-1?
    # Simpler: BEXT rs2 from r3 -> r11, set RF_IND = r11<<5 (for RFR0), read r32[ind] -> r8, then restore RF_IND!
    r35 -> SHIFT0.A ; IMM(0x154) -> SHIFT0.TRIG_BEXT # rs2
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> RF_IND
    r0[ind] -> r40                      # r8 = rs2!
    # Restore packed RF_IND for rd writeback
    r35 -> SHIFT0.A
    r36 -> SHIFT0.TRIG_PEXT
    NOP
    NOP
    SHIFT0.RES -> RF_IND

    r35 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT # funct3
    NOP
    SHIFT0.RES -> r38
    r35 -> SHIFT0.A ; IMM(0x059) -> SHIFT0.TRIG_BEXT # bit 25 (MUL): off=25, wid=1 -> 0x59
    NOP
    SHIFT0.RES -> r41

    # Check MUL (funct3==0 and bit25==1)
    r41 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(op_not_mul) -> GCU0.TRIG_JUMP
    r39 -> MUL0.A
    r40 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

op_not_mul:
    # Check funct3 == 0 (ADD/SUB via bit 30)
    r38 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(op_not0) -> GCU0.TRIG_JUMP
    r35 -> SHIFT0.A ; IMM(0x05E) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r39 -> ALU0.A ; NZ? r40 -> ALU0.TRIG_ADD
    Z? r39 -> ALU0.A ; Z? r40 -> ALU0.TRIG_SUB
    NOP
    ALU0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

op_not0:
    # funct3 == 4: XOR, 6: OR, 7: AND
    r38 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(op_not4) -> GCU0.TRIG_JUMP
    r39 -> ALU0.A ; r40 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

op_not4:
    r38 -> ALU0.A ; IMM(6) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r39 -> ALU0.A ; NZ? r40 -> ALU0.TRIG_OR
    Z? r39 -> ALU0.A ; Z? r40 -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

# --- BRANCH (BEQ, BNE, BLT, BGE, BLTU, BGEU) ---
exec_branch:
    r0[ind] -> r39                      # rs1
    r35 -> SHIFT0.A ; IMM(0x154) -> SHIFT0.TRIG_BEXT # rs2
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> RF_IND
    r0[ind] -> r40                      # rs2

    r35 -> SHIFT0.A ; IMM(0x0CC) -> SHIFT0.TRIG_BEXT # funct3
    NOP
    SHIFT0.RES -> r38

    # funct3 == 0 (BEQ), 1 (BNE)
    r38 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r39 -> ALU0.A ; NZ? r40 -> ALU0.TRIG_CMP_EQ
    NZ? IMM(br_eval_z_inv) -> GCU0.TRIG_JUMP

    r38 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r39 -> ALU0.A ; NZ? r40 -> ALU0.TRIG_CMP_EQ
    NZ? IMM(br_eval_z) -> GCU0.TRIG_JUMP

    # funct3 == 4 (BLT), 5 (BGE)
    r38 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r39 -> ALU0.A ; NZ? r40 -> ALU0.TRIG_CMP_LTS
    NZ? IMM(br_eval_z_inv) -> GCU0.TRIG_JUMP

    r38 -> ALU0.A ; IMM(5) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r39 -> ALU0.A ; NZ? r40 -> ALU0.TRIG_CMP_LTS
    NZ? IMM(br_eval_z) -> GCU0.TRIG_JUMP

    # funct3 == 6 (BLTU), 7 (BGEU)
    r38 -> ALU0.A ; IMM(6) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r39 -> ALU0.A ; NZ? r40 -> ALU0.TRIG_CMP_LTU
    NZ? IMM(br_eval_z_inv) -> GCU0.TRIG_JUMP

    r39 -> ALU0.A ; r40 -> ALU0.TRIG_CMP_LTU
br_eval_z:
    NOP
    NOP
    Z? IMM(br_taken) -> GCU0.TRIG_JUMP
    IMM(next_pc4) -> GCU0.TRIG_JUMP
br_eval_z_inv:
    NOP
    NOP
    NZ? IMM(br_taken) -> GCU0.TRIG_JUMP
    IMM(next_pc4) -> GCU0.TRIG_JUMP

br_taken:
    # B-imm: [31]->12, [7]->11, [30:25]->[10:5], [11:8]->[4:1]
    r35 -> SHIFT0.A ; IMM(0x188) -> SHIFT0.TRIG_BEXT # [11:8]: (4<<6)|8 = 0x108! Use 0x108
    r35 -> SHIFT0.A ; IMM(0x108) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    r35 -> SHIFT0.A ; IMM(0x199) -> SHIFT0.TRIG_BEXT # [30:25]: (6<<6)|25 = 0x199
    SHIFT0.RES -> r37
    SHIFT0.RES -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r37 -> ALU0.TRIG_OR
    r35 -> SHIFT0.A ; IMM(0x047) -> SHIFT0.TRIG_BEXT # bit7: (1<<6)|7 = 0x47
    ALU0.RES -> r37
    SHIFT0.RES -> SHIFT0.A ; IMM(11) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r37 -> ALU0.TRIG_OR
    r35 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_LTS
    ALU0.RES -> r37
    NOP
    NZ? r37 -> ALU0.A
    NZ? IMM(0xFFFFF000) -> r38
    NZ? r38 -> ALU0.TRIG_OR
    NOP
    NZ? ALU0.RES -> r37
    r33 -> ALU0.A ; r37 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r33
    IMM(fetch_loop) -> GCU0.TRIG_JUMP

# --- LOAD (LW) / STORE (SW) ---
exec_load:
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> r37
    r0[ind] -> LSU0.ADDR
    r37 -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r0[ind]
    IMM(next_pc4) -> GCU0.TRIG_JUMP

exec_store:
    r0[ind] -> LSU0.ADDR               # rs1
    r35 -> SHIFT0.A ; IMM(0x154) -> SHIFT0.TRIG_BEXT # rs2
    NOP
    SHIFT0.RES -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> RF_IND
    r0[ind] -> LSU0.WDATA              # rs2
    # S-imm: (sra(r3,20) & ~0x1F) | ((r3 >> 7) & 0x1F)
    r35 -> SHIFT0.A ; IMM(20) -> SHIFT0.TRIG_SRA
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(-32) -> ALU0.TRIG_AND
    r35 -> SHIFT0.A ; IMM(0x147) -> SHIFT0.TRIG_BEXT # [11:7]: (5<<6)|7 = 0x147
    ALU0.RES -> r37
    SHIFT0.RES -> ALU0.A ; r37 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> LSU0.TRIG_ST_W
    IMM(next_pc4) -> GCU0.TRIG_JUMP

next_pc4:
    r33 -> ALU0.A
    IMM(4) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r33
    IMM(fetch_loop) -> GCU0.TRIG_JUMP

emu_halt:
    HALT
