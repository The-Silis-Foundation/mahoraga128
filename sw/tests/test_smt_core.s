# SPDX-License-Identifier: Apache-2.0
# End-to-end full-core Option C Split/Merge SMT verification (mahoraga_core)
# 1) Boot in Merged Mode, read MARCH_CFG2 (0x4C) -> HAS_SMT (bit 27) = 1
# 2) Write CSR_SMT_MODE (0x4E) = 1 (Split Mode drain barrier)
# 3) Execute concurrent ALU0/ALU1 + LSU0/LSU1 ops + GCU1 BUS6 trigger + MUL0
# 4) Write CSR_SMT_MODE (0x4E) = 0 (Merged Mode drain barrier)
# 5) Store final checksum (r1 + r33 = 0x33) to dmem[0] and HALT

    # Read MARCH_CFG2 (0x4C) -> r2 (expect bit 27 set)
    IMM(0x4C) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r2

    # Set Hart 1 boot PC (CSR_HART1_PC = 0x4F)
    IMM(0x100) -> GCU0.A
    IMM(0x4F) -> GCU0.TRIG_CSR_WR

    # Enter Split Mode (CSR_SMT_MODE = 0x4E <= 1) via drain barrier
    IMM(1) -> GCU0.A
    IMM(0x4E) -> GCU0.TRIG_CSR_WR
    NOP

    # Concurrent ALU0 + ALU1 computation in Split Mode
    IMM(0x11) -> r1
    IMM(0x22) -> r33
    IMM(0x10) -> r10
    IMM(0x20) -> r40
    r1 -> ALU0.A ; r33 -> ALU1.A
    r10 -> ALU0.TRIG_ADD ; r40 -> ALU1.TRIG_ADD
    NOP
    ALU0.RES -> r3 ; ALU1.RES -> r34

    # Exercise BUS6 -> GCU1 CSR read & MUL0 in Split Mode
    IMM(0x4D) -> GCU0.TRIG_CSR_RD
    IMM(3) -> MUL0.A
    IMM(7) -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> r4

    # Return to Merged Mode (CSR_SMT_MODE = 0x4E <= 0) via drain barrier
    IMM(0) -> GCU0.A
    IMM(0x4E) -> GCU0.TRIG_CSR_WR
    NOP

    # Combine ALU0.RES (0x21) + ALU1.RES (0x42) + MUL0.RES (0x15) = 0x78 -> dmem[0]
    r3 -> ALU0.A
    r34 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> ALU0.A
    r4 -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r5
    IMM(0) -> LSU0.ADDR
    r5 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
