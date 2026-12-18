# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: int8_gemm8x8
# Uses packed 4xINT8 DOT8 (MUL0.TRIG_DOT) + dual-LSU DMEM storage
# Expected golden checksum in r1: 0x53E18282

start:
    # Pre-pack 8 rows of A (2 words/row at DMEM 0x000..0x03F) and 8 cols of B (2 words/col at DMEM 0x040..0x07F)
    IMM(0xCAFE0000) -> r1               # chk
    IMM(0x85EBCA6B) -> r24
    IMM(0) -> r2                        # r = 0

init_r:
    IMM(0) -> r3                        # c = 0
    IMM(0) -> r4                        # a_lo
    IMM(0) -> r5                        # a_hi
    IMM(0) -> r6                        # b_lo
    IMM(0) -> r7                        # b_hi

    # Pack 8 elements for row r of A and col r of B
    # A[r][c] = ((r*3 + c) & 0x1F) - 16
    # B[c][r] = ((c + r*5) & 0x1F) - 16
init_c:
    # valA = ((r*3 + c) & 0x1F) - 16
    r2 -> MUL0.A
    IMM(3) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    r3 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A
    IMM(0x1F) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A
    IMM(16) -> ALU0.TRIG_SUB
    NOP
    ALU0.RES -> ALU0.A
    IMM(0xFF) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r8                      # byte A[r][c]

    # valB = ((c + r*5) & 0x1F) - 16
    r2 -> MUL0.A
    IMM(5) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    r3 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A
    IMM(0x1F) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A
    IMM(16) -> ALU0.TRIG_SUB
    NOP
    ALU0.RES -> ALU0.A
    IMM(0xFF) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> r9                      # byte B[c][r]

    # shift = (c & 3) * 8
    r3 -> ALU0.A
    IMM(3) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> SHIFT0.A
    IMM(3) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r10                   # bit shift

    r8 -> SHIFT0.A
    r10 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r11                   # shifted A byte

    r9 -> SHIFT0.A
    r10 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r12                   # shifted B byte

    r3 -> ALU0.A
    IMM(4) -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    Z? IMM(pack_hi) -> GCU0.TRIG_JUMP

    r4 -> ALU0.A ; r6 -> ALU1.A
    r11 -> ALU0.TRIG_OR ; r12 -> ALU1.TRIG_OR
    NOP
    ALU0.RES -> r4
    ALU1.RES -> r6
    IMM(pack_next) -> GCU0.TRIG_JUMP

pack_hi:
    r5 -> ALU0.A ; r7 -> ALU1.A
    r11 -> ALU0.TRIG_OR ; r12 -> ALU1.TRIG_OR
    NOP
    ALU0.RES -> r5
    ALU1.RES -> r7

pack_next:
    r3 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r3
    r3 -> ALU0.A
    IMM(8) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(init_c) -> GCU0.TRIG_JUMP

    # Store A[r] (lo, hi) at r*8, r*8+4 and B_col[r] (lo, hi) at 0x40 + r*8, 0x44 + r*8
    r2 -> SHIFT0.A
    IMM(3) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r13                   # base = r * 8
    r13 -> LSU0.ADDR ; r4 -> LSU0.WDATA
    r13 -> ALU0.A ; IMM(0x40) -> ALU0.TRIG_ADD
    IMM(0) -> LSU0.TRIG_ST_W
    ALU0.RES -> r14                     # 0x40 + r*8
    r14 -> LSU1.ADDR ; r6 -> LSU1.WDATA
    r13 -> LSU0.ADDR ; r5 -> LSU0.WDATA
    IMM(0) -> LSU1.TRIG_ST_W
    IMM(4) -> LSU0.TRIG_ST_W
    r14 -> LSU1.ADDR ; r7 -> LSU1.WDATA
    IMM(4) -> LSU1.TRIG_ST_W

    r2 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2
    r2 -> ALU0.A
    IMM(8) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(init_r) -> GCU0.TRIG_JUMP

    # Compute C[r][c] = dot8(A_lo[r], B_lo[c]) + dot8(A_hi[r], B_hi[c]) & mix into chk
    IMM(0) -> r2                        # r = 0
gemm_r:
    r2 -> SHIFT0.A
    IMM(3) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_LD_W
    IMM(4) -> LSU0.TRIG_LD_W            # overlap next load!
    NOP
    LSU0.RDATA -> r4                    # A_lo[r]
    NOP
    LSU0.RDATA -> r5                    # A_hi[r]

    IMM(0) -> r3                        # c = 0
gemm_c:
    r3 -> SHIFT0.A
    IMM(3) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A
    IMM(0x40) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> LSU1.ADDR
    IMM(0) -> LSU1.TRIG_LD_W
    IMM(4) -> LSU1.TRIG_LD_W
    NOP
    LSU1.RDATA -> r6                    # B_lo[c]
    r4 -> MUL0.A
    r6 -> MUL0.TRIG_DOT
    LSU1.RDATA -> r7                    # B_hi[c]
    r5 -> MUL0.A
    r7 -> MUL0.TRIG_DOT
    NOP
    MUL0.RES -> r15                     # dot_lo
    NOP
    MUL0.RES -> ALU0.A
    r15 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r15                     # C[r][c]

    # chk = bench_mix32(chk, C[r][c])
    r1 -> ALU0.A
    r15 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r24 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> r8
    SHIFT0.RES -> ALU0.A
    r8 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r1

    r3 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r3
    r3 -> ALU0.A
    IMM(8) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(gemm_c) -> GCU0.TRIG_JUMP

    r2 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2
    r2 -> ALU0.A
    IMM(8) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(gemm_r) -> GCU0.TRIG_JUMP
    HALT
