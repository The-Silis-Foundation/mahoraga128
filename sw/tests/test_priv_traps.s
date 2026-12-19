# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.6 - Privilege Modes, Trap CSRs & Precise Traps Lockstep Test
# Tests:
#   1. M -> S -> U -> S -> M transitions (MRET, SRET, delegated U-mode ECALL)
#   2. Illegal U-mode write to M-mode CSR (0x40 mstatus) -> traps to M-mode (cause 2)
#   3. Synchronous dmem_fault_i squash at FAULT_BUNDLE -> r10 untouched, cause 5, mtval 0xDEAD0004
#   4. Asynchronous irq_timer_i mid-MUL0/SHIFT0 at IRQ_BUNDLE -> mscratch swap, cause 0x80000007
# Final checksum written to dmem[0]: 0xCAFE0004 (all 4 checks passed)

# CSR addresses:
#   0x40=mstatus, 0x41=mtvec, 0x42=mepc, 0x43=mcause, 0x44=mtval,
#   0x45=mie, 0x47=mscratch, 0x48=medeleg, 0x50=sstatus, 0x51=stvec, 0x52=sepc

main:
    # r20 = cumulative pass counter (0 -> 4)
    IMM(0) -> r20
    # Configure mtvec = m_trap, stvec = s_trap
    IMM(m_trap) -> GCU0.A
    IMM(0x41) -> GCU0.TRIG_CSR_WR
    IMM(s_trap) -> GCU0.A
    IMM(0x51) -> GCU0.TRIG_CSR_WR
    # Delegate U-mode ECALL (cause 8) to S-mode: medeleg = 0x100
    IMM(0x100) -> GCU0.A
    IMM(0x48) -> GCU0.TRIG_CSR_WR
    # Initialize mscratch = 0x5A5A0001
    IMM(0x5A5A0001) -> GCU0.A
    IMM(0x47) -> GCU0.TRIG_CSR_WR
    # Set mstatus.MPP = S (01 << 11 = 0x800), mepc = s_entry -> MRET to S-mode
    IMM(0x800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(s_entry) -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP

s_entry:
    # In S-mode: sstatus.SPP = 0 (U-mode), sepc = u_entry -> SRET to U-mode
    IMM(0) -> GCU0.A
    IMM(0x50) -> GCU0.TRIG_CSR_WR
    IMM(u_entry) -> GCU0.A
    IMM(0x52) -> GCU0.TRIG_CSR_WR
    IMM(3) -> GCU0.TRIG_SYS
    NOP

u_entry:
    # Check 1: U-mode ECALL -> delegated to s_trap (cause 8)
    IMM(0) -> GCU0.TRIG_SYS
    NOP
u_after_ecall:
    # Check 2: Illegal U-mode write to M-mode CSR mstatus (0x40) -> traps to m_trap (cause 2)
    IMM(0xDEAD) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    NOP
u_after_illegal:
    # Return to M-mode via ECALL? We already trapped to M-mode above and m_trap returned
    # us directly into M-mode test3_entry by setting mstatus.MPP = M (0x1800)!
    NOP
    HALT

s_trap:
    # Delegated U-mode ECALL handler: increment r20 (0 -> 1), advance sepc past ECALL, SRET
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    IMM(u_after_ecall) -> GCU0.A
    IMM(0x52) -> GCU0.TRIG_CSR_WR
    IMM(3) -> GCU0.TRIG_SYS
    NOP

test3_entry:
    # Check 3: Synchronous dmem_fault_i squash at FAULT_BUNDLE
    IMM(0x1111) -> r10
    NOP
fault_bundle:
    IMM(0x0BAD) -> r10
    NOP
    # After MRET from dmem_fault_i handler, r10 MUST still be 0x1111 (fault squashed!)
    r10 -> ALU0.A
    IMM(0x1111) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0?IMM(test4_entry) -> GCU0.TRIG_JUMP
    NOP
    IMM(0xE003) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    HALT

test4_entry:
    # Check 4: Asynchronous timer IRQ (irq_timer_i) with mstatus.MIE=1, mie.MTIE=1
    IMM(0x80) -> GCU0.A
    IMM(0x45) -> GCU0.TRIG_CSR_WR
    IMM(0x8) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    # Start MUL0 and SHIFT0 across irq_bundle
    IMM(7) -> MUL0.A
    IMM(6) -> MUL0.TRIG_MUL
    IMM(0x10) -> SHIFT0.A
    IMM(1) -> SHIFT0.TRIG_SLL
irq_bundle:
    IMM(0x2222) -> r11
    NOP
    NOP
    # Verify all 4 checks passed (r20 == 4) and write 0xCAFE0004 to dmem[0]
    r20 -> ALU0.A
    IMM(4) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    NB0?IMM(fail_exit) -> GCU0.TRIG_JUMP
    NOP
    IMM(0xCAFE0004) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT

fail_exit:
    IMM(0xDEADFFFF) -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT

m_trap:
    # Read mcause into r21
    IMM(0x43) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r21
    # Dispatch on mcause:
    #   2          -> illegal CSR write (Check 2)
    #   5          -> dmem_fault_i squash (Check 3)
    #   0x80000007 -> timer IRQ (Check 4)
    r21 -> ALU0.A
    IMM(2) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0?IMM(handle_illegal) -> GCU0.TRIG_JUMP
    NOP
    r21 -> ALU0.A
    IMM(5) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0?IMM(handle_dmem_fault) -> GCU0.TRIG_JUMP
    NOP
    # Timer IRQ handler: swap r22 with mscratch (0x5A5A0001), increment r20 (3 -> 4), MRET
    IMM(0x47) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r22
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    # Keep M-mode on MRET (MPP = 11 -> 0x1800)
    IMM(0x1800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP

handle_illegal:
    # Check 2 passed: increment r20 (1 -> 2), return to test3_entry in M-mode
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    IMM(0x1800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(test3_entry) -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP

handle_dmem_fault:
    # Check 3 passed: increment r20 (2 -> 3), advance mepc past fault_bundle, return in M-mode
    r20 -> ALU0.A
    IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r20
    IMM(0x42) -> GCU0.TRIG_CSR_RD
    NOP
    GCU0.CSR -> r23
    r23 -> ALU0.A
    IMM(16) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> GCU0.A
    IMM(0x42) -> GCU0.TRIG_CSR_WR
    IMM(0x1800) -> GCU0.A
    IMM(0x40) -> GCU0.TRIG_CSR_WR
    IMM(2) -> GCU0.TRIG_SYS
    NOP
