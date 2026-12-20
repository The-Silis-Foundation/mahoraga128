# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0.7 - Hardware Topology Discovery Test (MARCH_CFG0..3 @ 0x4A..0x4D)
# Uses strictly BUS0..3, RF_A (r0..r31), and single-ALU moves so it runs
# identically on 8-bus 128-bit and 4-bus 64-bit compact configurations.
# =============================================================================

    # Read MARCH_CFG0 (0x4A) -> r1
    IMM(0x4A) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r1

    # Read MARCH_CFG1 (0x4B) -> r2
    IMM(0x4B) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r2

    # Read MARCH_CFG2 (0x4C) -> r3
    IMM(0x4C) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r3

    # Read MARCH_CFG3 (0x4D) -> r4 (expected 0x00000070 = ARCH_REV v0.7.0)
    IMM(0x4D) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r4

    # Verify ALU0 + immediate compare + BOOL_RF guard on both 64b and 128b bundles
    r4 -> ALU0.A
    IMM(0x0070) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0? IMM(1) -> r5
    NB0? IMM(0) -> r5

    HALT
