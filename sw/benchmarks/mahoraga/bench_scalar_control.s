# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: scalar_control
# Expected golden checksum in r1: 0x5E26A02F

start:
    IMM(0) -> r2                        # a = 0
    IMM(1) -> r3                        # b = 1
    IMM(0) -> r4                        # acc = 0
    IMM(32) -> r5                       # loop counter i = 32
    IMM(0x85EBCA6B) -> r20              # mix32 constant

loop:
    # next = a + b -> r6
    r2 -> ALU0.A
    r3 -> ALU0.TRIG_ADD
    r3 -> r2                            # a = b
    ALU0.RES -> r6
    r6 -> r3                            # b = next

    # check (next & 3) == 0
    r6 -> ALU0.A
    IMM(3) -> ALU0.TRIG_AND
    r6 -> SHIFT0.A
    IMM(1) -> SHIFT0.TRIG_SRL
    NOP
    NOP
    Z? SHIFT0.RES -> ALU0.A
    Z? r4 -> ALU0.TRIG_ADD
    Z? IMM(done_branch) -> GCU0.TRIG_JUMP

    # else check (next & 1) != 0
    r6 -> ALU1.A
    IMM(1) -> ALU1.TRIG_AND
    NOP
    NOP
    NZ? r4 -> ALU0.A
    NZ? r6 -> ALU0.TRIG_XOR
    NZ? IMM(done_branch) -> GCU0.TRIG_JUMP

    # else acc += 7
    r4 -> ALU0.A
    IMM(7) -> ALU0.TRIG_ADD

done_branch:
    NOP
    ALU0.RES -> r4                      # acc = result
    r5 -> ALU1.A
    IMM(1) -> ALU1.TRIG_SUB
    NOP
    ALU1.RES -> r5
    NOP
    NZ? IMM(loop) -> GCU0.TRIG_JUMP

    # bench_mix32(acc, b) -> r1
    r4 -> ALU0.A
    r3 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r20 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> r8
    SHIFT0.RES -> ALU0.A
    r8 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r1
    HALT
