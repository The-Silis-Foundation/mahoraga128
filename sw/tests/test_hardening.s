# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0 Hardening Test (sw/tests/test_hardening.s)
# Exercises:
#   1. Packed 5-bit-lane RF_IND simultaneous multi-port access
#   2. CSR_RF_SINK (0x03) enable/drop/zero-read & disable
#   3. FMT=10 (5-Move + 32b IMM) with BUS5 (LSU1) active
#   4. FMT=01 (8-Move Full-Bus) with IMM_LUT (4 and -1)
#   5. MUL_DIV exhaustive (MUL..REMU, div-by-zero, INT_MIN/-1)
#   6. SWAR cross-lane isolation (LANE=2x16, LANE=4x8)
# =============================================================================

start:
    # -------------------------------------------------------------------------
    # 1. Packed 5-bit-lane RF_IND simultaneous multi-port test
    #    rf_ind: RFW0=5 (r32+5=r37), RFR0=1 (r32+1=r33), RFR1=1 (r33+1=r34)
    #    packed = 5 | (1 << 5) | (1 << 10) = 0x0425
    # -------------------------------------------------------------------------
    IMM(0x00001000) -> r33
    IMM(0x00000234) -> r34
    IMM(0x0425) -> RF_IND
    # Single cycle: read r33 & r34 via indirect ports, trigger ALU0, write r37
    r32[ind] -> ALU0.A ; r33[ind] -> ALU0.TRIG_ADD ; IMM(0x55) -> r32[ind]
    NOP
    ALU0.RES -> r1                      # r1 = 0x1234
    r37 -> r2                           # r2 = 0x55

    # -------------------------------------------------------------------------
    # 2. CSR_RF_SINK (0x03) test: EN=1, IDX=32 (0x60)
    # -------------------------------------------------------------------------
    IMM(0x60) -> GCU0.A
    IMM(0x03) -> GCU0.TRIG_CSR_WR
    IMM(0xDEAD) -> r32                  # dropped by sink
    r32 -> r3                           # reads 0
    IMM(0) -> RF_IND
    IMM(0xBEEF) -> r32[ind]             # indirect write to r32 dropped
    r32[ind] -> r4                      # reads 0
    # Disable sink (EN=0, IDX=32 -> 0x20)
    IMM(0x20) -> GCU0.A
    IMM(0x03) -> GCU0.TRIG_CSR_WR
    IMM(0x1234) -> r32
    r32 -> r5                           # r5 = 0x1234

    # -------------------------------------------------------------------------
    # 3. FMT=10 (5-Move + 32b IMM) with BUS5 (LSU1) active
    # -------------------------------------------------------------------------
    IMM(0x00000120) -> LSU1.ADDR
    IMM(0xCAFEBABE) -> r6 ; IMM(0xCAFEBABE) -> LSU1.WDATA
    IMM(0) -> LSU1.TRIG_ST_W
    NOP
    IMM(0) -> LSU1.TRIG_LD_W
    NOP
    LSU1.RDATA -> r7                    # r7 = 0xCAFEBABE

    # -------------------------------------------------------------------------
    # 4. FMT=01 (8-Move Full-Bus) with IMM_LUT (4 and -1)
    # -------------------------------------------------------------------------
    IMM(4) -> ALU0.A ; r7 -> ALU1.A ; r7 -> SHIFT0.A ; r6 -> MUL0.A ; r6 -> LSU0.ADDR ; r7 -> LSU1.ADDR ; r6 -> GCU0.A ; r5 -> LSU0.WDATA
    IMM(-1) -> ALU0.TRIG_ADD ; r7 -> ALU1.A ; r7 -> SHIFT0.A ; r6 -> MUL0.A ; r6 -> LSU0.ADDR ; r7 -> LSU1.ADDR ; r6 -> GCU0.A ; r5 -> LSU0.WDATA
    NOP
    ALU0.RES -> r8                      # r8 = 4 + (-1) = 3

    # -------------------------------------------------------------------------
    # 5. MUL_DIV exhaustive (MUL..REMU + div-by-zero + INT_MIN/-1)
    # -------------------------------------------------------------------------
    IMM(0x80000005) -> r10
    IMM(0x00000003) -> r11
    r10 -> MUL0.A ; r11 -> MUL0.TRIG_MUL
    NOP
    MUL0.RES -> r12
    r10 -> MUL0.A ; r11 -> MUL0.TRIG_MULH
    NOP
    MUL0.RES -> r13
    r10 -> MUL0.A ; r11 -> MUL0.TRIG_MULHU
    NOP
    MUL0.RES -> r14
    r10 -> MUL0.A ; r11 -> MUL0.TRIG_MULHSU
    NOP
    MUL0.RES -> r15
    IMM(10) -> MUL0.A
    IMM(3) -> MUL0.TRIG_MAC
    NOP
    IMM(4) -> MUL0.A
    IMM(5) -> MUL0.TRIG_MAC
    NOP
    MUL0.RES -> r16                     # 10*3 + 4*5 = 50
    IMM(0x01020304) -> r17
    r17 -> MUL0.A
    IMM(0x02020202) -> r18
    r18 -> MUL0.TRIG_DOT
    NOP
    MUL0.RES -> r17                     # 2+4+6+8 = 20
    IMM(-17) -> MUL0.A
    IMM(5) -> MUL0.TRIG_DIV
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    MUL0.RES -> r18                     # -3
    IMM(-17) -> MUL0.A
    IMM(5) -> MUL0.TRIG_REM
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    MUL0.RES -> r19                     # -2
    IMM(17) -> MUL0.A
    IMM(5) -> MUL0.TRIG_DIVU
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    MUL0.RES -> r20                     # 3
    IMM(17) -> MUL0.A
    IMM(5) -> MUL0.TRIG_REMU
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    MUL0.RES -> r21                     # 2
    # Divide-by-zero & INT_MIN / -1
    IMM(42) -> MUL0.A
    IMM(0) -> MUL0.TRIG_DIV
    NOP
    MUL0.RES -> r22                     # -1 (0xFFFFFFFF)
    IMM(42) -> MUL0.A
    IMM(0) -> MUL0.TRIG_REM
    NOP
    MUL0.RES -> r23                     # 42
    IMM(0x80000000) -> r24
    r24 -> MUL0.A
    IMM(-1) -> MUL0.TRIG_DIV
    NOP
    MUL0.RES -> r25                     # 0x80000000
    r24 -> MUL0.A
    IMM(-1) -> MUL0.TRIG_REM
    NOP
    MUL0.RES -> r26                     # 0

    # -------------------------------------------------------------------------
    # 6. SWAR cross-lane isolation (LANE=2x16 & LANE=4x8)
    # -------------------------------------------------------------------------
    IMM(0x7FFF8000) -> r27
    IMM(0x0001FFFF) -> r28
    r27 -> ALU0.A
    LANE=2x16 ; r28 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r29                     # 0x80007FFF (no carry from low 16b to high 16b)

    r27 -> ALU0.A
    LANE=2x16 ; r28 -> ALU0.TRIG_ADD_SAT
    NOP
    ALU0.RES -> r30                     # 0x7FFF7FFF

    IMM(0x7FFF8000) -> ALU0.A
    LANE=2x16 ; IMM(0x80007FFF) -> ALU0.TRIG_CMP_LTS
    NOP
    ALU0.RES -> r31                     # 0x0000FFFF

    IMM(0x7F80FF01) -> SHIFT0.A
    LANE=4x8 ; IMM(1) -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> r38                   # 0xFE00FE02 (no bit shift across byte lanes)

    IMM(0x7F80FF01) -> SHIFT0.A
    LANE=4x8 ; IMM(1) -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> r39                   # 0x3F407F00

    HALT
