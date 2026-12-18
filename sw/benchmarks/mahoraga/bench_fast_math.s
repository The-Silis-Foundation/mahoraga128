# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: fast_math (MUL/DIV/MOD, integer sqrt, Horner)
# Expected golden checksum in r1: 0xF87F43EC

start:
    IMM(0x2468ACE0) -> r1               # chk
    IMM(1) -> r2                        # i = 1
    IMM(0x85EBCA6B) -> r20

loop:
    # n = 100000 + i * 7919 -> r3
    r2 -> MUL0.A
    IMM(7919) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    IMM(100000) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r3                      # n

    # d = 17 + (i & 7) * 13 -> r4
    r2 -> ALU0.A
    IMM(7) -> ALU0.TRIG_AND
    NOP
    ALU0.RES -> MUL0.A
    IMM(13) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    IMM(17) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r4                      # d

    # q = n / d, r = n % d (32-cycle iterative divider + 2-cycle reg I/O = 34 cycles)
    r3 -> MUL0.A
    r4 -> MUL0.TRIG_DIVU
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    NOP
    NOP
    MUL0.RES -> r5                      # q

    r3 -> MUL0.A
    r4 -> MUL0.TRIG_REMU
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    NOP
    NOP
    MUL0.RES -> r6                      # r

    # isqrt(n): x=r3, res=r7, bit=r8=0x10000
    r3 -> r9                            # x
    IMM(0) -> r7                        # res
    IMM(0x10000) -> r8                  # bit

sqrt_adj:
    r9 -> ALU0.A ; r8 -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    Z? IMM(sqrt_loop) -> GCU0.TRIG_JUMP
    r8 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r8
    IMM(sqrt_adj) -> GCU0.TRIG_JUMP

sqrt_loop:
    r8 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    NZ? IMM(sqrt_done) -> GCU0.TRIG_JUMP

    # t = res + bit -> r10
    r7 -> ALU0.A ; r8 -> ALU0.TRIG_ADD
    r7 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL # res >> 1 in parallel!
    ALU0.RES -> r10                     # res + bit
    SHIFT0.RES -> r11                   # res >> 1

    # if x >= res + bit: x -= res + bit; res = (res >> 1) + bit
    r9 -> ALU0.A ; r10 -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    NZ? r11 -> r7
    NZ? IMM(sqrt_next) -> GCU0.TRIG_JUMP

    r9 -> ALU0.A ; r10 -> ALU0.TRIG_SUB
    r11 -> ALU1.A ; r8 -> ALU1.TRIG_ADD
    ALU0.RES -> r9
    ALU1.RES -> r7

sqrt_next:
    r8 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r8
    IMM(sqrt_loop) -> GCU0.TRIG_JUMP

sqrt_done:
    # Horner: p = ((3*i + 5)*i + 7)*i + 11
    r2 -> MUL0.A
    IMM(3) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    IMM(5) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> MUL0.A
    r2 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    IMM(7) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> MUL0.A
    r2 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    IMM(11) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r12                     # p

    # v = q ^ r ^ res ^ p
    r5 -> ALU0.A ; r6 -> ALU0.TRIG_XOR
    r7 -> ALU1.A ; r12 -> ALU1.TRIG_XOR
    ALU0.RES -> r13
    ALU1.RES -> ALU0.A ; r13 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r13

    # chk = bench_mix32(chk, v)
    r1 -> ALU0.A ; r13 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r20 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> r14
    SHIFT0.RES -> ALU0.A ; r14 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r1

    # i++, loop if i <= 16 (i != 17)
    r2 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2
    r2 -> ALU0.A ; IMM(17) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(loop) -> GCU0.TRIG_JUMP
    HALT
