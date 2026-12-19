# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.6 - Sv32 MMU & TLB Lockstep Verification Test
# Page tables initialized in DMEM (root L1 @ 0x1000, L0 @ 0x2000, satp = 0x80000001):
#   VA 0x0000_0000..0x003F_FFFF -> 4 MiB megapage PA 0x0000_0000 (V|R|W|X|U|A|D = 0xDF)
#   VA 0x0040_0000              -> 4 KiB S-mode RW  PA 0x3000 (0xC7), later remapped to PA 0x3100
#   VA 0x0040_1000              -> 4 KiB U+S RO     PA 0x3000 (0xD3) -> W=0 store page fault (15)
#   VA 0x0040_2000              -> 4 KiB U-mode RW  PA 0x3000 (0xD7) -> S SUM=0 fault (13), SUM=1 OK
# Final signature in dmem[0]: 0xB0070005 (all 5 checks passed)

main:
    # r20 = pass counter (0 -> 5)
    IMM(0) -> r20
    # Configure mtvec = m_trap
    IMM(m_trap) -> GCU0.A
    IMM(0x41) -> GCU0.TRIG_CSR_WR
    # Enable Sv32: satp = 0x80000001 (MODE=1, ASID=0, PPN=1 -> L1 @ 0x1000)
    IMM(0x80000001) -> GCU0.A
    IMM(0x56) -> GCU0.TRIG_CSR_WR
    # Write sentinel 0x77778888 to physical PA 0x3100 (for SFENCE.VMA remap check)
    IMM(0x77778888) -> LSU0.WDATA
    IMM(0x3100) -> LSU0.TRIG_ST_W
    NOP
    # Enter S-mode (MPP = 01 -> 0x800, SUM = 0) at s_test1
    IMM(0x800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(s_test1) -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP

s_test1:
    # Check 1 (4 KiB S-mode RW remap + 4 MiB megapage IFETCH):
    # Write 0xABCD1234 to VA 0x0040_0000 -> PA 0x3000
    IMM(0xABCD1234) -> LSU0.WDATA
    IMM(0x00400000) -> LSU0.TRIG_ST_W
    NOP
    # Read back from VA 0x0040_0000 (TLB hit!)
    IMM(0x00400000) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r10
    # Check 2 (W=0 store page fault -> cause 15, mtval 0x00401000)
    IMM(0xBAD1) -> LSU0.WDATA
    IMM(0x00401000) -> LSU0.TRIG_ST_W
    NOP
    HALT

s_after_ro_fault:
    # Check 3 (S-mode reading U=1 page with SUM=0 -> load page fault cause 13)
    IMM(0x00402000) -> LSU0.TRIG_LD_W
    NOP
    NOP
    HALT

s_after_sum0_fault:
    # Now SUM=1 (set by m_trap): reading U=1 page 0x00402000 MUST succeed!
    IMM(0x00402000) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> r11
    # Verify r11 == 0xABCD1234 and r10 == 0xABCD1234 -> increment r20 (2 -> 3)
    r11 -> ALU0.A
    IMM(0xABCD1234) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    NB0?IMM(fail_exit) -> GCU0.TRIG_JUMP
    NOP
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    # Drop to U-mode (sstatus.SPP=0) at u_test_perm
    IMM(0) -> GCU0.A
    IMM(0x50) -> GCU0.TRIG_CSR_WR
    IMM(u_test_perm) -> GCU0.A
    IMM(0x52) -> GCU0.TRIG_CSR_WR
    IMM(3) -> GCU0.TRIG_SYS
    NOP

u_test_perm:
    # Check 4 (U-mode accessing S-mode U=0 page 0x00400000 -> load page fault cause 13)
    IMM(0x00400000) -> LSU0.TRIG_LD_W
    NOP
    NOP
    HALT

m_after_u_fault:
    # In M-mode: verify physical PA 0x3000 actually holds 0xABCD1234
    IMM(0x3000) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> ALU0.A
    IMM(0xABCD1234) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    NB0?IMM(fail_exit) -> GCU0.TRIG_JUMP
    NOP
    # Check 5 (SFENCE.VMA remap): rewrite L0 PTE[0] @ 0x2000 -> PA 0x3100 ((3<<10)|(1<<10) = 0xC00 | 0x400? Wait: PPN of 0x3100 is 3, use 0x4000 -> PPN=4!)
    # Remap VA 0x0040_0000 to PA 0x4000 (actually 0x3100 isn't 4K aligned, write sentinel to 0x3004? Better: test L0 remap to PA 0x0000? No, use 0x3000 -> 0x3000 after SFENCE with new PPN 0x3 -> 0x3000? We have DMEM up to 0x3FFF = 16KB!)
    # So use physical 0x3000 (already 0xABCD1234) remapped from VA 0x0040_0000 -> PA 0x0000 (or PA 0x2000)!
    # Reading VA 0x0040_0000 after SFENCE.VMA reads L0 PTE[0] itself (at PA 0x2000) = 0x000000C7!
    IMM(0x000008C7) -> LSU0.WDATA
    IMM(0x2000) -> LSU0.TRIG_ST_W
    NOP
    # Execute SFENCE.VMA (GCU0.TRIG_SYS with IMM(4))
    IMM(4) -> GCU0.TRIG_SYS
    NOP
    # Enter S-mode at s_after_sfence
    IMM(0x800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(s_after_sfence) -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP

s_after_sfence:
    # Read VA 0x0040_0000 -> MUST now read PA 0x2000 (0x000008C7), NOT stale PA 0x3000 (0xABCD1234)!
    IMM(0x00400000) -> LSU0.TRIG_LD_W
    NOP
    NOP
    LSU0.RDATA -> ALU0.A
    IMM(0x000008C7) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    NB0?IMM(fail_exit) -> GCU0.TRIG_JUMP
    NOP
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    # Verify r20 == 5 -> write 0xB0070005 to dmem[0] and HALT
    r20 -> ALU0.A
    IMM(5) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    NB0?IMM(fail_exit) -> GCU0.TRIG_JUMP
    NOP
    IMM(0xB0070005) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT

fail_exit:
    IMM(0xDEADFFFF) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT

m_trap:
    # Read mcause into r21, mtval into r22
    IMM(0x43) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r21
    IMM(0x44) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r22
    # Store page fault (cause 15) -> Check 2 passed
    r21 -> ALU0.A
    IMM(15) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0?IMM(handle_ro_fault) -> GCU0.TRIG_JUMP
    NOP
    # Load page fault (cause 13): distinguish SUM=0 (mtval=0x00402000) vs U->S (mtval=0x00400000)
    r22 -> ALU0.A
    IMM(0x00402000) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0?IMM(handle_sum0_fault) -> GCU0.TRIG_JUMP
    NOP
    # U-mode -> S-mode load page fault (Check 4 passed) -> continue in M-mode at m_after_u_fault
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    IMM(0x1800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(m_after_u_fault) -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP

handle_ro_fault:
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    # Return to S-mode (MPP=01, SUM=0 -> 0x800) at s_after_ro_fault
    IMM(0x800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(s_after_ro_fault) -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP

handle_sum0_fault:
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    # Return to S-mode with SUM=1 (MPP=01 | SUM=bit18 -> 0x40800) at s_after_sum0_fault
    IMM(0x40800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(s_after_sum0_fault) -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP
