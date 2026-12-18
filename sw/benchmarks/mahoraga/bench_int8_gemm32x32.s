# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: int8_gemm32x32
# Packs 32x32 INT8 A (8 words/row) & B_col (8 words/col) in DMEM, uses MUL0.TRIG_DOT
# Expected golden checksum in r1: 0xFFC3F76F

start:
    IMM(0xCAFE0000) -> r1               # chk
    IMM(0x85EBCA6B) -> r24
    IMM(0) -> r2                        # r = 0

init_r:
    IMM(0) -> r3                        # c = 0
    IMM(0) -> r4                        # word_accA
    IMM(0) -> r5                        # word_accB

init_c:
    # valA = ((r*3 + c) & 0x1F) - 16
    r2 -> MUL0.A
    IMM(3) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A ; r3 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A ; IMM(0x1F) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A ; IMM(16) -> ALU0.TRIG_SUB
    NOP
    ALU0.RES -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r8                      # byte A[r][c]

    # valB = ((c + r*5) & 0x1F) - 16
    r2 -> MUL0.A
    IMM(5) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A ; r3 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A ; IMM(0x1F) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A ; IMM(16) -> ALU0.TRIG_SUB
    NOP
    ALU0.RES -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r9                      # byte B[c][r]

    # shift = (c & 3) * 8
    r3 -> ALU0.A ; IMM(3) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r10

    r8 -> SHIFT0.A ; r10 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; r4 -> ALU0.TRIG_OR
    r9 -> SHIFT0.A ; r10 -> SHIFT0.TRIG_SLL
    ALU0.RES -> r4
    SHIFT0.RES -> ALU1.A ; r5 -> ALU1.TRIG_OR
    NOP
    ALU1.RES -> r5

    # if (c & 3) == 3, store word_accA at (r*32 + (c&~3)) and word_accB at 0x400 + (r*32 + (c&~3))
    r3 -> ALU0.A ; IMM(3) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A ; IMM(3) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(next_c) -> GCU0.TRIG_JUMP

    r2 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL # r * 32
    r3 -> ALU0.A ; IMM(-4) -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> ALU1.A ; ALU0.RES -> ALU1.TRIG_ADD
    NOP
    ALU1.RES -> r11                     # byte offset
    r11 -> ALU0.A ; IMM(0x400) -> ALU0.TRIG_ADD
    r11 -> LSU0.ADDR ; r4 -> LSU0.WDATA
    ALU0.RES -> LSU1.ADDR ; r5 -> LSU1.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    IMM(0) -> LSU1.TRIG_ST_W
    IMM(0) -> r4
    IMM(0) -> r5

next_c:
    r3 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r3
    r3 -> ALU0.A ; IMM(32) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(init_c) -> GCU0.TRIG_JUMP

    r2 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2
    r2 -> ALU0.A ; IMM(32) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(init_r) -> GCU0.TRIG_JUMP

    # Compute 32x32 GEMM using 8-word DOT8 inner loop
    IMM(0) -> r2                        # r = 0
gemm_r:
    r2 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r12                   # baseA = r * 32
    IMM(0) -> r3                        # c = 0
gemm_c:
    r3 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x400) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r13                     # baseB = 0x400 + c * 32
    IMM(0) -> r14                       # acc = 0
    IMM(0) -> r15                       # k_word = 0 (0..28 step 4)

gemm_k:
    r12 -> LSU0.ADDR ; r13 -> LSU1.ADDR
    r15 -> LSU0.TRIG_LD_W
    r15 -> LSU1.TRIG_LD_W ; r15 -> ALU1.A ; IMM(4) -> ALU1.TRIG_ADD
    NOP
    LSU0.RDATA -> r16
    r16 -> MUL0.A
    LSU1.RDATA -> MUL0.TRIG_DOT ; ALU1.RES -> r15
    NOP
    NOP
    MUL0.RES -> ALU0.A ; r14 -> ALU0.TRIG_ADD
    r15 -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_EQ
    ALU0.RES -> r14
    NOP
    Z? IMM(gemm_k) -> GCU0.TRIG_JUMP

    # chk = bench_mix32(chk, acc)
    r1 -> ALU0.A ; r14 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r24 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> r8
    SHIFT0.RES -> ALU0.A ; r8 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r1

    r3 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r3
    r3 -> ALU0.A ; IMM(32) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(gemm_c) -> GCU0.TRIG_JUMP

    r2 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2
    r2 -> ALU0.A ; IMM(32) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(gemm_r) -> GCU0.TRIG_JUMP
    HALT
