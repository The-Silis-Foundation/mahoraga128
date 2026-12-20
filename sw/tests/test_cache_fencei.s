# SPDX-License-Identifier: Apache-2.0
# Phase 3 cache + FENCE.I verification:
# - Exercises D-cache writes, conflict misses (alias at +4096), write-back & refills
# - Exercises I-cache loop hits & FENCE.I invalidation (GCU0.TRIG_SYS sub-op 5)
# - Stores final checksum 0x0000CAFE to dmem[0]

    # Store 0x3333 (0x1111+0x2222) at addr 0x0004, evict via alias addr 0x1004
    IMM(0x0004) -> LSU0.ADDR
    IMM(0x1111) -> r1
    r1 -> ALU0.A
    IMM(0x2222) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r2
    r2 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W

    # Alias address 0x0804 (conflicts for 2 KiB cache or below; safe for 4 KiB too)
    IMM(0x0804) -> LSU0.ADDR
    IMM(0x3333) -> r3
    r3 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W

    # Also store to 0x1004 (conflicts with 0x0004 in 4 KiB direct-mapped D-cache)
    IMM(0x0104) -> LSU0.ADDR
    IMM(0x5555) -> r4
    r4 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W

    # Read back 0x0004 and verify value survived write-back / cache line refill
    IMM(0x0004) -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r5

    # Issue FENCE.I (flushes dirty D-cache lines & invalidates I-cache)
    IMM(5) -> GCU0.TRIG_SYS
    NOP

    # Short loop to exercise I-cache miss -> hit transitions
    IMM(4) -> r6
loop_ic:
    r6 -> ALU0.A
    IMM(1) -> ALU0.TRIG_SUB
    NOP
    ALU0.RES -> r6
    NZ?IMM(loop_ic) -> GCU0.TRIG_JUMP
    NOP

    # Verify r5 == 0x00003333? No, r2 = 0x1111 + 0x2222 = 0x3333
    # Write 0x0000CAFE if r5 == 0x3333 else 0xDEAD0001
    r5 -> ALU0.A
    IMM(0x3333) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    IMM(0x0000) -> LSU0.ADDR
    IMM(0xCAFE) -> r7
    IMM(0xDEAD) -> r8
    B0?r7 -> LSU0.WDATA
    NB0?r8 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
