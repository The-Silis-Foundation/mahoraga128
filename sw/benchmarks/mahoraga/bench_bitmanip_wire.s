# SPDX-License-Identifier: Apache-2.0
# Native Mahoraga v0 Kernel: bitmanip_wire
# Expected golden checksum in r1: 0x9A3321D4

start:
    IMM(0xFFFFFFFF) -> r2               # crc = 0xFFFFFFFF
    IMM(0) -> r3                        # gathered = 0
    IMM(0) -> r4                        # i = 0
    IMM(0xA5A50000) -> r20
    IMM(0x01010101) -> r21
    IMM(0x0F0F00FF) -> r22
    IMM(0x85EBCA6B) -> r23
    IMM(0xEDB88320) -> r24

loop:
    # word = 0xA5A50000 ^ (i * 0x01010101)
    r4 -> MUL0.A
    r21 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> ALU0.A
    r20 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r5                      # r5 = word

    # fields = mhg_pext(word, 0x0F0F00FF)
    r5 -> SHIFT0.A
    r22 -> SHIFT0.TRIG_PEXT
    # crc ^= (word & 0xFF)
    r5 -> ALU0.A
    IMM(0xFF) -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> r6                    # r6 = fields (3-cycle PEXT)
    ALU0.RES -> ALU1.A
    r2 -> ALU1.TRIG_XOR
    NOP
    ALU1.RES -> r2                      # crc ^= (word & 0xFF)

    # gathered = bench_mix32(gathered, fields)
    r3 -> ALU0.A
    r6 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r23 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A
    IMM(13) -> SHIFT0.TRIG_SRL
    MUL0.RES -> r8
    SHIFT0.RES -> ALU0.A
    r8 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> r3                      # gathered

    # 8-bit CRC loop
    IMM(8) -> r7
crc_bit:
    r2 -> ALU0.A ; r2 -> SHIFT0.A
    IMM(1) -> ALU0.TRIG_AND ; IMM(1) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r8                    # crc >> 1
    NZ? r8 -> ALU0.A
    NZ? r24 -> ALU0.TRIG_XOR
    NZ? IMM(crc_next) -> GCU0.TRIG_JUMP
    r8 -> r2
    IMM(crc_cnt) -> GCU0.TRIG_JUMP
crc_next:
    NOP
    ALU0.RES -> r2
crc_cnt:
    r7 -> ALU1.A
    IMM(1) -> ALU1.TRIG_SUB
    NOP
    ALU1.RES -> r7
    NOP
    NZ? IMM(crc_bit) -> GCU0.TRIG_JUMP

    # i++, loop if i < 64
    r4 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r4
    r4 -> ALU0.A
    IMM(64) -> ALU0.TRIG_CMP_EQ
    NOP
    NOP
    Z? IMM(loop) -> GCU0.TRIG_JUMP

    # return bench_mix32(crc ^ 0xFFFFFFFF, gathered) -> r1
    r2 -> ALU0.A
    IMM(0xFFFFFFFF) -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> ALU0.A
    r3 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> MUL0.A
    r23 -> MUL0.TRIG_MUL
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
