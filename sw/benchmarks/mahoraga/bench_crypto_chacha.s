# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: crypto_chacha (ChaCha20 quarter-round mixing)
# Expected golden checksum in r1: 0x9F8E8DF5

start:
    IMM(0x61707865) -> r2               # a
    IMM(0x3320646E) -> r3               # b
    IMM(0x79622D32) -> r4               # c
    IMM(0x6B206574) -> r5               # d
    IMM(20) -> r6                       # i = 20
    IMM(0x85EBCA6B) -> r20

loop:
    # Step 1: a += b; d ^= a; d = ROL(d, 16)
    r2 -> ALU0.A ; r3 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2                      # a
    r5 -> ALU0.A ; r2 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> SHIFT0.A ; IMM(16) -> SHIFT0.TRIG_ROL
    NOP
    SHIFT0.RES -> r5                    # d

    # Step 2: c += d; b ^= c; b = ROL(b, 12)
    r4 -> ALU0.A ; r5 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r4                      # c
    r3 -> ALU0.A ; r4 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_ROL
    NOP
    SHIFT0.RES -> r3                    # b

    # Step 3: a += b; d ^= a; d = ROL(d, 8)
    r2 -> ALU0.A ; r3 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2                      # a
    r5 -> ALU0.A ; r2 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_ROL
    NOP
    SHIFT0.RES -> r5                    # d

    # Step 4: c += d; b ^= c; b = ROL(b, 7); i-- in parallel!
    r4 -> ALU0.A ; r5 -> ALU0.TRIG_ADD
    r6 -> ALU1.A ; IMM(1) -> ALU1.TRIG_SUB
    ALU0.RES -> r4                      # c
    r3 -> ALU0.A ; r4 -> ALU0.TRIG_XOR
    ALU1.RES -> r6                      # i--
    ALU0.RES -> SHIFT0.A ; IMM(7) -> SHIFT0.TRIG_ROL
    NOP
    SHIFT0.RES -> r3                    # b

    r6 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(loop) -> GCU0.TRIG_JUMP

    # return bench_mix32(a ^ b, c ^ d) -> r1
    r2 -> ALU0.A ; r3 -> ALU0.TRIG_XOR
    r4 -> ALU1.A ; r5 -> ALU1.TRIG_XOR
    NOP
    ALU0.RES -> r7
    ALU1.RES -> ALU0.A ; r7 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r20 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> r8
    SHIFT0.RES -> ALU0.A ; r8 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r1
    HALT
