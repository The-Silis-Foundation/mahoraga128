# SPDX-License-Identifier: Apache-2.0
# Phase 3 Branch Predictor (G_BP_EN=true, G_BTB_ENTRIES=64) verification:
# Runs a 32-iteration loop accumulating sum 1..32 = 528 (0x210) into dmem[0].
# Proves identical final result AND measurable cycle reduction vs G_BP_EN=false.

    IMM(32) -> r1
    IMM(0)  -> r33
loop:
    r33 -> ALU0.A ; r1 -> ALU1.A
    r1 -> ALU0.TRIG_ADD ; IMM(1) -> ALU1.TRIG_SUB
    NOP
    ALU0.RES -> r33 ; ALU1.RES -> r1
    NZ?IMM(loop) -> GCU0.TRIG_JUMP
    NOP

    IMM(0) -> LSU0.ADDR
    r33 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
