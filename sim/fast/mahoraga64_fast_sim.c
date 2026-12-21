// SPDX-License-Identifier: Apache-2.0
// =============================================================================
// Mahoraga-64 - Native 64-bit Compact-Bundle Fast Simulator (EM_MAHORAGA ELF64)
// Matches mahoraga64-base (docs/abi_mahoraga64.md):
//   XLEN=64, NUM_BUSES=4, G_BUNDLE_W=64 (PC_INC=8), G_ALU_LATENCY=2,
//   NUM_BUSES < 5 remapped slots, RF_A r0..r31 (2R/1W), BOOL_RF (B0/B1),
//   CSR_RF_SINK, Sv39 PTW/TLB, LR.W/SC.W/LR.D/SC.D, CLINT, 8250 UART, PLIC.
// Zero external dependencies (pure C11).
// =============================================================================
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define EM_MAHORAGA      0x4D48u
#define ELFCLASS64       2u
#define ELFDATA2LSB      1u
#define PT_LOAD          1u

#define RAM_BYTES        (64u * 1024u * 1024u)
#define IMEM_DEFAULT_B   4096u
#define UART_BASE        0x10000000ULL
#define CLINT_BASE       0x11000000ULL
#define SYSCON_BASE      0x11100000ULL
#define PLIC_BASE        0x0C000000ULL
#define DRAM_BASE        0x80000000ULL

// Canonical source socket IDs (matching rtl/core/mahoraga_pkg.vhd)
enum {
    SRC_NONE = 0, SRC_IMM, SRC_RFR0, SRC_RFR1, SRC_RFR2, SRC_RFR3,
    SRC_ALU0_RES, SRC_ALU1_RES, SRC_SHIFT0_RES, SRC_MUL0_RES,
    SRC_LSU0_RDATA, SRC_LSU1_RDATA, SRC_GCU0_PC, SRC_GCU0_CSR,
    SRC_B0, SRC_B1
};

// Exact BUS0..BUS3 table from decode_src_sock in rtl/core/mahoraga_pkg.vhd
static const uint8_t BUS_SRC_TBL[4][8] = {
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU0_RES, SRC_ALU1_RES,   SRC_LSU0_RDATA, SRC_GCU0_CSR},
    {SRC_NONE, SRC_IMM, SRC_RFR1, SRC_RFR2, SRC_ALU0_RES, SRC_SHIFT0_RES, SRC_LSU1_RDATA, SRC_GCU0_PC},
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU1_RES, SRC_SHIFT0_RES, SRC_MUL0_RES,   SRC_LSU0_RDATA},
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR3, SRC_ALU0_RES, SRC_MUL0_RES,   SRC_LSU1_RDATA, SRC_B0},
};

// 2-bit guard mapping for compact 64-bit format
static uint8_t decode_g2(uint8_t g2) {
    switch (g2 & 3u) {
        case 0: return 0u; // ALWAYS
        case 1: return 3u; // B0
        case 2: return 4u; // NB0
        default: return 7u; // B1
    }
}

static inline int64_t sext64(uint64_t v, int bits) {
    int sh = 64 - bits;
    return (int64_t)(v << sh) >> sh;
}

typedef struct {
    uint64_t rf[32];
    uint8_t  b0, b1, fz, fc, fany, fall, fev;
    uint64_t pc_fetch, pc_exec, link_pc;
    uint64_t redirect_pc;
    uint8_t  redirect_pend, halted;
    uint8_t  rep_act;
    uint32_t rep_cnt;
    uint64_t rep_inst;

    // CSRs
    uint64_t csr_status, csr_rf_sink;
    uint64_t mstatus, mtvec, mepc, mcause, mtval, mie, mscratch, medeleg, mideleg;
    uint64_t stvec, sepc, scause, stval, sscratch, satp;
    uint8_t  priv; // 0=U, 1=S, 3=M
    uint64_t csr_out;

    // ALU0 & ALU1 (2-cycle registered pipeline: trig -> p1 -> res)
    uint64_t alu_a[2], alu_m[2], alu_res[2], alu_p1_val[2];
    uint8_t  alu_p1_en[2], alu_p1_z[2], alu_p1_c[2], alu_p1_any[2], alu_p1_all[2];
    uint8_t  alu_fwe[2], alu_fz[2], alu_fc[2], alu_fany[2], alu_fall[2];

    // SHIFT0 (1-cycle non-PEXT, 2-cycle PEXT)
    uint64_t shf_a, shf_c, shf_res, shf_p1;
    uint8_t  shf_p1_en;

    // MUL0 (3-cycle MUL, iterative DIV stub -> immediate registered completion)
    uint64_t mul_a, mul_res, mul_p1, mul_p2;
    uint8_t  mul_p1_en, mul_p2_en;

    // LSU0 + reservation
    uint64_t lsu_addr, lsu_wdata, lsu_rdata;
    uint64_t lsu_rsv_addr;
    uint8_t  lsu_rsv_valid;
    uint8_t  lsu_rsp_pend;
    uint64_t lsu_rsp_val;

    // GCU
    uint64_t gcu_a;

    // Saved TTA transport latches for atomic trap/IRQ entry/exit (nestable stack)
    int      irq_saved_sp;
    struct {
        uint64_t link_pc, gcu_a, csr_out;
        uint64_t alu_a[2], alu_m[2], alu_res[2], alu_p1_val[2];
        uint8_t  alu_p1_en[2], b0, b1;
        uint64_t shf_a, shf_res, shf_p1;
        uint8_t  shf_p1_en;
        uint64_t mul_a, mul_res, mul_p1, mul_p2;
        uint8_t  mul_p1_en, mul_p2_en;
        uint64_t lsu_addr, lsu_wdata, lsu_rdata, lsu_rsp_val;
        uint8_t  lsu_rsp_pend;
    } saved_tta[8];

    // Peripherals
    uint64_t mtime, mtimecmp;
    uint32_t mtime_div, mtime_div_cnt;
    int      alu_lat;
    uint32_t plic_prio, plic_pending, plic_enable, plic_threshold;
    uint8_t  uart_ier, uart_lcr, uart_mcr;
    uint32_t uart_irq_cooldown;
    FILE    *uart_out;
    const char *stdin_buf;
    size_t  stdin_len, stdin_pos;

    // Memory
    uint8_t *ram;      // flat RAM mapped at 0x0 (for ELF64/bare-metal) or 0x80000000
    uint64_t ram_base;
    uint64_t ram_size;
    uint64_t *imem;    // optional separate IMEM for --hex GHDL lockstep
    uint32_t imem_words;
    uint8_t  use_imem;
    uint8_t  is_elf;
    uint8_t  mmu_en;
} Sim64;

static int eval_guard(const Sim64 *s, uint8_t g) {
    switch (g & 7u) {
        case 0: return 1;
        case 1: return s->fz;
        case 2: return !s->fz;
        case 3: return s->b0;
        case 4: return !s->b0;
        case 5: return s->fany;
        case 6: return !s->b1;
        case 7: return s->b1;
        default: return 0;
    }
}

static uint64_t rf_read(const Sim64 *s, uint8_t idx) {
    idx &= 31u;
    if ((s->csr_rf_sink & 0x40ULL) && ((s->csr_rf_sink & 0x3FULL) == idx))
        return 0ULL;
    return s->rf[idx];
}

static void rf_write(Sim64 *s, uint8_t idx, uint64_t val) {
    idx &= 31u;
    if ((s->csr_rf_sink & 0x40ULL) && ((s->csr_rf_sink & 0x3FULL) == idx))
        return;
    s->rf[idx] = val;
}

static uint64_t ram_off(const Sim64 *s, uint64_t addr, int *ok) {
    if (s->is_elf) {
        if (addr >= s->ram_base && (addr - s->ram_base) < s->ram_size) {
            *ok = 1;
            return addr - s->ram_base;
        }
    }
    if (addr < s->ram_size) {
        *ok = 1;
        return addr;
    }
    if (addr >= DRAM_BASE && (addr - DRAM_BASE) < s->ram_size) {
        *ok = 1;
        return addr - DRAM_BASE;
    }
    *ok = 0;
    return 0;
}

// Sv39 3-level page-table walk (when satp.MODE == 8)
// access: 0=load, 1=store, 2=exec
static uint64_t sv39_translate(Sim64 *s, uint64_t va, int access, int *fault) {
    *fault = 0;
    if (((s->satp >> 60) & 0xFULL) != 8ULL || s->priv == 3u)
        return va;
    // Canonical Sv39 check: bits 63:39 must match bit 38
    int64_t sign_chk = ((int64_t)va << 25) >> 25;
    if ((uint64_t)sign_chk != va) { *fault = 1; return 0; }
    uint64_t sum = (s->mstatus >> 18) & 1ULL;
    uint64_t mxr = (s->mstatus >> 19) & 1ULL;
    uint64_t pt_pa = (s->satp & ((1ULL << 44) - 1ULL)) << 12;
    for (int level = 2; level >= 0; level--) {
        uint64_t vpn = (va >> (12 + 9 * level)) & 0x1FFULL;
        uint64_t pte_pa = pt_pa + vpn * 8ULL;
        int ok = 0;
        uint64_t off = ram_off(s, pte_pa, &ok);
        if (!ok || off + 8 > s->ram_size) { *fault = 1; return 0; }
        uint64_t pte = 0;
        memcpy(&pte, s->ram + off, 8);
        if (!(pte & 1ULL)) { *fault = 1; return 0; } // V=0
        uint64_t rwx = (pte >> 1) & 7ULL;
        uint64_t u   = (pte >> 4) & 1ULL;
        if (rwx != 0ULL) {
            if (s->priv == 0u && !u) { *fault = 1; return 0; }
            if (s->priv == 1u && u && (access == 2 || !sum)) { *fault = 1; return 0; }
            if (access == 2 && !(rwx & 4ULL)) { *fault = 1; return 0; }
            if (access == 1 && !(rwx & 2ULL)) { *fault = 1; return 0; }
            if (access == 0 && !((rwx & 1ULL) || (mxr && (rwx & 4ULL)))) { *fault = 1; return 0; }
            uint64_t ppn = (pte >> 10) & ((1ULL << 44) - 1ULL);
            uint64_t page_mask = (1ULL << (12 + 9 * level)) - 1ULL;
            return ((ppn << 12) & ~page_mask) | (va & page_mask);
        }
        pt_pa = ((pte >> 10) & ((1ULL << 44) - 1ULL)) << 12;
    }
    *fault = 1;
    return 0;
}

static void save_tta_latches(Sim64 *s) {
    if (s->irq_saved_sp >= 8) return;
    int i = s->irq_saved_sp++;
    s->saved_tta[i].link_pc = s->link_pc;
    s->saved_tta[i].gcu_a = s->gcu_a;
    s->saved_tta[i].csr_out = s->csr_out;
    memcpy(s->saved_tta[i].alu_a, s->alu_a, sizeof(s->alu_a));
    memcpy(s->saved_tta[i].alu_m, s->alu_m, sizeof(s->alu_m));
    memcpy(s->saved_tta[i].alu_res, s->alu_res, sizeof(s->alu_res));
    memcpy(s->saved_tta[i].alu_p1_val, s->alu_p1_val, sizeof(s->alu_p1_val));
    memcpy(s->saved_tta[i].alu_p1_en, s->alu_p1_en, sizeof(s->alu_p1_en));
    s->saved_tta[i].b0 = s->b0; s->saved_tta[i].b1 = s->b1;
    s->saved_tta[i].shf_a = s->shf_a; s->saved_tta[i].shf_res = s->shf_res;
    s->saved_tta[i].shf_p1 = s->shf_p1; s->saved_tta[i].shf_p1_en = s->shf_p1_en;
    s->saved_tta[i].mul_a = s->mul_a; s->saved_tta[i].mul_res = s->mul_res;
    s->saved_tta[i].mul_p1 = s->mul_p1; s->saved_tta[i].mul_p2 = s->mul_p2;
    s->saved_tta[i].mul_p1_en = s->mul_p1_en; s->saved_tta[i].mul_p2_en = s->mul_p2_en;
    s->saved_tta[i].lsu_addr = s->lsu_addr; s->saved_tta[i].lsu_wdata = s->lsu_wdata;
    s->saved_tta[i].lsu_rdata = s->lsu_rdata; s->saved_tta[i].lsu_rsp_val = s->lsu_rsp_val;
    s->saved_tta[i].lsu_rsp_pend = s->lsu_rsp_pend;
}

static void restore_tta_latches(Sim64 *s) {
    if (s->irq_saved_sp <= 0) return;
    int i = --s->irq_saved_sp;
    s->link_pc = s->saved_tta[i].link_pc;
    s->gcu_a = s->saved_tta[i].gcu_a;
    s->csr_out = s->saved_tta[i].csr_out;
    memcpy(s->alu_a, s->saved_tta[i].alu_a, sizeof(s->alu_a));
    memcpy(s->alu_m, s->saved_tta[i].alu_m, sizeof(s->alu_m));
    memcpy(s->alu_res, s->saved_tta[i].alu_res, sizeof(s->alu_res));
    memcpy(s->alu_p1_val, s->saved_tta[i].alu_p1_val, sizeof(s->alu_p1_val));
    memcpy(s->alu_p1_en, s->saved_tta[i].alu_p1_en, sizeof(s->alu_p1_en));
    s->b0 = s->saved_tta[i].b0; s->b1 = s->saved_tta[i].b1;
    s->shf_a = s->saved_tta[i].shf_a; s->shf_res = s->saved_tta[i].shf_res;
    s->shf_p1 = s->saved_tta[i].shf_p1; s->shf_p1_en = s->saved_tta[i].shf_p1_en;
    s->mul_a = s->saved_tta[i].mul_a; s->mul_res = s->saved_tta[i].mul_res;
    s->mul_p1 = s->saved_tta[i].mul_p1; s->mul_p2 = s->saved_tta[i].mul_p2;
    s->mul_p1_en = s->saved_tta[i].mul_p1_en; s->mul_p2_en = s->saved_tta[i].mul_p2_en;
    s->lsu_addr = s->saved_tta[i].lsu_addr; s->lsu_wdata = s->saved_tta[i].lsu_wdata;
    s->lsu_rdata = s->saved_tta[i].lsu_rdata; s->lsu_rsp_val = s->saved_tta[i].lsu_rsp_val;
    s->lsu_rsp_pend = s->saved_tta[i].lsu_rsp_pend;
}

static void raise_pf(Sim64 *s, uint64_t cause, uint64_t va) {
    if (!s->stvec) return;
    save_tta_latches(s);
    s->sepc = s->pc_exec;
    s->scause = cause;
    s->stval = va;
    s->mstatus = (s->mstatus & ~(2ULL | 32ULL | 256ULL)) |
                 ((s->mstatus & 2ULL) ? 32ULL : 0ULL) |
                 (((uint64_t)(s->priv & 1u)) << 8);
    s->priv = 1u;
    s->redirect_pc = s->stvec;
    s->redirect_pend = 1u;
}

static uint64_t mem_read(Sim64 *s, uint64_t va, unsigned width) {
    int fault = 0;
    uint64_t addr = sv39_translate(s, va, 0, &fault);
    if (fault) { raise_pf(s, 13ULL, va); return 0; }

    if ((addr & ~0xFFULL) == UART_BASE) {
        uint64_t off = addr & 0xFFULL;
        int rx_ready = (s->stdin_buf && s->stdin_pos < s->stdin_len);
        if (off == 0u && rx_ready) {
            s->uart_irq_cooldown = 0;
            return (uint64_t)(unsigned char)s->stdin_buf[s->stdin_pos++];
        }
        if (off == 1u)
            return (uint64_t)s->uart_ier;
        if (off == 2u) {
            if (rx_ready && (s->uart_ier & 1u)) return 0x04ULL; // IIR: RDA
            if (s->uart_ier & 2u) return 0x02ULL;                // IIR: THRI
            return 0x01ULL;                                      // IIR: none
        }
        if (off == 3u)
            return (uint64_t)s->uart_lcr;
        if (off == 4u)
            return (uint64_t)s->uart_mcr;
        if (off == 5u)
            return rx_ready ? 0x61ULL : 0x60ULL; // DR | THRE | TEMT
        return 0ULL;
    }
    if ((addr & ~0xFFFFULL) == CLINT_BASE) {
        uint64_t off = addr & 0xFFFFULL;
        if (off == 0x4000u) return s->mtimecmp;
        if (off == 0xBFF8u) return s->mtime;
        return 0ULL;
    }
    if ((addr & ~0xFFFFFFULL) == PLIC_BASE) {
        uint64_t off = addr & 0xFFFFFFULL;
        int rx_ready = (s->stdin_buf && s->stdin_pos < s->stdin_len && (s->uart_ier & 1u));
        int tx_ready = ((s->uart_ier & 2u) != 0);
        int uart_irq = rx_ready || tx_ready;
        if (off == 0x000004u) return s->plic_prio;
        if (off == 0x001000u) return uart_irq ? 2ULL : 0ULL;
        if (off == 0x002000u) return s->plic_enable;
        if (off == 0x200000u) return s->plic_threshold;
        if (off == 0x200004u) return uart_irq ? 1ULL : 0ULL; // claim IRQ 1
        return 0ULL;
    }

    int ok = 0;
    uint64_t off = ram_off(s, addr, &ok);
    if (!ok || off + width > s->ram_size) return 0ULL;
    uint64_t v = 0;
    memcpy(&v, s->ram + off, width);
    return v;
}

static void mem_write(Sim64 *s, uint64_t va, unsigned width, uint64_t val) {
    int fault = 0;
    uint64_t addr = sv39_translate(s, va, 1, &fault);
    if (fault) { raise_pf(s, 15ULL, va); return; }

    if ((addr & ~0xFFULL) == UART_BASE) {
        uint64_t off = addr & 0xFFULL;
        if (off == 0u && s->uart_out) {
            fputc((int)(val & 0xFFu), s->uart_out);
            fflush(s->uart_out);
        } else if (off == 1u) {
            uint8_t prev = s->uart_ier;
            s->uart_ier = (uint8_t)(val & 0xFFu);
            if (!(prev & 2u) && (s->uart_ier & 2u))
                s->uart_irq_cooldown = 0;
        } else if (off == 3u) {
            s->uart_lcr = (uint8_t)(val & 0xFFu);
        } else if (off == 4u) {
            s->uart_mcr = (uint8_t)(val & 0xFFu);
        }
        return;
    }
    if ((addr & ~0xFFFFULL) == CLINT_BASE) {
        uint64_t off = addr & 0xFFFFULL;
        if (off == 0x4000u) s->mtimecmp = val;
        else if (off == 0xBFF8u) s->mtime = val;
        return;
    }
    if ((addr & ~0xFFFFULL) == SYSCON_BASE) {
        if ((val & 0xFFFFULL) == 0x7777ULL)
            fprintf(stderr, "[mahoraga64_fast_sim] SYSCON reboot requested (0x7777)\n");
        else if ((val & 0xFFFFULL) == 0x5555ULL)
            fprintf(stderr, "[mahoraga64_fast_sim] SYSCON poweroff requested (0x5555)\n");
        s->halted = 1;
        return;
    }
    if ((addr & ~0xFFFFFFULL) == PLIC_BASE) {
        uint64_t off = addr & 0xFFFFFFULL;
        if (off == 0x000004u) s->plic_prio = (uint32_t)val;
        else if (off == 0x002000u) s->plic_enable = (uint32_t)val;
        else if (off == 0x200000u) s->plic_threshold = (uint32_t)val;
        return;
    }

    int ok = 0;
    uint64_t off = ram_off(s, addr, &ok);
    if (!ok || off + width > s->ram_size) return;
    memcpy(s->ram + off, &val, width);
    if (s->lsu_rsv_valid && (addr & ~7ULL) == (s->lsu_rsv_addr & ~7ULL))
        s->lsu_rsv_valid = 0;
}

static uint64_t read_csr(const Sim64 *s, uint32_t addr) {
    switch (addr & 0xFFu) {
        case 0x00: return s->csr_status;
        case 0x01: return ((uint64_t)s->b1 << 6) | ((uint64_t)s->b0 << 5) |
                          ((uint64_t)s->fev << 4) | ((uint64_t)s->fall << 3) |
                          ((uint64_t)s->fany << 2) | ((uint64_t)s->fc << 1) | s->fz;
        case 0x02: return s->link_pc;
        case 0x03: return s->csr_rf_sink;
        case 0x10: return (64ULL << 24) | (4ULL << 16) | (1ULL << 12) | (1ULL << 8) | (1ULL << 4) | 1ULL;
        case 0x11: return (1ULL << 24) | (1ULL << 16) | (32ULL << 8) | 2ULL;
        case 0x40: return s->mstatus;
        case 0x41: return s->mtvec;
        case 0x42: return s->mepc;
        case 0x43: return s->mcause;
        case 0x44: return s->mtval;
        case 0x45: return s->mie;
        case 0x47: return s->mscratch;
        case 0x48: return s->medeleg;
        case 0x49: return s->mideleg;
        case 0x4A: // MARCH_CFG0: XLEN=64(1), 4B, B64(0), LAT=alu_lat, RF=64, HAS_RF_IND=1, HAS_BOOL_RF=1
            return (1ULL << 21) | (1ULL << 20) | (64ULL << 12) | ((uint64_t)(s->alu_lat == 1 ? 1 : 2) << 10) | (4ULL << 4) | 1ULL;
        case 0x4B: // MARCH_CFG1
            return (1ULL << 24) | (4ULL << 16) | (1ULL << 13) | (1ULL << 12) | (1ULL << 8) | (1ULL << 4) | 1ULL;
        case 0x4C: // MARCH_CFG2: Sv39(2), PRIV=1, ATOMIC=1
            return (1ULL << 25) | (1ULL << 24) | (16ULL << 2) | 2ULL;
        case 0x4D: return 0x0070ULL;
        case 0x50: return s->mstatus & 0x000C0122ULL;
        case 0x51: return s->stvec;
        case 0x52: return s->sepc;
        case 0x53: return s->scause;
        case 0x54: return s->stval;
        case 0x55: return s->sscratch;
        case 0x56: return s->satp;
        default:   return 0ULL;
    }
}

static void write_csr(Sim64 *s, uint32_t addr, uint64_t val) {
    switch (addr & 0xFFu) {
        case 0x00: s->csr_status = val; break;
        case 0x01:
            s->b0 = (uint8_t)((val >> 5) & 1u);
            s->b1 = (uint8_t)((val >> 6) & 1u);
            break;
        case 0x03: s->csr_rf_sink = val & 0x7FULL; break;
        case 0x40: s->mstatus = val; break;
        case 0x41: s->mtvec = val; break;
        case 0x42: s->mepc = val; break;
        case 0x43: s->mcause = val; break;
        case 0x44: s->mtval = val; break;
        case 0x45: s->mie = val; break;
        case 0x47: s->mscratch = val; break;
        case 0x48: s->medeleg = val; break;
        case 0x49: s->mideleg = val; break;
        case 0x50: s->mstatus = (s->mstatus & ~0x000C0122ULL) | (val & 0x000C0122ULL); break;
        case 0x51: s->stvec = val; break;
        case 0x52: s->sepc = val; break;
        case 0x53: s->scause = val; break;
        case 0x54: s->stval = val; break;
        case 0x55: s->sscratch = val; break;
        case 0x56: s->satp = val; break;
        default: break;
    }
}

static uint64_t alu_exec_scalar(uint8_t op, unsigned W, uint64_t a, uint64_t b, uint64_t m, uint8_t *carry) {
    uint64_t mask = (W >= 64) ? ~0ULL : ((1ULL << W) - 1ULL);
    uint64_t sbit = 1ULL << (W - 1);
    uint64_t max_s = sbit - 1ULL;
    uint64_t min_s = sbit;
    uint64_t ua = a & mask, ub = b & mask, um = m & mask;
    int64_t sa = (ua & sbit) ? (int64_t)(ua | ~mask) : (int64_t)ua;
    int64_t sb = (ub & sbit) ? (int64_t)(ub | ~mask) : (int64_t)ub;
    *carry = 0;
    switch (op & 0xFu) {
        case 0: { __uint128_t r = (__uint128_t)ua + ub; *carry = (uint8_t)((r >> W) & 1u); return (uint64_t)r & mask; }
        case 1: { *carry = (ua >= ub); return (ua - ub) & mask; }
        case 2: {
            int64_t s = sa + sb;
            if (s > (int64_t)max_s) { *carry = 1; return max_s; }
            if (s < (int64_t)(min_s | ~mask)) { *carry = 1; return min_s; }
            return (uint64_t)s & mask;
        }
        case 3: {
            int64_t s = sa - sb;
            if (s > (int64_t)max_s) { *carry = 1; return max_s; }
            if (s < (int64_t)(min_s | ~mask)) { *carry = 1; return min_s; }
            return (uint64_t)s & mask;
        }
        case 4:  return (sa < sb) ? ua : ub;
        case 5:  return (sa > sb) ? ua : ub;
        case 6:  return ua & ub;
        case 7:  return ua | ub;
        case 8:  return ua ^ ub;
        case 9:  return (~ub) & mask;
        case 10: return (ua == ub) ? 1ULL : 0ULL;
        case 11: return (ua < ub) ? 1ULL : 0ULL;
        case 12: return (sa < sb) ? 1ULL : 0ULL;
        case 13: return (ua & um) | (ub & ~um);
        case 14: return (ua > ub) ? 1ULL : 0ULL;
        case 15: return (sa > sb) ? 1ULL : 0ULL;
        default: return 0ULL;
    }
}

static uint64_t alu_exec_lane(uint8_t op, uint8_t lane, uint64_t a, uint64_t b, uint64_t m, uint8_t *carry) {
    // Match fu_alu_swar.vhd default (G_SWAR_NIBBLE_EN = false): LANE_8X falls back to 4X.
    unsigned nlanes = (lane == 0) ? 1u : (lane == 1) ? 2u : 4u;
    unsigned W = 64u / nlanes;
    uint64_t out = 0ULL;
    uint8_t c_last = 0;
    for (unsigned i = 0; i < nlanes; i++) {
        uint64_t sh = (uint64_t)(i * W);
        uint64_t r = alu_exec_scalar(op, W, a >> sh, b >> sh, m >> sh, &c_last);
        out |= (r << sh);
    }
    *carry = c_last;
    return out;
}

static uint64_t alu_exec(uint8_t op, uint64_t a, uint64_t b, uint64_t m, uint8_t *carry) {
    return alu_exec_lane(op, 0u, a, b, m, carry);
}

static uint64_t shf_exec(uint8_t op, uint64_t a, uint64_t b, uint64_t c) {
    unsigned sh = (unsigned)(b & 63u);
    switch (op & 0xFu) {
        case 0:  return a << sh;
        case 1:  return a >> sh;
        case 2:  return (uint64_t)((int64_t)a >> sh);
        case 3:  return sh ? ((a << sh) | (a >> (64 - sh))) : a;
        case 4:  return sh ? ((a >> sh) | (a << (64 - sh))) : a;
        case 5:  { unsigned off = b & 63u, w = ((b >> 6) & 63u) + 1u; uint64_t mk = (w >= 64) ? ~0ULL : ((1ULL << w) - 1ULL); return (a >> off) & mk; }
        case 6:  { unsigned off = b & 63u, w = ((b >> 6) & 63u) + 1u; uint64_t mk = (w >= 64) ? ~0ULL : ((1ULL << w) - 1ULL); return (a & ~(mk << off)) | ((c & mk) << off); }
        case 7:  { uint64_t r = 0; unsigned k = 0; for (unsigned i = 0; i < 64; i++) if ((b >> i) & 1ULL) { if ((a >> i) & 1ULL) r |= (1ULL << k); k++; } return r; }
        case 8:  return __builtin_bswap64(a);
        case 12: return (uint64_t)__builtin_popcountll(a);
        case 13: return a ? (uint64_t)__builtin_clzll(a) : 64ULL;
        default: return a;
    }
}

static uint64_t mul_exec(uint8_t op, uint64_t a, uint64_t b) {
    switch (op & 0xFu) {
        case 0: return a * b;
        case 1: return (uint64_t)(((__int128)(int64_t)a * (__int128)(int64_t)b) >> 64);
        case 2: return (uint64_t)(((__uint128_t)a * (__uint128_t)b) >> 64);
        case 3: return (uint64_t)(((__int128)(int64_t)a * (__uint128_t)b) >> 64);
        case 6: return (b == 0) ? ~0ULL : ((int64_t)a == INT64_MIN && (int64_t)b == -1) ? a : (uint64_t)((int64_t)a / (int64_t)b);
        case 7: return (b == 0) ? ~0ULL : (a / b);
        case 8: return (b == 0) ? a : ((int64_t)a == INT64_MIN && (int64_t)b == -1) ? 0ULL : (uint64_t)((int64_t)a % (int64_t)b);
        case 9: return (b == 0) ? a : (a % b);
        default: return a * b;
    }
}

static uint64_t fetch_inst(Sim64 *s, uint64_t pc, int *fault) {
    *fault = 0;
    if (s->use_imem) {
        uint64_t idx = pc >> 3;
        if (idx < s->imem_words) return s->imem[idx];
        return 0ULL;
    }
    uint64_t pa = sv39_translate(s, pc, 2, fault);
    if (*fault) return 0ULL;
    int ok = 0;
    uint64_t off = ram_off(s, pa, &ok);
    if (!ok || off + 8 > s->ram_size) return 0ULL;
    uint64_t inst = 0;
    memcpy(&inst, s->ram + off, 8);
    return inst;
}

static int step(Sim64 *s, FILE *trace) {
    if (s->halted) return 0;

    // Advance CLINT mtime
    if (++s->mtime_div_cnt >= s->mtime_div) {
        s->mtime_div_cnt = 0;
        s->mtime++;
    }

    // Complete pending LSU response
    if (s->lsu_rsp_pend) {
        s->lsu_rdata = s->lsu_rsp_val;
        s->lsu_rsp_pend = 0;
    }

    // CLINT supervisor timer (5) & PLIC UART RX external (9) interrupt injection
    // Hold off async IRQs while any multi-cycle FU has an in-flight pipeline stage.
    int fu_busy = s->alu_p1_en[0] || s->alu_p1_en[1] || s->shf_p1_en ||
                  s->mul_p1_en || s->mul_p2_en || s->lsu_rsp_pend;
    if (s->uart_irq_cooldown > 0) s->uart_irq_cooldown--;
    if (!fu_busy && !s->rep_act && !s->redirect_pend && s->stvec && s->irq_saved_sp == 0 && (s->mstatus & 2ULL)) {
        int timer_pend = (s->mtime >= s->mtimecmp);
        int uart_rx_pend = (s->uart_ier & 1u) && s->stdin_buf && s->stdin_pos < s->stdin_len;
        int uart_tx_pend = ((s->uart_ier & 2u) != 0);
        int uart_pend  = (!timer_pend && s->uart_irq_cooldown == 0 &&
                          (uart_rx_pend || uart_tx_pend));
        if (timer_pend || uart_pend) {
            if (uart_pend) s->uart_irq_cooldown = uart_tx_pend ? 50000u : 200000u;
            save_tta_latches(s);
            s->sepc = s->pc_fetch;
            s->scause = (1ULL << 63) | (timer_pend ? 5ULL : 9ULL);
            s->stval = 0ULL;
            s->mstatus = (s->mstatus & ~(2ULL | 32ULL | 256ULL)) | 32ULL |
                         (((uint64_t)(s->priv & 1u)) << 8);
            s->priv = 1u;
            s->pc_fetch = s->stvec;
        }
    }

    // Select active bundle & PC
    uint64_t inst = 0;
    uint64_t cur_pc = s->pc_fetch;
    if (s->redirect_pend) {
        s->pc_fetch = s->redirect_pc;
        s->redirect_pend = 0;
        cur_pc = s->pc_fetch;
    }
    if (s->rep_act) {
        inst = s->rep_inst;
        cur_pc = s->pc_exec;
    } else {
        int ifault = 0;
        inst = fetch_inst(s, cur_pc, &ifault);
        s->pc_exec = cur_pc;
        s->pc_fetch = cur_pc + 8ULL;
        if (ifault) {
            raise_pf(s, 12ULL, cur_pc);
            return 1;
        }
    }

    // Decode compact 64-bit bundle header (matching gen_hdr_64 in mahoraga_core.vhd)
    uint8_t fmt    = (uint8_t)((inst >> 62) & 3u);
    uint8_t lane   = (uint8_t)((inst >> 60) & 3u);
    uint8_t repeat = (uint8_t)((inst >> 56) & 0xFu);
    uint8_t halt_f = (uint8_t)((inst >> 55) & 1u);
    uint8_t rfr0   = (uint8_t)((inst >> 50) & 31u);
    uint8_t rfr1   = (uint8_t)((inst >> 45) & 31u);
    uint8_t rfw0   = (uint8_t)((inst >> 40) & 31u);

    uint8_t g[4] = {0}, sc[4] = {0}, dc[4] = {0};
    uint64_t imm = 0;
    if (fmt == 0) {
        g[0]  = (uint8_t)((inst >> 37) & 7u);
        sc[0] = (uint8_t)((inst >> 34) & 7u);
        dc[0] = (uint8_t)((inst >> 29) & 31u);
        g[1]  = decode_g2((uint8_t)((inst >> 27) & 3u));
        sc[1] = (uint8_t)((inst >> 24) & 7u);
        dc[1] = (uint8_t)((inst >> 19) & 31u);
        imm   = (uint64_t)sext64(inst & 0x7FFFFULL, 19);
    } else if (fmt == 1) {
        for (int b = 0; b < 4; b++) {
            int sh = (3 - b) * 10;
            g[b]  = decode_g2((uint8_t)((inst >> (sh + 8)) & 3u));
            sc[b] = (uint8_t)((inst >> (sh + 5)) & 7u);
            dc[b] = (uint8_t)((inst >> sh) & 31u);
        }
    } else if (fmt == 2) {
        g[0]  = 0u;
        sc[0] = (uint8_t)((inst >> 37) & 7u);
        dc[0] = (uint8_t)((inst >> 32) & 31u);
        imm   = (uint64_t)sext64(inst & 0xFFFFFFFFULL, 32);
    }

    // Snapshot FU results & RF reads (registered boundary)
    uint64_t r0v = rf_read(s, rfr0);
    uint64_t r1v = rf_read(s, rfr1);
    uint64_t src_val[4] = {0};
    uint8_t  bus_act[4] = {0};
    for (int b = 0; b < 4; b++) {
        uint8_t sid = BUS_SRC_TBL[b][sc[b]];
        if (sid != SRC_NONE && dc[b] != 0 && eval_guard(s, g[b])) {
            bus_act[b] = 1;
            switch (sid) {
                case SRC_IMM:        src_val[b] = imm; break;
                case SRC_RFR0:       src_val[b] = r0v; break;
                case SRC_RFR1:       src_val[b] = r1v; break;
                case SRC_ALU0_RES:   src_val[b] = s->alu_res[0]; break;
                case SRC_ALU1_RES:   src_val[b] = s->alu_res[1]; break;
                case SRC_SHIFT0_RES: src_val[b] = s->shf_res; break;
                case SRC_MUL0_RES:   src_val[b] = s->mul_res; break;
                case SRC_LSU0_RDATA: src_val[b] = s->lsu_rdata; break;
                case SRC_GCU0_PC:    src_val[b] = cur_pc; break;
                case SRC_GCU0_CSR:   src_val[b] = s->csr_out; break;
                case SRC_B0:         src_val[b] = s->b0; break;
                default:             src_val[b] = 0ULL; break;
            }
        }
    }

    // Advance pipelined FU stages (G_ALU_LATENCY=2)
    for (int i = 0; i < 2; i++) {
        if (s->alu_p1_en[i]) {
            s->alu_res[i] = s->alu_p1_val[i];
            s->alu_fwe[i] = 1;
            s->alu_fz[i]  = s->alu_p1_z[i];
            s->alu_fc[i]  = s->alu_p1_c[i];
            s->alu_fany[i]= s->alu_p1_any[i];
            s->alu_fall[i]= s->alu_p1_all[i];
            s->alu_p1_en[i] = 0;
        } else {
            s->alu_fwe[i] = 0;
        }
    }
    if (s->alu_fwe[0]) {
        s->fz = s->alu_fz[0]; s->fc = s->alu_fc[0];
        s->fany = s->alu_fany[0]; s->fall = s->alu_fall[0];
    }
    if (s->shf_p1_en) { s->shf_res = s->shf_p1; s->shf_p1_en = 0; }
    if (s->mul_p2_en) { s->mul_res = s->mul_p2; s->mul_p2_en = 0; }
    if (s->mul_p1_en) { s->mul_p2 = s->mul_p1; s->mul_p2_en = 1; s->mul_p1_en = 0; }

    // Pre-latch same-cycle operand updates before evaluating FU triggers so
    // mahoraga64_fast_sim matches RTL VHDL-2008 1:1 (fu_alu_swar, fu_shift_perm,
    // fu_mul_div, fu_lsu all accept same-cycle OP_A + TRIG / ADDR + WDATA + TRIG).
    uint64_t eff_alu_a[2] = { s->alu_a[0], s->alu_a[1] };
    uint64_t eff_alu_m[2] = { s->alu_m[0], s->alu_m[1] };
    uint64_t eff_shf_a    = s->shf_a;
    uint64_t eff_shf_c    = s->shf_c;
    uint64_t eff_mul_a    = s->mul_a;
    uint64_t eff_lsu_addr = s->lsu_addr;
    uint64_t eff_lsu_wd   = s->lsu_wdata;
    if (bus_act[0]) {
        uint8_t d = dc[0]; uint64_t v = src_val[0];
        if (d == 3) eff_alu_a[0] = v;
        else if (d == 4) eff_alu_m[0] = v;
        else if (d == 19) eff_alu_a[1] = v;
        else if (d == 20) eff_lsu_addr = v;
    }
    if (bus_act[1]) {
        uint8_t d = dc[1]; uint64_t v = src_val[1];
        if (d == 3) eff_alu_a[1] = v;
        else if (d == 4) eff_alu_m[1] = v;
        else if (d == 19) eff_alu_a[0] = v;
        else if (d == 20) eff_shf_a = v;
        else if (d == 27) eff_lsu_wd = v;
    }
    if (bus_act[2]) {
        uint8_t d = dc[2]; uint64_t v = src_val[2];
        if (d == 3) eff_shf_a = v;
        else if (d == 4) eff_shf_c = v;
        else if (d == 20) eff_alu_a[0] = v;
        else if (d == 21) eff_alu_a[1] = v;
    }
    if (bus_act[3]) {
        uint8_t d = dc[3]; uint64_t v = src_val[3];
        if (d == 3) eff_mul_a = v;
    }

    // Apply destination writes for BUS0..BUS3 (exact NUM_BUSES < 5 remap)
    int rf_we = 0;
    uint64_t rf_wd = 0;
    if (bus_act[0]) {
        uint8_t d = dc[0]; uint64_t v = src_val[0];
        if (d == 1) { rf_we = 1; rf_wd = v; }
        else if (d == 3) s->alu_a[0] = v;
        else if (d == 4) s->alu_m[0] = v;
        else if (d >= 5 && d <= 18) {
            uint8_t c = 0; uint64_t r = alu_exec_lane((uint8_t)(d - 5), lane, eff_alu_a[0], v, eff_alu_m[0], &c);
            if (s->alu_lat == 1) {
                s->alu_res[0] = r; s->fz = (r == 0); s->fc = c; s->fany = (r != 0); s->fall = (r != 0);
            } else {
                s->alu_p1_en[0] = 1; s->alu_p1_val[0] = r; s->alu_p1_z[0] = (r == 0);
                s->alu_p1_c[0] = c; s->alu_p1_any[0] = (r != 0); s->alu_p1_all[0] = (r != 0);
            }
        } else if (d == 19) s->alu_a[1] = v;
        else if (d == 20) s->lsu_addr = v;
        else if (d == 21) s->gcu_a = v;
        else if (d == 23) s->b0 = (uint8_t)(v & 1u);
        else if (d == 24) s->b1 = (uint8_t)(v & 1u);
        else if (d == 25 || d == 26) {
            uint8_t c = 0; uint64_t r = alu_exec_lane((uint8_t)(d == 25 ? 14 : 15), lane, eff_alu_a[0], v, eff_alu_m[0], &c);
            if (s->alu_lat == 1) {
                s->alu_res[0] = r; s->fz = (r == 0); s->fc = c; s->fany = (r != 0); s->fall = (r != 0);
            } else {
                s->alu_p1_en[0] = 1; s->alu_p1_val[0] = r; s->alu_p1_z[0] = (r == 0);
                s->alu_p1_c[0] = c; s->alu_p1_any[0] = (r != 0); s->alu_p1_all[0] = (r != 0);
            }
        } else if (d == 27) {
            s->csr_out = read_csr(s, (uint32_t)v);
        } else if (d == 28) {
            write_csr(s, (uint32_t)v, s->gcu_a);
        } else if (d == 29) {
            uint32_t sysop = (uint32_t)(v & 7u);
            if (sysop == 0) { // ECALL
                uint64_t cause = (s->priv == 0) ? 8 : (s->priv == 1 ? 9 : 11);
                if (s->stvec && ((s->priv != 3 && ((s->medeleg >> cause) & 1ULL)) || !s->mtvec)) {
                    s->sepc = cur_pc; s->scause = cause;
                    s->mstatus = (s->mstatus & ~(2ULL | 32ULL | 256ULL)) |
                                 ((s->mstatus & 2ULL) ? 32ULL : 0ULL) |
                                 (((uint64_t)(s->priv & 1u)) << 8);
                    s->redirect_pc = s->stvec; s->redirect_pend = 1; s->priv = 1;
                } else {
                    s->mepc = cur_pc; s->mcause = cause; s->redirect_pc = s->mtvec; s->redirect_pend = 1; s->priv = 3;
                }
            } else if (sysop == 2) { // MRET
                s->redirect_pc = s->mepc; s->redirect_pend = 1; s->priv = (uint8_t)((s->mstatus >> 11) & 3u);
            } else if (sysop == 3) { // SRET
                s->redirect_pc = s->sepc; s->redirect_pend = 1;
                uint64_t spie = (s->mstatus >> 5) & 1ULL;
                s->mstatus = (s->mstatus & ~2ULL) | (spie << 1) | 32ULL;
                s->priv = (uint8_t)((s->mstatus >> 8) & 1u);
                restore_tta_latches(s);
            }
        } else if (d == 30) { // JUMP
            s->redirect_pc = v; s->redirect_pend = 1;
        } else if (d == 31) { // CALL
            s->link_pc = cur_pc + 8ULL; s->redirect_pc = v; s->redirect_pend = 1;
        }
    }
    if (bus_act[1]) {
        uint8_t d = dc[1]; uint64_t v = src_val[1];
        if (d == 1) { rf_we = 1; rf_wd = v; }
        else if (d == 3) s->alu_a[1] = v;
        else if (d == 4) s->alu_m[1] = v;
        else if (d >= 5 && d <= 18) {
            uint8_t c = 0; uint64_t r = alu_exec((uint8_t)(d - 5), eff_alu_a[1], v, eff_alu_m[1], &c);
            s->alu_p1_en[1] = 1; s->alu_p1_val[1] = r; s->alu_p1_z[1] = (r == 0);
            s->alu_p1_c[1] = c; s->alu_p1_any[1] = (r != 0); s->alu_p1_all[1] = (r != 0);
        } else if (d == 19) s->alu_a[0] = v;
        else if (d == 20) s->shf_a = v;
        else if (d == 23) s->b0 = (uint8_t)(v & 1u);
        else if (d == 24) s->b1 = (uint8_t)(v & 1u);
        else if (d == 25 || d == 26) {
            uint8_t c = 0; uint64_t r = alu_exec((uint8_t)(d == 25 ? 14 : 15), eff_alu_a[1], v, eff_alu_m[1], &c);
            s->alu_p1_en[1] = 1; s->alu_p1_val[1] = r; s->alu_p1_z[1] = (r == 0);
            s->alu_p1_c[1] = c; s->alu_p1_any[1] = (r != 0); s->alu_p1_all[1] = (r != 0);
        } else if (d == 27) s->lsu_wdata = v; // NUM_BUSES < 5 remap: LSU0.WDATA
    }
    if (bus_act[2]) {
        uint8_t d = dc[2]; uint64_t v = src_val[2];
        if (d == 1) { rf_we = 1; rf_wd = v; }
        else if (d == 3) s->shf_a = v;
        else if (d == 4) s->shf_c = v;
        else if (d >= 5 && d <= 19) {
            uint8_t op = (uint8_t)(d - 5);
            uint64_t r = shf_exec(op, eff_shf_a, v, eff_shf_c);
            if (op == 7) { s->shf_p1 = r; s->shf_p1_en = 1; }
            else s->shf_res = r;
        } else if (d == 20) s->alu_a[0] = v;
        else if (d == 21) s->alu_a[1] = v;
        else if (d == 23) s->b0 = (uint8_t)(v & 1u);
        else if (d == 24) s->b1 = (uint8_t)(v & 1u);
    }
    if (bus_act[3]) {
        uint8_t d = dc[3]; uint64_t v = src_val[3];
        if (d == 1) { rf_we = 1; rf_wd = v; }
        else if (d == 3) s->mul_a = v;
        else if (d >= 4 && d <= 13) {
            s->mul_p1 = mul_exec((uint8_t)(d - 4), eff_mul_a, v);
            s->mul_p1_en = 1;
        } else if (d >= 15 && d <= 28) {
            uint8_t op = (uint8_t)(d - 15);
            uint64_t eff = eff_lsu_addr + v;
            switch (op) {
                case 0: s->lsu_rsp_val = (uint64_t)(int64_t)(int8_t)mem_read(s, eff, 1); s->lsu_rsp_pend = 1; break;
                case 1: s->lsu_rsp_val = mem_read(s, eff, 1) & 0xFFULL; s->lsu_rsp_pend = 1; break;
                case 2: s->lsu_rsp_val = (uint64_t)(int64_t)(int16_t)mem_read(s, eff, 2); s->lsu_rsp_pend = 1; break;
                case 3: s->lsu_rsp_val = mem_read(s, eff, 2) & 0xFFFFULL; s->lsu_rsp_pend = 1; break;
                case 4: s->lsu_rsp_val = (uint64_t)(int64_t)(int32_t)mem_read(s, eff, 4); s->lsu_rsp_pend = 1; break;
                case 5: mem_write(s, eff, 1, eff_lsu_wd); break;
                case 6: mem_write(s, eff, 2, eff_lsu_wd); break;
                case 7: mem_write(s, eff, 4, eff_lsu_wd); break;
                case 8: s->lsu_rsp_val = mem_read(s, eff, 8); s->lsu_rsp_pend = 1; break;
                case 9: mem_write(s, eff, 8, eff_lsu_wd); break;
                case 10: // LR.W
                    s->lsu_rsv_addr = eff; s->lsu_rsv_valid = 1;
                    s->lsu_rsp_val = (uint64_t)(int64_t)(int32_t)mem_read(s, eff, 4); s->lsu_rsp_pend = 1; break;
                case 11: // SC.W
                    if (s->lsu_rsv_valid && (eff & ~7ULL) == (s->lsu_rsv_addr & ~7ULL)) {
                        mem_write(s, eff, 4, eff_lsu_wd); s->lsu_rsp_val = 0ULL;
                    } else s->lsu_rsp_val = 1ULL;
                    s->lsu_rsv_valid = 0; s->lsu_rsp_pend = 1; break;
                case 12: // LR.D
                    s->lsu_rsv_addr = eff; s->lsu_rsv_valid = 1;
                    s->lsu_rsp_val = mem_read(s, eff, 8); s->lsu_rsp_pend = 1; break;
                case 13: // SC.D
                    if (s->lsu_rsv_valid && (eff & ~7ULL) == (s->lsu_rsv_addr & ~7ULL)) {
                        mem_write(s, eff, 8, eff_lsu_wd); s->lsu_rsp_val = 0ULL;
                    } else s->lsu_rsp_val = 1ULL;
                    s->lsu_rsv_valid = 0; s->lsu_rsp_pend = 1; break;
                default: break;
            }
        }
    }

    if (rf_we) rf_write(s, rfw0, rf_wd);

    // Hardware REPEAT loop
    if (s->rep_act) {
        if (s->rep_cnt > 0) s->rep_cnt--;
        else s->rep_act = 0;
    } else if (repeat > 0 && !s->redirect_pend) {
        s->rep_act = 1; s->rep_cnt = repeat - 1; s->rep_inst = inst;
    }

    if (trace) {
        fprintf(trace, "PC=%016llx RFWE=%d RFWA=%02u RFWD=%016llx\n",
                (unsigned long long)cur_pc, rf_we, (unsigned)rfw0,
                (unsigned long long)(rf_we ? rf_wd : 0ULL));
    }
    if (halt_f) {
        s->halted = 1;
        return 0;
    }
    return 1;
}

static int load_elf64(Sim64 *s, const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror("open elf"); return -1; }
    uint8_t eh[64];
    if (fread(eh, 1, 64, f) != 64) { fclose(f); return -1; }
    if (memcmp(eh, "\x7f""ELF", 4) != 0 || eh[4] != ELFCLASS64 || eh[5] != ELFDATA2LSB) {
        fprintf(stderr, "Error: not a little-endian ELF64 file\n");
        fclose(f); return -1;
    }
    uint16_t e_machine = (uint16_t)(eh[18] | (eh[19] << 8));
    if (e_machine != EM_MAHORAGA) {
        fprintf(stderr, "Error: e_machine=0x%04x != EM_MAHORAGA (0x%04x)\n", e_machine, EM_MAHORAGA);
        fclose(f); return -1;
    }
    uint64_t e_entry, e_phoff;
    uint16_t e_phentsize, e_phnum;
    memcpy(&e_entry, eh + 24, 8);
    memcpy(&e_phoff, eh + 32, 8);
    memcpy(&e_phentsize, eh + 54, 2);
    memcpy(&e_phnum, eh + 56, 2);

    uint64_t min_vaddr = ~0ULL;
    for (uint16_t i = 0; i < e_phnum; i++) {
        uint8_t ph[56];
        fseek(f, (long)(e_phoff + (uint64_t)i * e_phentsize), SEEK_SET);
        if (fread(ph, 1, 56, f) != 56) break;
        uint32_t p_type; memcpy(&p_type, ph, 4);
        if (p_type != PT_LOAD) continue;
        uint64_t p_vaddr; memcpy(&p_vaddr, ph + 16, 8);
        if (p_vaddr < min_vaddr) min_vaddr = p_vaddr;
    }
    s->ram_base = (min_vaddr != ~0ULL && min_vaddr >= DRAM_BASE && min_vaddr < 0xFFFFFFFF80000000ULL) ? DRAM_BASE : 0ULL;
    s->is_elf = 1;

    for (uint16_t i = 0; i < e_phnum; i++) {
        uint8_t ph[56];
        fseek(f, (long)(e_phoff + (uint64_t)i * e_phentsize), SEEK_SET);
        if (fread(ph, 1, 56, f) != 56) break;
        uint32_t p_type; memcpy(&p_type, ph, 4);
        if (p_type != PT_LOAD) continue;
        uint64_t p_offset, p_vaddr, p_paddr, p_filesz;
        memcpy(&p_offset, ph + 8, 8);
        memcpy(&p_vaddr,  ph + 16, 8);
        memcpy(&p_paddr,  ph + 24, 8);
        memcpy(&p_filesz, ph + 32, 8);
        uint64_t load_addr = (p_paddr && p_paddr < 0xFFFFFFFF80000000ULL)
            ? p_paddr
            : ((p_vaddr >= 0xFFFFFFFF80000000ULL) ? (p_vaddr - 0xFFFFFFFF80000000ULL) : p_vaddr);
        int ok = 0;
        uint64_t dst = ram_off(s, load_addr, &ok);
        if (!ok || dst + p_filesz > s->ram_size) {
            fprintf(stderr, "Error: PT_LOAD segment at 0x%llx (pa 0x%llx) out of bounds\n",
                    (unsigned long long)p_vaddr, (unsigned long long)load_addr);
            fclose(f); return -1;
        }
        fseek(f, (long)p_offset, SEEK_SET);
        if (p_filesz && fread(s->ram + dst, 1, (size_t)p_filesz, f) != p_filesz) {
            fclose(f); return -1;
        }
    }
    fclose(f);
    s->pc_fetch = (e_entry >= 0xFFFFFFFF80000000ULL)
        ? (e_entry - 0xFFFFFFFF80000000ULL)
        : e_entry;
    return 0;
}

static int load_hex(Sim64 *s, const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) { perror("open hex"); return -1; }
    s->imem = calloc(IMEM_DEFAULT_B, sizeof(uint64_t));
    s->imem_words = IMEM_DEFAULT_B;
    s->use_imem = 1;
    char line[256];
    uint32_t idx = 0;
    while (fgets(line, sizeof(line), f) && idx < s->imem_words) {
        if (line[0] == '#' || line[0] == '\n' || line[0] == '\r') continue;
        s->imem[idx++] = strtoull(line, NULL, 16);
    }
    fclose(f);
    s->pc_fetch = 0ULL;
    return 0;
}

int main(int argc, char **argv) {
    const char *path = NULL;
    const char *trace_path = NULL;
    const char *stdin_str = NULL;
    int is_hex = 0;
    uint64_t max_cycles = 1000000ULL;
    uint32_t mtime_div = 1u;
    int alu_lat = 2;

    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--hex")) is_hex = 1;
        else if (!strcmp(argv[i], "--max-cycles") && i + 1 < argc) max_cycles = strtoull(argv[++i], NULL, 0);
        else if (!strcmp(argv[i], "--mtime-div") && i + 1 < argc) mtime_div = (uint32_t)strtoul(argv[++i], NULL, 0);
        else if (!strcmp(argv[i], "--alu-lat") && i + 1 < argc) alu_lat = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--trace") && i + 1 < argc) trace_path = argv[++i];
        else if (!strcmp(argv[i], "--stdin") && i + 1 < argc) stdin_str = argv[++i];
        else if (!strcmp(argv[i], "--elf") && i + 1 < argc) path = argv[++i];
        else path = argv[i];
    }
    if (!path) {
        fprintf(stderr, "Usage: %s [--hex] [--max-cycles N] [--trace FILE] <file.elf|file.hex>\n", argv[0]);
        return 2;
    }

    Sim64 *s = calloc(1, sizeof(Sim64));
    s->ram_size = RAM_BYTES;
    s->ram = calloc(1, s->ram_size);
    s->priv = 3u;
    s->mtimecmp = ~0ULL;
    s->mtime_div = mtime_div ? mtime_div : 1u;
    s->alu_lat = (alu_lat == 1) ? 1 : 2;
    s->uart_out = stdout;
    if (stdin_str) {
        s->stdin_buf = stdin_str;
        s->stdin_len = strlen(stdin_str);
    }

    int rc = is_hex ? load_hex(s, path) : load_elf64(s, path);
    if (rc != 0) return 1;

    FILE *trace = trace_path ? fopen(trace_path, "w") : NULL;
    uint64_t cyc = 0;
    while (cyc < max_cycles) {
        cyc++;
        if (!step(s, trace)) break;
    }
    if (trace) fclose(trace);
    fprintf(stderr, "[mahoraga64_fast_sim] %s after %llu cycles (halted=%d, r10=0x%016llx, pc=0x%016llx, ra=0x%016llx)\n",
            s->halted ? "HALTED" : "TIMEOUT", (unsigned long long)cyc, s->halted,
            (unsigned long long)s->rf[10], (unsigned long long)s->pc_exec,
            (unsigned long long)s->rf[1]);
    free(s->imem);
    free(s->ram);
    free(s);
    return 0;
}
