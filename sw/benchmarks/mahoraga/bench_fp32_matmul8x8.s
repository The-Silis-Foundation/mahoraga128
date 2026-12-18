# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: fp32_matmul8x8 (Exact IEEE-754 Soft-Float Bit-Bang)
# Uses SHIFT0 (CLZ, BEXT, BINS, SLL, SRL), MUL0 (MUL, MULHU), and dual ALU_SWAR.
# Expected golden checksum in r1: 0x8FA985FD

start:
    # Store 8 FP32 constants at DMEM 0x000..0x01C
    IMM(0x000) -> LSU0.ADDR
    IMM(0x3F800000) -> LSU0.WDATA
    IMM(0x00) -> LSU0.TRIG_ST_W
    IMM(0x3FC00000) -> LSU0.WDATA
    IMM(0x04) -> LSU0.TRIG_ST_W
    IMM(0xBF400000) -> LSU0.WDATA
    IMM(0x08) -> LSU0.TRIG_ST_W
    IMM(0x40200000) -> LSU0.WDATA
    IMM(0x0C) -> LSU0.TRIG_ST_W
    IMM(0xBE800000) -> LSU0.WDATA
    IMM(0x10) -> LSU0.TRIG_ST_W
    IMM(0x3E800000) -> LSU0.WDATA
    IMM(0x14) -> LSU0.TRIG_ST_W
    IMM(0xC0000000) -> LSU0.WDATA
    IMM(0x18) -> LSU0.TRIG_ST_W
    IMM(0x3F000000) -> LSU0.WDATA
    IMM(0x1C) -> LSU0.TRIG_ST_W

    IMM(0xF7540000) -> r1               # chk
    IMM(0x85EBCA6B) -> r30
    IMM(0) -> r2                        # r = 0

loop_r:
    IMM(0) -> r3                        # c = 0
loop_c:
    IMM(0) -> r4                        # acc = 0.0
    IMM(0) -> r5                        # k = 0
loop_k:
    # a = vals[(r+k)&7], b = vals[(k*3+c)&7]
    r2 -> ALU0.A ; r5 -> ALU0.TRIG_ADD
    r5 -> MUL0.A
    IMM(3) -> MUL0.TRIG_MUL
    NOP
    ALU0.RES -> ALU0.A ; IMM(7) -> ALU0.TRIG_AND
    MUL0.RES -> ALU1.A ; r3 -> ALU1.TRIG_ADD
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    ALU1.RES -> ALU1.A ; IMM(7) -> ALU1.TRIG_AND
    SHIFT0.RES -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_LD_W
    ALU1.RES -> r7
    r7 -> SHIFT0.A
    IMM(2) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> LSU1.ADDR
    IMM(0) -> LSU1.TRIG_LD_W
    LSU0.RDATA -> r6                    # a
    NOP
    LSU1.RDATA -> r7                    # b

    # --- Bit-bang IEEE-754 sf_mul(r6, r7) -> r8 ---
    r6 -> ALU0.A ; r7 -> ALU0.TRIG_XOR
    r6 -> SHIFT0.A ; IMM(0x217) -> SHIFT0.TRIG_BEXT # ea: off=23, wid=8 -> (8<<6)|23=0x217
    IMM(0x80000000) -> r9
    ALU0.RES -> ALU0.A ; r9 -> ALU0.TRIG_AND
    SHIFT0.RES -> r11                   # ea
    r7 -> SHIFT0.A ; IMM(0x217) -> SHIFT0.TRIG_BEXT
    ALU0.RES -> r10                     # s = (sa ^ sb) << 31
    SHIFT0.RES -> r12                   # eb
    r11 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r12 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ
    NOP
    NZ? r10 -> r8
    NZ? IMM(mul_done) -> GCU0.TRIG_JUMP
    r12 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r10 -> r8
    NZ? IMM(mul_done) -> GCU0.TRIG_JUMP

    # ma = (r6 & 0x7FFFFF) | 0x800000, mb = (r7 & 0x7FFFFF) | 0x800000
    IMM(0x7FFFFF) -> r9
    IMM(0x800000) -> r13
    r6 -> ALU0.A ; r9 -> ALU0.TRIG_AND
    r7 -> ALU1.A ; r9 -> ALU1.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A ; r13 -> ALU0.TRIG_OR
    ALU1.RES -> ALU1.A ; r13 -> ALU1.TRIG_OR
    NOP
    ALU0.RES -> r14                     # ma
    ALU1.RES -> r15                     # mb
    r14 -> MUL0.A
    r15 -> MUL0.TRIG_MULHU
    NOP
    NOP
    MUL0.RES -> r16                     # prod_hi = prod >> 32
    r14 -> MUL0.A
    r15 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> r17                     # prod_lo = prod & 0xFFFFFFFF

    # exp = ea + eb - 127
    r11 -> ALU0.A ; r12 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A ; IMM(127) -> ALU0.TRIG_SUB
    NOP
    ALU0.RES -> r18                     # exp

    # check (prod_hi >> 15) & 1 (bit 47 of prod)
    r16 -> SHIFT0.A ; IMM(0x04F) -> SHIFT0.TRIG_BEXT # bit 15: (1<<6)|15 = 0x4F
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(mul_norm0) -> GCU0.TRIG_JUMP

    # bit 47 == 1: exp++, mant = (prod_hi << 8) | (prod_lo >> 24), guard=(prod_lo>>23)&1, sticky=(prod_lo&0x7FFFFF)!=0
    r18 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    r16 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL
    ALU0.RES -> r18
    SHIFT0.RES -> r19
    r17 -> SHIFT0.A ; IMM(24) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; r19 -> ALU0.TRIG_OR
    r17 -> SHIFT0.A ; IMM(0x057) -> SHIFT0.TRIG_BEXT # guard = bit 23
    ALU0.RES -> r19                     # mant
    SHIFT0.RES -> r20                   # guard
    r17 -> ALU0.A ; r9 -> ALU0.TRIG_AND # sticky_bits = prod_lo & 0x7FFFFF
    NOP
    IMM(mul_round) -> GCU0.TRIG_JUMP

mul_norm0:
    # bit 47 == 0: mant = (prod_hi << 9) | (prod_lo >> 23), guard=(prod_lo>>22)&1, sticky=(prod_lo&0x3FFFFF)!=0
    r16 -> SHIFT0.A ; IMM(9) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r19
    r17 -> SHIFT0.A ; IMM(23) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; r19 -> ALU0.TRIG_OR
    r17 -> SHIFT0.A ; IMM(0x056) -> SHIFT0.TRIG_BEXT # guard = bit 22
    ALU0.RES -> r19                     # mant
    SHIFT0.RES -> r20                   # guard
    IMM(0x3FFFFF) -> r21
    r17 -> ALU0.A ; r21 -> ALU0.TRIG_AND

mul_round:
    NOP
    # Z=1 if sticky==0, Z=0 if sticky!=0
    Z? IMM(mul_chk_even) -> GCU0.TRIG_JUMP
    IMM(1) -> r21
    IMM(mul_chk_guard) -> GCU0.TRIG_JUMP
mul_chk_even:
    IMM(0) -> r21
mul_chk_guard:
    r20 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(mul_pack) -> GCU0.TRIG_JUMP
    r21 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(mul_inc) -> GCU0.TRIG_JUMP
    r19 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    NOP
    NOP
    NZ? IMM(mul_pack) -> GCU0.TRIG_JUMP
mul_inc:
    r19 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r19
    IMM(0x1000000) -> r21
    r19 -> ALU0.A ; r21 -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    NZ? IMM(mul_pack) -> GCU0.TRIG_JUMP
    r19 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL
    r18 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    SHIFT0.RES -> r19
    ALU0.RES -> r18

mul_pack:
    r19 -> ALU0.A ; r9 -> ALU0.TRIG_AND
    r18 -> SHIFT0.A ; IMM(23) -> SHIFT0.TRIG_SLL
    ALU0.RES -> ALU0.A ; r10 -> ALU0.TRIG_OR
    SHIFT0.RES -> r22
    ALU0.RES -> ALU0.A ; r22 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> r8                      # r8 = sf_mul(a, b)

mul_done:
    # --- Bit-bang IEEE-754 sf_add(r4=acc, r8=prod) -> r4 ---
    r4 -> SHIFT0.A ; IMM(0x217) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> r11                   # ea
    r8 -> SHIFT0.A ; IMM(0x217) -> SHIFT0.TRIG_BEXT
    NOP
    SHIFT0.RES -> r12                   # eb
    r11 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? r8 -> r4
    NZ? IMM(add_done) -> GCU0.TRIG_JUMP
    r12 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(add_done) -> GCU0.TRIG_JUMP

    # Ensure |r4| >= |r8|
    IMM(0x7FFFFFFF) -> r21
    r4 -> ALU0.A ; r21 -> ALU0.TRIG_AND
    r8 -> ALU1.A ; r21 -> ALU1.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A ; ALU1.RES -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    Z? IMM(add_noswap) -> GCU0.TRIG_JUMP
    r4 -> r22
    r8 -> r4
    r22 -> r8
    r11 -> r22
    r12 -> r11
    r22 -> r12

add_noswap:
    IMM(0x80000000) -> r9
    r4 -> ALU0.A ; r9 -> ALU0.TRIG_AND
    r8 -> ALU1.A ; r9 -> ALU1.TRIG_AND
    ALU0.RES -> r10                     # sa << 31
    ALU1.RES -> r23                     # sb << 31
    IMM(0x7FFFFF) -> r9
    IMM(0x800000) -> r13
    r4 -> ALU0.A ; r9 -> ALU0.TRIG_AND
    r8 -> ALU1.A ; r9 -> ALU1.TRIG_AND
    NOP
    ALU0.RES -> ALU0.A ; r13 -> ALU0.TRIG_OR
    ALU1.RES -> ALU1.A ; r13 -> ALU1.TRIG_OR
    NOP
    ALU0.RES -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r14                   # ma = ((a&7FFFFF)|800000)<<3
    ALU1.RES -> r22
    r22 -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SLL
    r11 -> ALU0.A ; r12 -> ALU0.TRIG_SUB # diff = ea - eb
    SHIFT0.RES -> r15                   # mb
    ALU0.RES -> r16                     # diff

    # Align mb by diff
    r16 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(add_aligned) -> GCU0.TRIG_JUMP
    r16 -> ALU0.A ; IMM(27) -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    NZ? IMM(add_small_diff) -> GCU0.TRIG_JUMP
    IMM(1) -> r15
    IMM(add_aligned) -> GCU0.TRIG_JUMP

add_small_diff:
    IMM(1) -> SHIFT0.A ; r16 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_SUB
    r15 -> SHIFT0.A ; r16 -> SHIFT0.TRIG_SRL
    ALU0.RES -> ALU0.A ; r15 -> ALU0.TRIG_AND # lost = mb & ((1<<diff)-1)
    SHIFT0.RES -> r15                   # mb >> diff
    Z? IMM(add_aligned) -> GCU0.TRIG_JUMP
    r15 -> ALU0.A ; IMM(1) -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> r15

add_aligned:
    r10 -> ALU0.A ; r23 -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(add_sub) -> GCU0.TRIG_JUMP

    # sa == sb: res_m = ma + mb
    r14 -> ALU0.A ; r15 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r17                     # res_m
    r17 -> SHIFT0.A ; IMM(0x05B) -> SHIFT0.TRIG_BEXT # bit 27: (1<<6)|27 = 0x5B
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(add_round) -> GCU0.TRIG_JUMP
    r17 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    r17 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL
    ALU0.RES -> r22
    SHIFT0.RES -> ALU0.A ; r22 -> ALU0.TRIG_OR
    r11 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    ALU0.RES -> r17
    ALU1.RES -> r11
    IMM(add_round) -> GCU0.TRIG_JUMP

add_sub:
    r14 -> ALU0.A ; r15 -> ALU0.TRIG_SUB
    NOP
    ALU0.RES -> r17
    r17 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(add_sub_nz) -> GCU0.TRIG_JUMP
    IMM(0) -> r4
    IMM(add_done) -> GCU0.TRIG_JUMP

add_sub_nz:
    # Normalize using CLZ!
    r17 -> SHIFT0.A ; IMM(0) -> SHIFT0.TRIG_CLZ
    NOP
    SHIFT0.RES -> r18                   # lz
    r18 -> ALU0.A ; IMM(5) -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    NZ? IMM(add_round) -> GCU0.TRIG_JUMP
    r18 -> ALU0.A ; IMM(5) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(add_round) -> GCU0.TRIG_JUMP
    r18 -> ALU0.A ; IMM(5) -> ALU0.TRIG_SUB # sh = lz - 5
    NOP
    ALU0.RES -> r19
    r17 -> SHIFT0.A ; r19 -> SHIFT0.TRIG_SLL
    r11 -> ALU0.A ; r19 -> ALU0.TRIG_SUB
    SHIFT0.RES -> r17
    ALU0.RES -> r11

add_round:
    r17 -> ALU0.A ; IMM(7) -> ALU0.TRIG_AND # grs
    r17 -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SRL # mant
    ALU0.RES -> r18                     # grs
    SHIFT0.RES -> r19                   # mant
    IMM(4) -> ALU0.A ; r18 -> ALU0.TRIG_CMP_LTU # 4 < grs -> grs > 4
    NOP
    NOP
    NZ? IMM(add_inc) -> GCU0.TRIG_JUMP
    r18 -> ALU0.A ; IMM(4) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(add_pack) -> GCU0.TRIG_JUMP
    r19 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    NOP
    NOP
    Z? IMM(add_pack) -> GCU0.TRIG_JUMP

add_inc:
    r19 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r19
    IMM(0x1000000) -> r21
    r19 -> ALU0.A ; r21 -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    NZ? IMM(add_pack) -> GCU0.TRIG_JUMP
    r19 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL
    r11 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    SHIFT0.RES -> r19
    ALU0.RES -> r11

add_pack:
    r19 -> ALU0.A ; r9 -> ALU0.TRIG_AND
    r11 -> SHIFT0.A ; IMM(23) -> SHIFT0.TRIG_SLL
    ALU0.RES -> ALU0.A ; r10 -> ALU0.TRIG_OR
    SHIFT0.RES -> r22
    ALU0.RES -> ALU0.A ; r22 -> ALU0.TRIG_OR
    NOP
    ALU0.RES -> r4                      # acc = sf_add(acc, prod)

add_done:
    r5 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r5
    r5 -> ALU0.A ; IMM(8) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(loop_k) -> GCU0.TRIG_JUMP

    # chk = bench_mix32(chk, acc)
    r1 -> ALU0.A ; r4 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r30 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> r22
    SHIFT0.RES -> ALU0.A ; r22 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r1

    r3 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r3
    r3 -> ALU0.A ; IMM(8) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(loop_c) -> GCU0.TRIG_JUMP

    r2 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2
    r2 -> ALU0.A ; IMM(8) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(loop_r) -> GCU0.TRIG_JUMP
    HALT
