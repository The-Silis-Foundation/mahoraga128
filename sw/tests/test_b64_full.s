# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0.7 - Full 4-Bus Compact (G_BUNDLE_W=64) ISA & Memory Lockstep Test
# Exercises: MARCH_CFG0..3, ALU0, SHIFT0, MUL0, GCU0 (JUMP/branch),
#            LSU0 word/half/byte stores (LSU0.WDATA) and loads to DMEM.
# =============================================================================

    # 1. Read MARCH_CFG0 (0x4A) & MARCH_CFG3 (0x4D)
    IMM(0x4A) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r1
    IMM(0x4D) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r2

    # 2. ALU0 + SHIFT0 + MUL0 compute
    IMM(0x1234) -> r3
    IMM(0x5678) -> r4
    r3 -> ALU0.A
    r4 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r5

    r3 -> SHIFT0.A
    IMM(4) -> r11                # offset 4 / shift amount 4
    r11 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r6

    r3 -> MUL0.A
    IMM(3) -> r17
    r17 -> MUL0.TRIG_MUL
    NOP
    MUL0.RES -> r7

    # 3. LSU0 word, halfword, byte stores & loads via remapped BUS1/BUS3
    IMM(0) -> r10                # offset 0
    IMM(8) -> r12                # offset 8
    IMM(12) -> r13               # offset 12
    IMM(0) -> LSU0.ADDR

    r5 -> LSU0.WDATA
    r10 -> LSU0.TRIG_ST_W        # dmem[0] = 0x68AC
    r6 -> LSU0.WDATA
    r11 -> LSU0.TRIG_ST_H        # dmem[1] = 0x2340 (half)
    r7 -> LSU0.WDATA
    r12 -> LSU0.TRIG_ST_B        # dmem[2] = 0x9C (byte)

    r10 -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r14            # expect 0x68AC

    r11 -> LSU0.TRIG_LD_HU
    NOP
    NOP
    LSU0.RDATA -> r15            # expect 0x2340

    r12 -> LSU0.TRIG_LD_BU
    NOP
    NOP
    LSU0.RDATA -> r16            # expect 0x9C

    # 4. Conditional branch + JUMP verification
    r14 -> ALU0.A
    r5 -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0? IMM(ok_path) -> GCU0.TRIG_JUMP
    IMM(0xBAD0) -> r20
    IMM(done) -> GCU0.TRIG_JUMP
    NOP

ok_path:
    IMM(0xCAFE) -> r20
    r20 -> LSU0.WDATA
    r13 -> LSU0.TRIG_ST_W        # dmem[3] = 0xCAFE

done:
    # Store final pass checksum into dmem[0] = r1 ^ r2 ^ r14 ^ r15 ^ r16 ^ r20
    r1 -> ALU0.A
    r2 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> ALU0.A
    r14 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> ALU0.A
    r15 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> ALU0.A
    r16 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> ALU0.A
    r20 -> ALU0.TRIG_XOR
    NOP
    ALU0.RES -> LSU0.WDATA
    r10 -> LSU0.TRIG_ST_W
    HALT
