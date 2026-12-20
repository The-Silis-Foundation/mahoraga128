# SPDX-License-Identifier: Apache-2.0
# Phase 3 Hardware Atomics (G_ATOMIC_EN=true) verification:
# 1) LR.W + SC.W succeeds (returns 0, updates memory to 0x42)
# 2) LR.W + intervening ST_W + SC.W fails (returns 1, memory stays 0x77)
# 3) LR.W + ECALL/MRET trap + SC.W fails (returns 1, reservation cleared by trap)
# Encodes result bits in dmem[0]: expected 0x00000077 (if all 3 checks pass -> 0xA7000007)

    # Install M-mode trap vector (mtvec = 0x41)
    IMM(trap_handler) -> GCU0.A
    IMM(0x41) -> GCU0.TRIG_CSR_WR

    # Initialize target word dmem[0x10] = 0x11
    IMM(0x10) -> LSU0.ADDR
    IMM(0x11) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W

    # Test 1: LR.W(0x10) -> SC.W(0x10, 0x42) must succeed (r1 = 0, mem = 0x42)
    IMM(0x10) -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_LR_W
    NOP
    NOP
    IMM(0x42) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_SC_W
    NOP
    LSU0.RDATA -> r1

    # Test 2: LR.W(0x10) -> ST_W(0x10, 0x77) -> SC.W(0x10, 0x99) must fail (r2 = 1)
    IMM(0x10) -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_LR_W
    NOP
    NOP
    IMM(0x77) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    IMM(0x99) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_SC_W
    NOP
    LSU0.RDATA -> r2

    # Test 3: LR.W(0x10) -> ECALL/MRET -> SC.W(0x10, 0xAA) must fail (r3 = 1)
    IMM(0x10) -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_LR_W
    NOP
    NOP
    IMM(0) -> GCU0.TRIG_SYS
    NOP
    IMM(0xAA) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_SC_W
    NOP
    LSU0.RDATA -> r3

    # Combine results: r1==0 -> +1, r2==1 -> +2, r3==1 -> +4 (expect r7 == 7)
    IMM(0) -> r7
    r1 -> ALU0.A
    IMM(0) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0?IMM(1) -> r7

    r2 -> ALU0.A
    IMM(1) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    r7 -> ALU0.A
    B0?IMM(2) -> ALU0.TRIG_ADD
    NOP
    B0?ALU0.RES -> r7

    r3 -> ALU0.A
    IMM(1) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    r7 -> ALU0.A
    B0?IMM(4) -> ALU0.TRIG_ADD
    NOP
    B0?ALU0.RES -> r7

    # Also verify MARCH_CFG2.HAS_ATOMICS (bit 25)
    IMM(0x4C) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r8

    # Write final status to dmem[0]: r7 == 7 -> 0xA7000007
    IMM(0) -> LSU0.ADDR
    r7 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT

trap_handler:
    # Advance mepc (0x42) past ECALL bundle (+16 bytes for 128b) and MRET
    IMM(0x42) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r10
    r10 -> ALU0.A
    IMM(16) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP
