# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: swar_pixel_blend
# Expected golden checksum in r1: 0x28ECB71A

start:
    IMM(0x12345678) -> r1               # chk
    IMM(0) -> r2                        # i = 0
    IMM(0x70605040) -> r20
    IMM(0x01010101) -> r21
    IMM(0x20304050) -> r22
    IMM(0x00020103) -> r23
    IMM(0x85EBCA6B) -> r24

loop:
    # p0 = 0x70605040 + i * 0x01010101
    # p1 = 0x20304050 ^ (i * 0x00020103)
    r2 -> MUL0.A
    r21 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    r20 -> ALU0.TRIG_ADD
    r2 -> MUL0.A
    r23 -> MUL0.TRIG_MUL
    NOP
    ALU0.RES -> r3                      # p0
    MUL0.RES -> ALU1.A
    r22 -> ALU1.TRIG_XOR
    NOP
    ALU1.RES -> r4                      # p1

    # blended = LANE=4x8 ADD_SAT(p0, p1)
    r3 -> ALU0.A
    LANE=4x8 ; r4 -> ALU0.TRIG_ADD_SAT
    r2 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD  # i + 1 in parallel!
    ALU0.RES -> r5                      # blended
    ALU1.RES -> r2                      # i++

    # chk = bench_mix32(chk, blended)
    r1 -> ALU0.A
    r5 -> ALU0.TRIG_XOR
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

    r2 -> ALU0.A
    IMM(64) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(loop) -> GCU0.TRIG_JUMP
    HALT
