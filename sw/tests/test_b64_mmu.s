# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0.7 - 4-Bus 64-Bit Compact Sv32 MMU Smoke Test (G_BUNDLE_W=64)
# Pre-loads 4 MiB megapage PTE at PA 0x00001000 (VA 0x00400000 -> PA 0x00000000)
# Enables Sv32 via satp, drops M->S via MRET, stores/loads through VA 0x00400020
# =============================================================================

    # Set up identity megapage for 0x0000_0000..0x003F_FFFF (S-mode RWXAD = 0xCF)
    # and alias megapage for 0x0040_0000 -> 0x0000_0000 (S-mode RWXAD = 0xCF)
    IMM(0) -> r10
    IMM(0x00001000) -> LSU0.ADDR
    IMM(0x000000CF) -> r1
    r1 -> LSU0.WDATA
    r10 -> LSU0.TRIG_ST_W        # L1[0]: VA 0x0000_0000 -> PA 0x0000_0000
    IMM(4) -> r11
    r11 -> LSU0.TRIG_ST_W        # L1[1]: VA 0x0040_0000 -> PA 0x0000_0000

    # Set satp = (1 << 31) | 1 = 0x80000001 (Sv32, root PT @ PA 0x0000_1000)
    IMM(0x80000001) -> GCU0.A
    IMM(0x56) -> GCU0.TRIG_CSR_WR

    # Set mstatus.MPP = S-mode (01 << 11 = 0x800), mepc = s_entry, MRET
    IMM(0x00000800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(s_entry) -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS       # MRET -> S-mode with Sv32 active!
    NOP

s_entry:
    # Store 0x5A5A1234 to VA 0x0040_0020 (translates to PA 0x0000_0020)
    IMM(0x00400020) -> LSU0.ADDR
    IMM(0x5A5A1234) -> r2
    r2 -> LSU0.WDATA
    r10 -> LSU0.TRIG_ST_W
    NOP
    # Read back from VA 0x0040_0020 -> r3
    r10 -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r3

    # Store final result to PA/VA 0x0000_0000 (dmem[0] = 0x5A5A1234)
    IMM(0x00000000) -> LSU0.ADDR
    r3 -> LSU0.WDATA
    r10 -> LSU0.TRIG_ST_W
    HALT
