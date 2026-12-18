# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0 Smoke Test (sw/tests/test_smoke.s)
# Exercises:
#   1. Scalar + LANE-partitioned SWAR ALU_SWAR (ADD, ADD_SAT, CMP_EQ -> ANY/ALL)
#   2. SHIFT_PERM mask-driven PEXT on non-contiguous bitfield
#   3. Shared RF direct & RF_INDIRECT_EN indexed access
#   4. GCU REPEAT hardware loop & table_jump
#   5. Dual-LSU simultaneous TDP writes + deliberate collision (LSU0 wins + LSU_WCOLL)
# =============================================================================

start:
    # 1. Scalar ADD & 32-bit IMM (FMT=10)
    IMM(0x12345678) -> r1
    IMM(0x00010002) -> ALU0.A
    r1 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2                      # r2 = 0x1235567A

    # 2. LANE=4x8 SWAR ADD_SAT & CMP_EQ driving ANY/ALL guards
    IMM(0x7F7F1020) -> ALU0.A
    LANE=4x8 ; IMM(0x10801020) -> ALU0.TRIG_ADD_SAT
    NOP
    ALU0.RES -> r3                      # saturated bytes: 7F, 7F (7F+80->clamp? 0x80=-128!), 20, 40

    IMM(0x11223344) -> ALU0.A
    LANE=4x8 ; IMM(0x11993388) -> ALU0.TRIG_CMP_EQ
    NOP
    ANY? IMM(1) -> r4                   # ANY=1 -> r4=1
    B1? IMM(2) -> r4                    # B1=0 -> skipped

    # 3. SHIFT_PERM mask-driven PEXT on non-contiguous bitfield
    IMM(0xA5A5F00D) -> SHIFT0.A
    IMM(0x0F0F00FF) -> r12
    r12 -> SHIFT0.TRIG_PEXT
    NOP
    NOP
    SHIFT0.RES -> r5                    # PEXT result saved to r5 (3-cycle PEXT)

    # 4. Shared RF Indirect Indexing (Packed 5-bit-lane RF_IND: RFW0=3, RFR0=3, RFR1=3 -> 0x0C63 on RF_A r0..31)
    IMM(0x0C63) -> RF_IND
    IMM(0xCAFE) -> r16[ind]             # writes r19 = 0xCAFE
    r16[ind] -> r6                      # reads r19 -> r6 = 0xCAFE

    # 5. GCU REPEAT hardware loop (4 iterations: r7 += 10)
    IMM(0) -> r7
    IMM(10) -> ALU1.A
    REPEAT=4 ; r7 -> ALU1.TRIG_ADD ; ALU1.RES -> r7
    NOP
    ALU1.RES -> r7

    # 6. Dual-LSU simultaneous TDP writes + deliberate collision (LSU0 priority)
    IMM(0x00000100) -> LSU0.ADDR ; IMM(0x00000100) -> r11
    IMM(0x00000200) -> LSU1.ADDR
    IMM(0xAAAAAAAA) -> r12
    IMM(0xBBBBBBBB) -> r13
    r13 -> LSU1.WDATA ; r12 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W ; IMM(0) -> LSU1.TRIG_ST_W
    NOP
    # Deliberate same-address collision at 0x100 (LSU0=0x11111111 wins over LSU1=0x22222222)
    IMM(0x00000100) -> LSU0.ADDR ; r11 -> LSU1.ADDR
    IMM(0x11111111) -> r12
    IMM(0x22222222) -> r13
    r13 -> LSU1.WDATA ; r12 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W ; IMM(0) -> LSU1.TRIG_ST_W
    NOP
    # Read back 0x100 via LSU0 and CSR_STATUS (0x00) to verify LSU_WCOLL bit
    IMM(0) -> LSU0.TRIG_LD_W
    IMM(0x00) -> GCU0.TRIG_CSR_RD
    NOP
    LSU0.RDATA -> r9                    # r9 = 0x11111111
    GCU0.CSR -> r8                      # r8 bit 0 = 1 (LSU_WCOLL)

    # 7. GCU table_jump: PC = tbl_base + (1 << 4) -> jumps to tbl_slot1
    IMM(4) -> GCU0.A
    IMM(tbl_slot0) -> GCU0.TRIG_TBL_BASE
    IMM(1) -> GCU0.TRIG_TBL_JUMP
    NOP

tbl_slot0:
    IMM(0xBAD00000) -> r10
    HALT

tbl_slot1:
    IMM(0x600D0001) -> r10
    HALT
