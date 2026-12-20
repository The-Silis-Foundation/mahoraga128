# SPDX-License-Identifier: Apache-2.0
# =============================================================================
# Mahoraga v0.6 - RV32IMA + S-Mode + Sv32 MMU + Built-in SBI Contract Test
# Loaded at PA 0x8000_0000. Boots in S-mode (satp=0).
#   1. Builds a 2-level Sv32 page table (L1 @ 0x80002000, L0 @ 0x80003000)
#      - 0x8000_0000..0x8000_7FFF identity S-mode RWXAD (4 MiB megapage OK? Use L0!)
#      - VA 0x0040_0000 -> PA 0x8000_4000 U-mode RXAD (code)
#      - VA 0x0040_1000 -> PA 0x8000_5000 U-mode RA   (read-only, triggers PF 15!)
#   2. Copies U-mode stub to PA 0x8000_4000, seeds PA 0x8000_5000 = 0x12345678
#   3. Probes SBI Base (0x10), enables Sv32 (satp), executes sfence.vma
#   4. Drops S -> U via SRET into VA 0x0040_0000
#   5. U-mode loads 0x12345678 from 0x0040_1000, then stores to 0x0040_1000 -> PF 15
#   6. S-mode verifies scause==15 & stval==0x0040_1000 & a3==0x12345678
#   7. Prints "MAHORAGA_SV32_OK\n" via SBI putchar (a7=1), halts via SBI shutdown (a7=8)
# =============================================================================
.section .text
.global _start
_start:
    # 1. Set stvec = trap_handler (physical == virtual in identity region)
    la   t0, trap_handler
    csrw stvec, t0

    # 2. Clear only active L1/L0 slots (behavioral ext_ram starts zeroed)
    li   t0, 0x80002000
    sw   zero, 4(t0)
    li   t0, 0x80002800
    sw   zero, 0(t0)
    li   t0, 0x80006000
    sw   zero, 0(t0)
    sw   zero, 4(t0)

    # 3. Build L1 PTEs:
    #    - VPN1 = 0x200 (0x8000_0000): megapage leaf PA=0x8000_0000, V|R|W|X|A|D (0xCF)
    #      pte = (0x80000 << 10) | 0xCF = 0x200000CF
    li   t0, 0x80002800
    li   t1, 0x200000CF
    sw   t1, 0(t0)               # index 0x200 * 4 = 0x800

    #    - VPN1 = 0x001 (0x0040_0000): pointer to L0_user @ 0x80006000 (PPN=0x80006, V=1)
    li   t0, 0x80002000
    li   t1, (0x80006 << 10) | 0x01
    sw   t1, 0x004(t0)           # index 1 * 4 = 4

    # 4. Build L0_user PTEs @ 0x80006000:
    #    - VPN0 = 0 (VA 0x0040_0000) -> PA 0x8000_4000 (V|R|X|U|A = 0x5B)
    li   t0, 0x80006000
    li   t1, (0x80004 << 10) | 0x5B
    sw   t1, 0(t0)
    #    - VPN0 = 1 (VA 0x0040_1000) -> PA 0x8000_5000 (V|R|U|A = 0x53, read-only!)
    li   t1, (0x80005 << 10) | 0x53
    sw   t1, 4(t0)

    # 5. Copy U-mode stub (16 bytes) to PA 0x8000_4000 & seed PA 0x8000_5000
    la   t0, user_stub
    li   t1, 0x80004000
    lw   t2, 0(t0)
    sw   t2, 0(t1)
    lw   t2, 4(t0)
    sw   t2, 4(t1)
    lw   t2, 8(t0)
    sw   t2, 8(t1)
    lw   t2, 12(t0)
    sw   t2, 12(t1)
    li   t0, 0x80005000
    li   t1, 0x12345678
    sw   t1, 0(t0)

    # 6. Probe SBI Base extension (EID=0x10, FID=0 spec ver, FID=3 probe TIME)
    li   a7, 0x10
    li   a6, 0
    ecall
    bnez a0, fail
    li   t0, 2
    bne  a1, t0, fail
    li   a7, 0x10
    li   a6, 3
    li   a0, 0x54494D45
    ecall
    bnez a0, fail
    li   t0, 1
    bne  a1, t0, fail

    # 7. Enable Sv32 (MODE=1, PPN=0x80002) and fence
    li   t0, 0x80080002
    csrw satp, t0
    sfence.vma zero, zero

    # 8. Drop S-mode -> U-mode (clear SPP=bit 8, set sepc=0x00400000, sret)
    li   t0, 0x00000100
    csrc sstatus, t0
    li   t0, 0x00400000
    csrw sepc, t0
    sret

user_stub:
    li   a2, 0x00401000
    lw   a3, 0(a2)               # succeeds -> a3 = 0x12345678
    sw   a3, 0(a2)               # faults   -> scause=15, stval=0x00401000
    ecall                        # unreachable

trap_handler:
    csrr t0, scause
    li   t1, 15
    bne  t0, t1, fail
    csrr t0, stval
    li   t1, 0x00401000
    bne  t0, t1, fail
    li   t1, 0x12345678
    bne  a3, t1, fail

    # Print "MAHORAGA_SV32_OK\n" via SBI legacy putchar (a7=1)
    la   s0, msg_ok
print_loop:
    lbu  a0, 0(s0)
    beqz a0, done
    li   a7, 1
    ecall
    addi s0, s0, 1
    j    print_loop

done:
    li   a7, 8                   # SBI legacy shutdown
    ecall
1:  j    1b

fail:
    li   a0, 'F'
    li   a7, 1
    ecall
    li   a7, 8
    ecall
2:  j    2b

msg_ok:
    .asciz "MAHORAGA_SV32_OK\n"
