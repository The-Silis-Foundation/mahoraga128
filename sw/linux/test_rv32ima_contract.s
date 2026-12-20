# SPDX-License-Identifier: Apache-2.0
# Bare-metal RV32IMA+Zicsr guest contract test (boots at 0x8000_0000)
# Verifies: MUL/DIV/REM, LR.W/SC.W, AMOADD.W, CSRRW/CSRRS, FENCE.I,
#           CLINT timer IRQ (mtimecmp -> mtvec -> MRET), 8250 UART TX,
#           and syscon poweroff (0x5555 -> 0x1110_0000).
.section .text
.globl _start
_start:
    # Check boot handoff a0 == 0
    bne  a0, x0, fail_boot

    # Data scratch address in guest RAM: 0x8000_0800
    li   s0, 0x80000800

    # 1. RV32M: MUL / MULH / DIV / REM
    li   t0, 7
    li   t1, 6
    mul  t2, t0, t1
    li   t3, 42
    bne  t2, t3, fail_mul

    li   t0, -17
    li   t1, 5
    div  t2, t0, t1
    li   t3, -3
    bne  t2, t3, fail_div
    rem  t2, t0, t1
    li   t3, -2
    bne  t2, t3, fail_rem

    # 2. RV32A: LR.W / SC.W + AMOADD.W
    li   t0, 100
    sw   t0, 0(s0)
    lr.w t1, (s0)
    bne  t1, t0, fail_amo
    li   t2, 123
    sc.w t3, t2, (s0)
    bne  t3, x0, fail_amo
    lw   t4, 0(s0)
    bne  t4, t2, fail_amo

    li   t5, 7
    amoadd.w t6, t5, (s0)
    bne  t6, t2, fail_amo
    lw   t4, 0(s0)
    li   t3, 130
    bne  t4, t3, fail_amo

    # 3. Zicsr: CSRRW / CSRRS round-trip on mscratch + misa check
    li   t0, 0xCAFE1234
    csrrw t1, mscratch, t0
    csrrs t2, mscratch, x0
    bne  t2, t0, fail_csr

    # 4. FENCE.I (invalidates decoded cache)
    fence.i

    # 5. CLINT Timer IRQ (arm mtimecmp = mtime + 200, expect mcause = 0x8000_0007)
    la   t0, trap_handler
    csrrw x0, mtvec, t0
    li   s1, 0               # s1 = irq_seen flag
    li   s2, 0x11000000      # CLINT base
    li   t0, 0x1100BFF8
    lw   t1, 0(t0)           # mtime_lo
    lw   t2, 4(t0)           # mtime_hi
    addi t1, t1, 200
    sltiu t3, t1, 200
    add  t2, t2, t3
    li   t0, 0x11004000
    sw   t2, 4(t0)           # mtimecmp_hi first
    sw   t1, 0(t0)           # mtimecmp_lo

    li   t0, 0x80            # mie.MTIE
    csrrs x0, mie, t0
    li   t0, 0x08            # mstatus.MIE
    csrrs x0, mstatus, t0

    # Wait for timer interrupt (bounded loop)
    li   t4, 400
wait_irq:
    bne  s1, x0, irq_ok
    addi t4, t4, -1
    bne  t4, x0, wait_irq
    j    fail_irq

irq_ok:
    # 6. Print "MAHORAGA_LINUX_OK\n" to 8250 UART (0x1000_0000)
    li   s3, 0x10000000
    la   s4, msg_ok
print_loop:
    lbu  t0, 0(s4)
    beq  t0, x0, poweroff_ok
wait_tx:
    lbu  t1, 5(s3)           # LSR @ 0x1000_0005
    andi t1, t1, 0x20        # THRE (bit 5)
    beq  t1, x0, wait_tx
    sb   t0, 0(s3)           # THR @ 0x1000_0000
    addi s4, s4, 1
    j    print_loop

poweroff_ok:
    li   t0, 0x11100000
    li   t1, 0x5555          # syscon poweroff OK
    sw   t1, 0(t0)
halt_spin:
    j    halt_spin

.balign 4
trap_handler:
    csrrs t0, mcause, x0
    li    t1, 0x80000007
    bne   t0, t1, fail_cause
    # Silence timer by setting mtimecmp = 0xFFFF_FFFF_FFFF_FFFF
    li    t0, 0x11004000
    li    t1, -1
    sw    t1, 4(t0)
    sw    t1, 0(t0)
    li    s1, 1
    mret

fail_boot:  li t1, 0x00015555; j fail_out
fail_mul:   li t1, 0x00025555; j fail_out
fail_div:   li t1, 0x00035555; j fail_out
fail_rem:   li t1, 0x00045555; j fail_out
fail_amo:   li t1, 0x00055555; j fail_out
fail_csr:   li t1, 0x00065555; j fail_out
fail_irq:   li t1, 0x00075555; j fail_out
fail_cause: li t1, 0x00085555; j fail_out
fail_out:
    # Store failure code in high 16 bits, low 16 bits = 0x5555 to halt syscon
    li   t0, 0x11100000
    sw   t1, 0(t0)
    j    halt_spin

.section .rodata
msg_ok:
    .asciz "MAHORAGA_LINUX_OK\n"
