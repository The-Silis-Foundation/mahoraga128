# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: swar_fir16 (2x16 FIR dot-product)
# Expected golden checksum in r1: 0x3B8038A1

start:
    IMM(0x87654321) -> r1               # chk
    IMM(0) -> r2                        # i = 0
    IMM(0xFFF70011) -> r20              # packed coeffs (c1=-9=0xFFF7, c0=17=0x0011)
    IMM(0x85EBCA6B) -> r21

loop:
    # x0 = ((i * 13) & 0xFF) - 64, x1 = ((i * 29) & 0xFF) - 64
    r2 -> MUL0.A
    IMM(13) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND
    r2 -> MUL0.A
    IMM(29) -> MUL0.TRIG_MUL
    NOP
    ALU0.RES -> ALU1.A ; IMM(64) -> ALU1.TRIG_SUB
    MUL0.RES -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND
    ALU1.RES -> r3                      # x0
    ALU0.RES -> ALU1.A ; IMM(64) -> ALU1.TRIG_SUB
    NOP
    ALU1.RES -> r4                      # x1

    # y = x0*17 + x1*(-9) using MUL0.TRIG_MAC
    # Reset MAC? Wait: MAC accumulates in acc_reg! So use MUL + ADD for exact stateless FIR!
    r3 -> MUL0.A
    IMM(17) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> r5
    r4 -> MUL0.A
    IMM(-9) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A ; r5 -> ALU0.TRIG_ADD
    r2 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    ALU0.RES -> r6                      # y
    ALU1.RES -> r2                      # i++

    # chk = bench_mix32(chk, y)
    r1 -> ALU0.A ; r6 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r21 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> r7
    SHIFT0.RES -> ALU0.A ; r7 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r1

    r2 -> ALU0.A ; IMM(32) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(loop) -> GCU0.TRIG_JUMP
    HALT
