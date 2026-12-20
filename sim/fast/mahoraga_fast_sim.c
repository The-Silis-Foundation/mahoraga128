// SPDX-License-Identifier: Apache-2.0
// =============================================================================
// Mahoraga v0.6 - Fast Zero-Dependency C11 Cycle-Accurate Simulator
// Matches rtl/core/mahoraga_core.vhd + rtl/soc/mahoraga_linux_soc.vhd 1:1.
// Supports G_ALU_LATENCY = 1|2, 64 MiB external RAM (0x8000_0000+), 8250 UART,
// CLINT (mtime/mtimecmp), and syscon poweroff/reboot (0x1110_0000).
// =============================================================================
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define EXT_RAM_BYTES (64u * 1024u * 1024u)
#define EXT_RAM_WORDS (EXT_RAM_BYTES / 4u)
#define DEFAULT_IMEM_DEPTH 2048u
#define DEFAULT_DMEM_WORDS 4096u

// Canonical source socket IDs (matching mahoraga_pkg.vhd)
enum {
    SRC_NONE = 0, SRC_IMM, SRC_RFR0, SRC_RFR1, SRC_RFR2, SRC_RFR3,
    SRC_ALU0_RES, SRC_ALU1_RES, SRC_SHIFT0_RES, SRC_MUL0_RES,
    SRC_LSU0_RDATA, SRC_LSU1_RDATA, SRC_GCU0_PC, SRC_GCU0_CSR,
    SRC_B0, SRC_B1
};

static const uint8_t BUS_SRC_TBL[8][8] = {
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU0_RES, SRC_ALU1_RES,   SRC_LSU0_RDATA, SRC_GCU0_CSR},
    {SRC_NONE, SRC_IMM, SRC_RFR1, SRC_RFR2, SRC_ALU0_RES, SRC_SHIFT0_RES, SRC_LSU1_RDATA, SRC_GCU0_PC},
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU1_RES, SRC_SHIFT0_RES, SRC_MUL0_RES,   SRC_LSU0_RDATA},
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR3, SRC_ALU0_RES, SRC_MUL0_RES,   SRC_LSU1_RDATA, SRC_B0},
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU0_RES, SRC_ALU1_RES,   SRC_SHIFT0_RES, SRC_LSU0_RDATA},
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR3, SRC_ALU0_RES, SRC_ALU1_RES,   SRC_MUL0_RES,   SRC_LSU1_RDATA},
    {SRC_NONE, SRC_IMM, SRC_RFR0, SRC_RFR2, SRC_ALU0_RES, SRC_SHIFT0_RES, SRC_LSU0_RDATA, SRC_GCU0_PC},
    {SRC_NONE, SRC_IMM, SRC_RFR1, SRC_RFR3, SRC_ALU1_RES, SRC_MUL0_RES,   SRC_LSU1_RDATA, SRC_B1},
};

typedef struct {
    uint8_t bus;
    uint8_t guard;
    uint8_t src;
    uint8_t dst;
} Slot;

typedef struct {
    uint8_t  fmt;
    uint8_t  lane;
    uint8_t  repeat;
    uint8_t  halt;
    uint8_t  rfr_ind[2];
    uint8_t  rfr_addr[4];
    uint8_t  rfw_ind[2];
    uint8_t  rfw_addr[2];
    uint8_t  nslots;
    uint32_t imm;
    Slot     slots[8];
} DecInst;

static inline uint32_t u128_slice(uint64_t hi, uint64_t lo, int lsb, int width) {
    uint64_t mask = (width == 64) ? ~0ULL : ((1ULL << width) - 1ULL);
    if (lsb >= 64) return (uint32_t)((hi >> (lsb - 64)) & mask);
    if (lsb + width <= 64) return (uint32_t)((lo >> lsb) & mask);
    int lo_bits = 64 - lsb;
    uint64_t v = (lo >> lsb) | (hi << lo_bits);
    return (uint32_t)(v & mask);
}

static inline int32_t sext32(uint32_t v, int bits) {
    uint32_t s = 1u << (bits - 1);
    uint32_t m = (bits == 32) ? 0xFFFFFFFFu : ((1u << bits) - 1u);
    v &= m;
    return (v & s) ? (int32_t)(v | ~m) : (int32_t)v;
}

static void add_slot(DecInst *d, int b, uint32_t raw, int dbits) {
    uint8_t g = (uint8_t)((raw >> (3 + dbits)) & 7u);
    uint8_t s = (uint8_t)((raw >> dbits) & 7u);
    uint8_t dst = (uint8_t)(raw & ((1u << dbits) - 1u));
    uint8_t src = BUS_SRC_TBL[b][s];
    if (src != SRC_NONE && dst != 0) {
        Slot *sl = &d->slots[d->nslots++];
        sl->bus = (uint8_t)b;
        sl->guard = g;
        sl->src = src;
        sl->dst = dst;
    }
}

static void decode_inst(uint64_t hi, uint64_t lo, DecInst *d) {
    memset(d, 0, sizeof(*d));
    d->fmt    = (uint8_t)u128_slice(hi, lo, 126, 2);
    d->lane   = (uint8_t)u128_slice(hi, lo, 124, 2);
    d->repeat = (uint8_t)u128_slice(hi, lo, 120, 4);
    d->halt   = (uint8_t)u128_slice(hi, lo, 119, 1);

    uint32_t f_r0 = u128_slice(hi, lo, 111, 6);
    uint32_t f_r1 = u128_slice(hi, lo, 105, 6);
    uint32_t f_r2 = u128_slice(hi, lo, 100, 5);
    uint32_t f_r3 = u128_slice(hi, lo, 95, 5);
    uint32_t f_w0 = u128_slice(hi, lo, 89, 6);
    uint32_t f_w1 = u128_slice(hi, lo, 84, 5);

    d->rfr_ind[0]  = (uint8_t)((f_r0 >> 5) & 1u);
    d->rfr_addr[0] = (uint8_t)(f_r0 & 31u);
    d->rfr_ind[1]  = (uint8_t)((f_r1 >> 5) & 1u);
    d->rfr_addr[1] = (uint8_t)(f_r1 & 31u);
    d->rfr_addr[2] = (uint8_t)(32u + f_r2);
    d->rfr_addr[3] = (uint8_t)(32u + f_r3);
    d->rfw_ind[0]  = (uint8_t)((f_w0 >> 5) & 1u);
    d->rfw_addr[0] = (uint8_t)(f_w0 & 31u);
    d->rfw_ind[1]  = 0u;
    d->rfw_addr[1] = (uint8_t)(32u + f_w1);

    if (d->fmt == 0) {
        add_slot(d, 0, u128_slice(hi, lo, 73, 11), 5);
        add_slot(d, 1, u128_slice(hi, lo, 62, 11), 5);
        add_slot(d, 2, u128_slice(hi, lo, 51, 11), 5);
        add_slot(d, 3, u128_slice(hi, lo, 41, 10), 4);
        add_slot(d, 4, u128_slice(hi, lo, 31, 10), 4);
        add_slot(d, 6, u128_slice(hi, lo, 21, 10), 4);
        d->imm = (uint32_t)sext32((uint32_t)(lo & 0x1FFFFFu), 21);
    } else if (d->fmt == 1) {
        add_slot(d, 0, u128_slice(hi, lo, 73, 11), 5);
        add_slot(d, 1, u128_slice(hi, lo, 62, 11), 5);
        add_slot(d, 2, u128_slice(hi, lo, 51, 11), 5);
        add_slot(d, 3, u128_slice(hi, lo, 41, 10), 4);
        add_slot(d, 4, u128_slice(hi, lo, 31, 10), 4);
        add_slot(d, 5, u128_slice(hi, lo, 21, 10), 4);
        add_slot(d, 6, u128_slice(hi, lo, 11, 10), 4);
        add_slot(d, 7, u128_slice(hi, lo,  2,  9), 3);
        static const uint32_t lut[4] = {0u, 1u, 4u, 0xFFFFFFFFu};
        d->imm = lut[lo & 3u];
    } else if (d->fmt == 2) {
        add_slot(d, 0, u128_slice(hi, lo, 73, 11), 5);
        add_slot(d, 1, u128_slice(hi, lo, 62, 11), 5);
        add_slot(d, 4, u128_slice(hi, lo, 52, 10), 4);
        add_slot(d, 6, u128_slice(hi, lo, 42, 10), 4);
        add_slot(d, 5, u128_slice(hi, lo, 32, 10), 4);
        d->imm = (uint32_t)(lo & 0xFFFFFFFFu);
    }
}

typedef struct {
    uint32_t a, b, m, res;
    uint8_t  opc, lane, trig, fwe, fz, fc, fany, fall;
} AluState;

typedef struct {
    uint32_t a, b, c, res, pext_res;
    uint8_t  opc, lane, trig, pext_pend;
} ShiftState;

typedef struct {
    uint32_t a, b, acc, res, div_res, s1_dot;
    uint64_t s1_prod;
    uint8_t  opc, trig, s1_val, s1_opc, div_cnt;
} MulState;

typedef struct {
    uint32_t base, wdata, off, rdata, dmem_rdata;
    uint8_t  opc, req_pend, rsp_pend, rsp_opc, rsp_boff;
} LsuState;

typedef struct {
    DecInst  *imem;
    uint32_t  imem_depth;
    uint32_t *dmem;
    uint32_t  dmem_words;
    uint32_t  dmem_mask;
    uint32_t *ext_ram;
    int       linux_soc;
    int       alu_lat;

    uint32_t rf[64];
    uint32_t rf_ind_vec;
    uint8_t  if_valid, rep_act, halted;
    DecInst  imem_rdata, rep_inst;
    uint8_t  rep_cnt;
    uint32_t pc_fetch, pc_exec, link_reg, tbl_base, tbl_idx, gcu_a, gcu_csr;
    uint8_t  tbl_stride, tbl_jump_pend, gcu_redirect;
    uint8_t  wcoll_reg, wcoll_sticky, err_sticky, rf_sink_en, rf_sink_idx;
    uint8_t  fz, fc, fany, fall, fev, fb0, fb1;

    AluState   alu[2];
    ShiftState shf;
    MulState   mul;
    LsuState   lsu[2];

    // Linux SoC peripherals
    uint64_t clint_mtime, clint_mtimecmp;
    uint32_t mtime_div, mtime_div_cnt;
    uint32_t uart_rdata, clint_rdata, ext_rdata;
    uint8_t  sel_uart_q, sel_clint_q, sel_syscon_q, sel_ext_q;
    uint8_t  syscon_halt;
    uint32_t syscon_code;
    FILE    *uart_fp;
    int      uart_stdout;
    const char *stop_uart;
    size_t   stop_uart_len;
    size_t   stop_uart_pos;
    int      stop_uart_hit;
    uint64_t uart_tx_count;
} MahoragaSim;

static inline void eval_alu_lane(int w, uint32_t a, uint32_t b, uint32_t m, uint8_t opc,
                                 uint32_t *out_r, uint8_t *out_c, uint8_t *out_nz) {
    uint32_t mask = (w == 32) ? 0xFFFFFFFFu : ((1u << w) - 1u);
    uint32_t ua = a & mask, ub = b & mask, um = m & mask;
    int32_t sa = sext32(ua, w), sb = sext32(ub, w);
    int32_t max_s = (w == 32) ? 0x7FFFFFFF : ((1 << (w - 1)) - 1);
    int32_t min_s = (w == 32) ? (-2147483647 - 1) : (-(1 << (w - 1)));
    uint32_t res = 0; uint8_t c = 0;
    switch (opc) {
        case 0: { uint64_t s = (uint64_t)ua + (uint64_t)ub; res = (uint32_t)s & mask; c = (uint8_t)((s >> w) & 1u); break; }
        case 1: { int64_t d = (int64_t)ua - (int64_t)ub; res = (uint32_t)d & mask; c = (d < 0) ? 0u : 1u; break; }
        case 2: { int64_t s = (int64_t)sa + (int64_t)sb; if (s > max_s) { res = (uint32_t)max_s & mask; c = 1; } else if (s < min_s) { res = (uint32_t)min_s & mask; c = 1; } else res = (uint32_t)s & mask; break; }
        case 3: { int64_t d = (int64_t)sa - (int64_t)sb; if (d > max_s) { res = (uint32_t)max_s & mask; c = 1; } else if (d < min_s) { res = (uint32_t)min_s & mask; c = 1; } else res = (uint32_t)d & mask; break; }
        case 4: res = (uint32_t)(sa < sb ? sa : sb) & mask; break;
        case 5: res = (uint32_t)(sa > sb ? sa : sb) & mask; break;
        case 6: res = ua & ub; break;
        case 7: res = ua | ub; break;
        case 8: res = ua ^ ub; break;
        case 9: res = (~ub) & mask; break;
        case 10: res = (ua == ub) ? mask : 0u; break;
        case 11: res = (ua < ub) ? mask : 0u; break;
        case 12: res = (sa < sb) ? mask : 0u; break;
        case 13: res = (ua & um) | (ub & ((~um) & mask)); break;
        case 14: res = (ua > ub) ? mask : 0u; break; // CMP_GTU
        case 15: res = (sa > sb) ? mask : 0u; break; // CMP_GTS
    }
    *out_r = res; *out_c = c; *out_nz = (res != 0u) ? 1u : 0u;
}

static void eval_alu(AluState *a, uint32_t oa, uint32_t ob, uint32_t om, uint8_t opc, uint8_t lane) {
    uint32_t res = 0; uint8_t c = 0, any_f = 0, all_f = 1;
    if (lane == 0) {
        eval_alu_lane(32, oa, ob, om, opc, &res, &c, &any_f);
        all_f = any_f;
    } else if (lane == 1) {
        uint32_t r0, r1; uint8_t c0, c1, nz0, nz1;
        eval_alu_lane(16, oa, ob, om, opc, &r0, &c0, &nz0);
        eval_alu_lane(16, oa >> 16, ob >> 16, om >> 16, opc, &r1, &c1, &nz1);
        res = r0 | (r1 << 16); c = c1; any_f = nz0 | nz1; all_f = nz0 & nz1;
    } else {
        for (int k = 0; k < 4; k++) {
            uint32_t rk; uint8_t ck, nzk;
            eval_alu_lane(8, oa >> (k * 8), ob >> (k * 8), om >> (k * 8), opc, &rk, &ck, &nzk);
            res |= rk << (k * 8); if (k == 3) c = ck; any_f |= nzk; all_f &= nzk;
        }
    }
    a->res = res; a->fc = c; a->fany = any_f; a->fall = all_f;
    a->fz = (res == 0u) ? 1u : 0u;
}

static uint32_t eval_shift(uint32_t oa, uint32_t ob, uint32_t oc, uint8_t opc, uint8_t lane) {
    uint32_t res = 0;
    switch (opc) {
        case 0: // SLL
            if (lane == 1) { uint32_t s = ob & 15u; res = ((oa & 0xFFFFu) << s & 0xFFFFu) | ((((oa >> 16) & 0xFFFFu) << s & 0xFFFFu) << 16); }
            else if (lane == 2) { uint32_t s = ob & 7u; for (int k = 0; k < 4; k++) res |= ((((oa >> (k*8)) & 0xFFu) << s) & 0xFFu) << (k*8); }
            else res = oa << (ob & 31u);
            break;
        case 1: // SRL
            if (lane == 1) { uint32_t s = ob & 15u; res = ((oa & 0xFFFFu) >> s) | (((oa >> 16) & 0xFFFFu) >> s) << 16; }
            else if (lane == 2) { uint32_t s = ob & 7u; for (int k = 0; k < 4; k++) res |= (((oa >> (k*8)) & 0xFFu) >> s) << (k*8); }
            else res = oa >> (ob & 31u);
            break;
        case 2: // SRA
            if (lane == 1) { uint32_t s = ob & 15u; for (int k = 0; k < 2; k++) { int32_t lv = sext32(oa >> (k*16), 16); res |= (((uint32_t)(lv >> s)) & 0xFFFFu) << (k*16); } }
            else if (lane == 2) { uint32_t s = ob & 7u; for (int k = 0; k < 4; k++) { int32_t lv = sext32(oa >> (k*8), 8); res |= (((uint32_t)(lv >> s)) & 0xFFu) << (k*8); } }
            else res = (uint32_t)(((int32_t)oa) >> (ob & 31u));
            break;
        case 3: { uint32_t s = ob & 31u; res = s ? ((oa << s) | (oa >> (32u - s))) : oa; break; }
        case 4: { uint32_t s = ob & 31u; res = s ? ((oa >> s) | (oa << (32u - s))) : oa; break; }
        case 5: { uint32_t off = ob & 31u, wid = (ob >> 6) & 63u; uint32_t m = (wid >= 32u) ? 0xFFFFFFFFu : ((1u << wid) - 1u); res = (oa >> off) & m; break; }
        case 6: { uint32_t off = ob & 31u, wid = (ob >> 6) & 63u; uint32_t m = (wid >= 32u) ? 0xFFFFFFFFu : ((1u << wid) - 1u); m <<= off; res = (oa & ~m) | ((oc << off) & m); break; }
        case 7: { // PEXT
            int out_b = 0;
            uint32_t m = ob;
            while (m) {
                int bit = __builtin_ctz(m);
                if ((oa >> bit) & 1u) res |= (1u << out_b);
                out_b++;
                m &= m - 1u;
            }
            break;
        }
        case 8: res = ((oa & 0xFFu) << 24) | ((oa & 0xFF00u) << 8) | ((oa >> 8) & 0xFF00u) | ((oa >> 24) & 0xFFu); break;
        case 9: for (int k = 0; k < 4; k++) { int sel = (int)((ob >> (k*2)) & 3u); res |= ((oa >> (sel*8)) & 0xFFu) << (k*8); } break;
        case 10: res = (oa & 0xFFu) | ((ob & 0xFFu) << 8) | (((oa >> 8) & 0xFFu) << 16) | (((ob >> 8) & 0xFFu) << 24); break;
        case 11: res = (oa & 0xFFu) | (((oa >> 16) & 0xFFu) << 8) | ((ob & 0xFFu) << 16) | (((ob >> 16) & 0xFFu) << 24); break;
        case 12: res = (uint32_t)__builtin_popcount(oa); break;
        case 13: res = oa ? (uint32_t)__builtin_clz(oa) : 32u; break;
        case 14: res = 0xFFFFFFFFu; for (int k = 0; k < 4; k++) { if ((oa >> (k*8)) & 0xFFu) { res = (uint32_t)k; break; } } break;
    }
    return res;
}

static inline int eval_guard(uint8_t g, const MahoragaSim *s) {
    switch (g) {
        case 0: return 1;
        case 1: return s->fz;
        case 2: return !s->fz;
        case 3: return s->fb0;
        case 4: return !s->fb0;
        case 5: return s->fany;
        case 6: return !s->fb1;
        case 7: return s->fb1;
    }
    return 0;
}

static inline void compute_lsu_req(const LsuState *l, uint8_t *en, uint8_t *we,
                                   uint8_t *wstrb, uint32_t *addr, uint32_t *wdata) {
    if (!l->req_pend) { *en = *we = *wstrb = 0; *addr = *wdata = 0; return; }
    uint32_t eff = l->base + l->off;
    uint32_t boff = eff & 3u;
    uint8_t is_st = (l->opc >= 5 && l->opc <= 7) || (l->opc == 9);
    *en = 1; *addr = eff;
    if (!is_st) { *we = 0; *wstrb = 0; *wdata = 0; return; }
    *we = 1;
    if (l->opc == 5) { *wstrb = (uint8_t)(1u << boff); *wdata = (l->wdata & 0xFFu) << (boff * 8); }
    else if (l->opc == 6) { *wstrb = (uint8_t)(3u << boff); *wdata = (l->wdata & 0xFFFFu) << (boff * 8); }
    else { *wstrb = 0xFu; *wdata = l->wdata; }
}

static uint32_t read_csr(const MahoragaSim *s, uint32_t addr) {
    switch (addr & 0xFFu) {
        case 0x00: return s->wcoll_sticky | ((uint32_t)s->halted << 1) | ((uint32_t)s->err_sticky << 2);
        case 0x01: return s->fz | (s->fc << 1) | (s->fany << 2) | (s->fall << 3) |
                          (s->fev << 4) | (s->fb0 << 5) | (s->fb1 << 6);
        case 0x02: return s->link_reg;
        case 0x03: return ((uint32_t)s->rf_sink_en << 6) | (s->rf_sink_idx & 0x3Fu);
        case 0x10: return (32u << 24) | (8u << 16) | (2u << 12) | (2u << 8) | (1u << 4) | 1u;
        case 0x11: return 1u | 2u | (64u << 8) | (1u << 16);
        case 0x4A: return (8u << 4) | (1u << 8) | (((uint32_t)s->alu_lat & 3u) << 10) | (64u << 12) | (1u << 20) | (1u << 21);
        case 0x4B: return 2u | (2u << 4) | (1u << 8) | (1u << 12) | (1u << 13) | (4u << 16) | (1u << 24);
        case 0x4C: return 0u;
        case 0x4D: return 0x0070u;
        default:   return 0u;
    }
}

static inline void apply_wstrb(uint32_t *dst, uint32_t wdata, uint8_t wstrb) {
    uint32_t w = *dst;
    if (wstrb & 1u) w = (w & 0xFFFFFF00u) | (wdata & 0x000000FFu);
    if (wstrb & 2u) w = (w & 0xFFFF00FFu) | (wdata & 0x0000FF00u);
    if (wstrb & 4u) w = (w & 0xFF00FFFFu) | (wdata & 0x00FF0000u);
    if (wstrb & 8u) w = (w & 0x00FFFFFFu) | (wdata & 0xFF000000u);
    *dst = w;
}

static void step_sim(MahoragaSim *s, uint64_t cyc, FILE *trace_fp) {
    uint8_t en0, we0, ws0, en1, we1, ws1;
    uint32_t ad0, wd0, ad1, wd1;
    compute_lsu_req(&s->lsu[0], &en0, &we0, &ws0, &ad0, &wd0);
    compute_lsu_req(&s->lsu[1], &en1, &we1, &ws1, &ad1, &wd1);

    const DecInst inst_val = s->rep_act ? s->rep_inst : s->imem_rdata;
    const DecInst *inst = &inst_val;
    uint8_t gcu_redir_pre = s->gcu_redirect;
    uint8_t bundle_val = (s->if_valid && !gcu_redir_pre && !s->halted) ? 1u : 0u;
    uint8_t rep_last = (s->rep_act && s->rep_cnt == 1u) ? 1u : 0u;

    // RF effective addresses & reads
    uint8_t rfr_eff[4], rfw_eff[2];
    uint32_t rfr_data[4];
    rfr_eff[0] = (inst->rfr_ind[0] && (inst->rfr_addr[0] < 32u))
        ? (uint8_t)(((s->rf_ind_vec >> 5) + inst->rfr_addr[0]) & 31u) : inst->rfr_addr[0];
    rfr_eff[1] = (inst->rfr_ind[1] && (inst->rfr_addr[1] < 32u))
        ? (uint8_t)(((s->rf_ind_vec >> 10) + inst->rfr_addr[1]) & 31u) : inst->rfr_addr[1];
    rfr_eff[2] = inst->rfr_addr[2];
    rfr_eff[3] = inst->rfr_addr[3];
    rfw_eff[0] = (inst->rfw_ind[0] && (inst->rfw_addr[0] < 32u))
        ? (uint8_t)((s->rf_ind_vec + inst->rfw_addr[0]) & 31u) : inst->rfw_addr[0];
    rfw_eff[1] = inst->rfw_addr[1];
    for (int i = 0; i < 4; i++) rfr_data[i] = s->rf[rfr_eff[i]];

    uint8_t bus_active = 0;
    uint8_t rfw_we[2] = {0, 0}; uint32_t rfw_d[2] = {0, 0};
    uint8_t rf_ind_we = 0; uint32_t rf_ind_d = 0;
    uint8_t b0_we = 0, b0_d = 0, b1_we = 0, b1_d = 0;
    uint8_t alu_a_we[2] = {0, 0}, alu_m_we[2] = {0, 0}, alu_t_we[2] = {0, 0}, alu_t_op[2] = {0, 0};
    uint32_t alu_a_d[2] = {0, 0}, alu_m_d[2] = {0, 0}, alu_t_b[2] = {0, 0};
    uint8_t shf_a_we = 0, shf_c_we = 0, shf_t_we = 0, shf_t_op = 0;
    uint32_t shf_a_d = 0, shf_c_d = 0, shf_t_b = 0;
    uint8_t mul_a_we = 0, mul_t_we = 0, mul_t_op = 0;
    uint32_t mul_a_d = 0, mul_t_b = 0;
    uint8_t lsu_a_we[2] = {0, 0}, lsu_w_we[2] = {0, 0}, lsu_t_we[2] = {0, 0}, lsu_t_op[2] = {0, 0};
    uint32_t lsu_a_d[2] = {0, 0}, lsu_w_d[2] = {0, 0}, lsu_t_off[2] = {0, 0};
    uint8_t gcu_a_we = 0, gcu_t_we = 0, gcu_t_op = 0;
    uint32_t gcu_a_d = 0, gcu_t_b = 0;

    if (bundle_val) {
        for (int k = 0; k < inst->nslots; k++) {
            const Slot *sl = &inst->slots[k];
            if (!eval_guard(sl->guard, s)) continue;
            bus_active |= (uint8_t)(1u << sl->bus);
            uint32_t val = 0;
            switch (sl->src) {
                case SRC_IMM:        val = inst->imm; break;
                case SRC_RFR0:       val = rfr_data[0]; break;
                case SRC_RFR1:       val = rfr_data[1]; break;
                case SRC_RFR2:       val = rfr_data[2]; break;
                case SRC_RFR3:       val = rfr_data[3]; break;
                case SRC_ALU0_RES:   val = s->alu[0].res; break;
                case SRC_ALU1_RES:   val = s->alu[1].res; break;
                case SRC_SHIFT0_RES: val = s->shf.res; break;
                case SRC_MUL0_RES:   val = s->mul.res; break;
                case SRC_LSU0_RDATA: val = s->lsu[0].rdata; break;
                case SRC_LSU1_RDATA: val = s->lsu[1].rdata; break;
                case SRC_GCU0_PC:    val = s->pc_exec; break;
                case SRC_GCU0_CSR:   val = s->gcu_csr; break;
                case SRC_B0:         val = s->fb0; break;
                case SRC_B1:         val = s->fb1; break;
            }
            uint8_t d = sl->dst;
            switch (sl->bus) {
                case 0:
                    if (d == 1) { rfw_we[0] = 1; rfw_d[0] = val; }
                    else if (d == 2) { rf_ind_we = 1; rf_ind_d = val; }
                    else if (d == 3) { alu_a_we[0] = 1; alu_a_d[0] = val; }
                    else if (d == 4) { alu_m_we[0] = 1; alu_m_d[0] = val; }
                    else if (d >= 5 && d <= 18) { alu_t_we[0] = 1; alu_t_op[0] = (uint8_t)(d - 5); alu_t_b[0] = val; }
                    else if (d == 19) { alu_a_we[1] = 1; alu_a_d[1] = val; }
                    else if (d == 20) { lsu_a_we[0] = 1; lsu_a_d[0] = val; }
                    else if (d == 21) { gcu_a_we = 1; gcu_a_d = val; }
                    else if (d == 22) { rfw_we[1] = 1; rfw_d[1] = val; }
                    else if (d == 23) { b0_we = 1; b0_d = (uint8_t)(val & 1u); }
                    else if (d == 24) { b1_we = 1; b1_d = (uint8_t)(val & 1u); }
                    else if (d == 25) { alu_t_we[0] = 1; alu_t_op[0] = 14; alu_t_b[0] = val; }
                    else if (d == 26) { alu_t_we[0] = 1; alu_t_op[0] = 15; alu_t_b[0] = val; }
                    break;
                case 1:
                    if (d == 1) { rfw_we[0] = 1; rfw_d[0] = val; }
                    else if (d == 2) { rf_ind_we = 1; rf_ind_d = val; }
                    else if (d == 3) { alu_a_we[1] = 1; alu_a_d[1] = val; }
                    else if (d == 4) { alu_m_we[1] = 1; alu_m_d[1] = val; }
                    else if (d >= 5 && d <= 18) { alu_t_we[1] = 1; alu_t_op[1] = (uint8_t)(d - 5); alu_t_b[1] = val; }
                    else if (d == 19) { alu_a_we[0] = 1; alu_a_d[0] = val; }
                    else if (d == 20) { shf_a_we = 1; shf_a_d = val; }
                    else if (d == 21) { lsu_a_we[1] = 1; lsu_a_d[1] = val; }
                    else if (d == 22) { rfw_we[1] = 1; rfw_d[1] = val; }
                    else if (d == 23) { b0_we = 1; b0_d = (uint8_t)(val & 1u); }
                    else if (d == 24) { b1_we = 1; b1_d = (uint8_t)(val & 1u); }
                    else if (d == 25) { alu_t_we[1] = 1; alu_t_op[1] = 14; alu_t_b[1] = val; }
                    else if (d == 26) { alu_t_we[1] = 1; alu_t_op[1] = 15; alu_t_b[1] = val; }
                    break;
                case 2:
                    if (d == 1) { rfw_we[0] = 1; rfw_d[0] = val; }
                    else if (d == 2) { rf_ind_we = 1; rf_ind_d = val; }
                    else if (d == 3) { shf_a_we = 1; shf_a_d = val; }
                    else if (d == 4) { shf_c_we = 1; shf_c_d = val; }
                    else if (d >= 5 && d <= 19) { shf_t_we = 1; shf_t_op = (uint8_t)(d - 5); shf_t_b = val; }
                    else if (d == 20) { alu_a_we[0] = 1; alu_a_d[0] = val; }
                    else if (d == 21) { alu_a_we[1] = 1; alu_a_d[1] = val; }
                    else if (d == 22) { rfw_we[1] = 1; rfw_d[1] = val; }
                    else if (d == 23) { b0_we = 1; b0_d = (uint8_t)(val & 1u); }
                    else if (d == 24) { b1_we = 1; b1_d = (uint8_t)(val & 1u); }
                    break;
                case 3:
                    if (d == 1) { rfw_we[0] = 1; rfw_d[0] = val; }
                    else if (d == 2) { rf_ind_we = 1; rf_ind_d = val; }
                    else if (d == 3) { mul_a_we = 1; mul_a_d = val; }
                    else if (d >= 4 && d <= 13) { mul_t_we = 1; mul_t_op = (uint8_t)(d - 4); mul_t_b = val; }
                    else if (d == 14) { rfw_we[1] = 1; rfw_d[1] = val; }
                    break;
                case 4:
                    if (d == 1) { rfw_we[0] = 1; rfw_d[0] = val; }
                    else if (d == 2) { lsu_a_we[0] = 1; lsu_a_d[0] = val; }
                    else if (d == 3) { lsu_w_we[0] = 1; lsu_w_d[0] = val; }
                    else if (d >= 4 && d <= 13) { lsu_t_we[0] = 1; lsu_t_op[0] = (uint8_t)(d - 4); lsu_t_off[0] = val; }
                    else if (d == 14) { rfw_we[1] = 1; rfw_d[1] = val; }
                    break;
                case 5:
                    if (d == 1) { rfw_we[0] = 1; rfw_d[0] = val; }
                    else if (d == 2) { lsu_a_we[1] = 1; lsu_a_d[1] = val; }
                    else if (d == 3) { lsu_w_we[1] = 1; lsu_w_d[1] = val; }
                    else if (d >= 4 && d <= 13) { lsu_t_we[1] = 1; lsu_t_op[1] = (uint8_t)(d - 4); lsu_t_off[1] = val; }
                    else if (d == 14) { rfw_we[1] = 1; rfw_d[1] = val; }
                    break;
                case 6:
                    if (d == 1) { rfw_we[0] = 1; rfw_d[0] = val; }
                    else if (d == 2) { rf_ind_we = 1; rf_ind_d = val; }
                    else if (d == 3) { gcu_a_we = 1; gcu_a_d = val; }
                    else if (d >= 4 && d <= 9) { gcu_t_we = 1; gcu_t_op = (uint8_t)(d - 4); gcu_t_b = val; }
                    else if (d == 10) { rfw_we[1] = 1; rfw_d[1] = val; }
                    else if (d == 11) { b0_we = 1; b0_d = (uint8_t)(val & 1u); }
                    else if (d == 12) { b1_we = 1; b1_d = (uint8_t)(val & 1u); }
                    break;
                case 7:
                    if (d == 1) { rfw_we[0] = 1; rfw_d[0] = val; }
                    else if (d == 2) { rf_ind_we = 1; rf_ind_d = val; }
                    else if (d == 3) { alu_a_we[0] = 1; alu_a_d[0] = val; }
                    else if (d == 4) { alu_a_we[1] = 1; alu_a_d[1] = val; }
                    else if (d == 5) { shf_a_we = 1; shf_a_d = val; }
                    else if (d == 6) { mul_a_we = 1; mul_a_d = val; }
                    else if (d == 7) { lsu_w_we[0] = 1; lsu_w_d[0] = val; }
                    break;
            }
        }
    }

    if (trace_fp) {
        fprintf(trace_fp, "CYC=%llu VAL=%u PC=%08X MOVES=%02X RFWE=%u RFWA=%02u RFWD=%08X FLG=%u%u%u%u%u MEMWE0=%u MEMA0=%08X MEMD0=%08X MEMWE1=%u MEMA1=%08X MEMD1=%08X\n",
                (unsigned long long)cyc, bundle_val, s->pc_exec, bus_active,
                rfw_we[0], rfw_eff[0], rfw_d[0],
                s->fz, s->fc, s->fany, s->fall, s->fev,
                we0, ad0, wd0, we1, ad1, wd1);
    }

    // --- Clock Edge Updates ---
    // IMEM
    if (!s->halted) {
        uint32_t idx = (s->pc_fetch >> 4) % s->imem_depth;
        s->imem_rdata = s->imem[idx];
    }

    // Pre-edge DMEM/MMIO response snapshot for LSU0/LSU1
    uint32_t rdata_pre0;
    if (s->linux_soc) {
        if (s->sel_uart_q)        rdata_pre0 = s->uart_rdata;
        else if (s->sel_clint_q)  rdata_pre0 = s->clint_rdata;
        else if (s->sel_syscon_q) rdata_pre0 = 0u;
        else if (s->sel_ext_q)    rdata_pre0 = s->ext_rdata;
        else                      rdata_pre0 = s->lsu[0].dmem_rdata;
    } else {
        rdata_pre0 = s->lsu[0].dmem_rdata;
    }
    uint32_t rdata_pre1 = s->lsu[1].dmem_rdata;

    // Decode LSU0 target for Linux SoC
    uint8_t sel_uart = 0, sel_clint = 0, sel_syscon = 0, sel_ext = 0, bram_en0 = en0;
    if (s->linux_soc) {
        uint64_t pre_mt = s->clint_mtime;
        if (++s->mtime_div_cnt >= s->mtime_div) {
            s->mtime_div_cnt = 0;
            s->clint_mtime++;
        }
        if (en0) {
            if ((ad0 & 0xFFFFF000u) == 0x10000000u)      sel_uart = 1;
            else if ((ad0 & 0xFFFF0000u) == 0x11000000u) sel_clint = 1;
            else if ((ad0 & 0xFFFFF000u) == 0x11100000u) sel_syscon = 1;
            else if (ad0 & 0x80000000u)                  sel_ext = 1;
            bram_en0 = (!sel_uart && !sel_clint && !sel_syscon && !sel_ext);
            s->sel_uart_q = sel_uart;
            s->sel_clint_q = sel_clint;
            s->sel_syscon_q = sel_syscon;
            s->sel_ext_q = sel_ext;
        }
        if (sel_uart) {
            uint32_t off = ad0 & 7u;
            if (we0) {
                if (off == 0u && (ws0 & 1u)) {
                    uint8_t ch = (uint8_t)(wd0 & 0xFFu);
                    s->uart_tx_count++;
                    if (s->uart_fp) { fputc(ch, s->uart_fp); fflush(s->uart_fp); }
                    if (s->uart_stdout) { fputc(ch, stdout); fflush(stdout); }
                    if (s->stop_uart && !s->stop_uart_hit) {
                        if ((char)ch == s->stop_uart[s->stop_uart_pos]) {
                            if (++s->stop_uart_pos == s->stop_uart_len) s->stop_uart_hit = 1;
                        } else {
                            s->stop_uart_pos = ((char)ch == s->stop_uart[0]) ? 1u : 0u;
                        }
                    }
                }
            } else {
                if (off == 0u) s->uart_rdata = 0u;
                else if (off == 5u) s->uart_rdata = 0x00006060u;
                else if (off == 4u) s->uart_rdata = 0x00006000u;
                else s->uart_rdata = 0u;
            }
        }
        if (sel_clint) {
            uint32_t off = ad0 & 0xFFFFu;
            if (we0) {
                if (off == 0x4000u) s->clint_mtimecmp = (s->clint_mtimecmp & 0xFFFFFFFF00000000ULL) | wd0;
                else if (off == 0x4004u) s->clint_mtimecmp = (s->clint_mtimecmp & 0xFFFFFFFFULL) | ((uint64_t)wd0 << 32);
                else if (off == 0xBFF8u) s->clint_mtime = (s->clint_mtime & 0xFFFFFFFF00000000ULL) | wd0;
                else if (off == 0xBFFCu) s->clint_mtime = (s->clint_mtime & 0xFFFFFFFFULL) | ((uint64_t)wd0 << 32);
            } else {
                // Note: clint_mtime reflects pre-edge value matching VHDL non-blocking assignment
                if (off == 0x4000u) s->clint_rdata = (uint32_t)(s->clint_mtimecmp & 0xFFFFFFFFu);
                else if (off == 0x4004u) s->clint_rdata = (uint32_t)(s->clint_mtimecmp >> 32);
                else if (off == 0xBFF8u) s->clint_rdata = (uint32_t)(pre_mt & 0xFFFFFFFFu);
                else if (off == 0xBFFCu) s->clint_rdata = (uint32_t)(pre_mt >> 32);
                else s->clint_rdata = 0u;
            }
        }
        if (sel_syscon && we0) {
            s->syscon_code = wd0;
            uint16_t lo16 = (uint16_t)(wd0 & 0xFFFFu);
            if (lo16 == 0x5555u || lo16 == 0x7777u) {
                s->syscon_halt = 1;
                s->halted = 1;
            }
        }
        if (sel_ext) {
            uint32_t eidx = ((ad0 & 0x7FFFFFFFu) >> 2) % EXT_RAM_WORDS;
            s->ext_rdata = s->ext_ram[eidx];
            if (we0) apply_wstrb(&s->ext_ram[eidx], wd0, ws0);
        }
    }

    // Internal TDP BRAM
    uint32_t idx0 = (ad0 >> 2) & s->dmem_mask;
    uint32_t idx1 = (ad1 >> 2) & s->dmem_mask;
    if (bram_en0) s->lsu[0].dmem_rdata = s->dmem[idx0];
    if (en1)      s->lsu[1].dmem_rdata = s->dmem[idx1];
    uint8_t wcoll_pulse = 0;
    if (en1 && we1) {
        if (bram_en0 && we0 && idx0 == idx1) wcoll_pulse = 1;
        else apply_wstrb(&s->dmem[idx1], wd1, ws1);
    }
    if (bram_en0 && we0) apply_wstrb(&s->dmem[idx0], wd0, ws0);

    // RF writes
    if (rf_ind_we) s->rf_ind_vec = rf_ind_d & 0x7FFFu;
    if (rfw_we[0] && !(s->rf_sink_en && rfw_eff[0] == s->rf_sink_idx)) s->rf[rfw_eff[0]] = rfw_d[0];
    if (rfw_we[1] && !(s->rf_sink_en && rfw_eff[1] == s->rf_sink_idx)) s->rf[rfw_eff[1]] = rfw_d[1];

    // ALU (snapshot pre-edge flags for GCU)
    uint8_t pfwe[2] = {s->alu[0].fwe, s->alu[1].fwe};
    uint8_t pfz[2]  = {s->alu[0].fz,  s->alu[1].fz};
    uint8_t pfc[2]  = {s->alu[0].fc,  s->alu[1].fc};
    uint8_t pfa[2]  = {s->alu[0].fany,s->alu[1].fany};
    uint8_t pfl[2]  = {s->alu[0].fall,s->alu[1].fall};
    for (int i = 0; i < 2; i++) {
        AluState *a = &s->alu[i];
        if (s->alu_lat == 1) {
            if (alu_t_we[i]) {
                uint32_t oa = alu_a_we[i] ? alu_a_d[i] : a->a;
                uint32_t om = alu_m_we[i] ? alu_m_d[i] : a->m;
                eval_alu(a, oa, alu_t_b[i], om, alu_t_op[i], inst->lane);
                a->fwe = 1;
            } else {
                a->fwe = 0;
            }
        } else {
            a->fwe = a->trig;
            if (a->trig) eval_alu(a, a->a, a->b, a->m, a->opc, a->lane);
            if (alu_t_we[i]) { a->b = alu_t_b[i]; a->opc = alu_t_op[i]; a->lane = inst->lane; a->trig = 1; }
            else a->trig = 0;
        }
        if (alu_a_we[i]) a->a = alu_a_d[i];
        if (alu_m_we[i]) a->m = alu_m_d[i];
    }

    // SHIFT_PERM (2-stage PEXT)
    if (s->shf.pext_pend) { s->shf.res = s->shf.pext_res; s->shf.pext_pend = 0; }
    if (s->shf.trig) {
        if (s->shf.opc == 7) {
            s->shf.pext_res = eval_shift(s->shf.a, s->shf.b, s->shf.c, 7, s->shf.lane);
            s->shf.pext_pend = 1;
        } else {
            s->shf.res = eval_shift(s->shf.a, s->shf.b, s->shf.c, s->shf.opc, s->shf.lane);
        }
    }
    if (shf_a_we) s->shf.a = shf_a_d;
    if (shf_c_we) s->shf.c = shf_c_d;
    s->shf.trig = shf_t_we;
    if (shf_t_we) { s->shf.b = shf_t_b; s->shf.opc = shf_t_op; s->shf.lane = inst->lane; }

    // MUL_DIV (2-stage MUL/MAC/DOT + 32-cycle iterative DIV/REM)
    MulState *m = &s->mul;
    if (m->div_cnt > 0) {
        if (m->div_cnt == 1) { m->res = m->div_res; m->div_cnt = 0; }
        else m->div_cnt--;
    }
    if (m->s1_val) {
        switch (m->s1_opc) {
            case 0: m->res = (uint32_t)(m->s1_prod & 0xFFFFFFFFu); break;
            case 1: case 2: case 3: m->res = (uint32_t)(m->s1_prod >> 32); break;
            case 4: m->acc += (uint32_t)(m->s1_prod & 0xFFFFFFFFu); m->res = m->acc; break;
            case 5: m->res = m->s1_dot; break;
            default: m->res = 0u; break;
        }
    }
    m->s1_val = 0;
    if (m->trig) {
        if (m->opc <= 4) {
            int64_t ae = (m->opc == 2) ? (int64_t)(uint64_t)m->a : (int64_t)(int32_t)m->a;
            int64_t be = (m->opc == 2 || m->opc == 3) ? (int64_t)(uint64_t)m->b : (int64_t)(int32_t)m->b;
            m->s1_prod = (uint64_t)(ae * be);
            m->s1_opc = m->opc; m->s1_val = 1;
        } else if (m->opc == 5) {
            int32_t dot = 0;
            for (int k = 0; k < 4; k++) {
                int8_t ba = (int8_t)((m->a >> (k*8)) & 0xFFu);
                int8_t bb = (int8_t)((m->b >> (k*8)) & 0xFFu);
                dot += (int32_t)ba * (int32_t)bb;
            }
            m->s1_dot = (uint32_t)dot; m->s1_opc = 5; m->s1_val = 1;
        } else if (m->opc >= 6 && m->opc <= 9) {
            uint32_t ua = m->a, ub = m->b;
            int32_t sa = (int32_t)ua, sb = (int32_t)ub;
            if (ub == 0u) {
                m->res = (m->opc == 6 || m->opc == 7) ? 0xFFFFFFFFu : ua;
            } else if ((m->opc == 6 || m->opc == 8) && sa == (-2147483647 - 1) && sb == -1) {
                m->res = (m->opc == 6) ? 0x80000000u : 0u;
            } else {
                uint32_t r = 0;
                if (m->opc == 6) r = (uint32_t)(sa / sb);
                else if (m->opc == 7) r = ua / ub;
                else if (m->opc == 8) r = (uint32_t)(sa % sb);
                else r = ua % ub;
                m->div_res = r; m->div_cnt = 32;
            }
        }
    }
    if (mul_a_we) m->a = mul_a_d;
    m->trig = mul_t_we;
    if (mul_t_we) { m->b = mul_t_b; m->opc = mul_t_op; }

    // LSU
    uint32_t rdp[2] = {rdata_pre0, rdata_pre1};
    for (int p = 0; p < 2; p++) {
        LsuState *l = &s->lsu[p];
        if (l->rsp_pend) {
            uint32_t raw = rdp[p] >> (l->rsp_boff * 8);
            if (l->rsp_opc == 0)      l->rdata = (uint32_t)sext32(raw & 0xFFu, 8);
            else if (l->rsp_opc == 1) l->rdata = raw & 0xFFu;
            else if (l->rsp_opc == 2) l->rdata = (uint32_t)sext32(raw & 0xFFFFu, 16);
            else if (l->rsp_opc == 3) l->rdata = raw & 0xFFFFu;
            else                      l->rdata = rdp[p];
        }
        uint8_t is_st = (l->opc >= 5 && l->opc <= 7) || (l->opc == 9);
        if (l->req_pend && !is_st) {
            l->rsp_pend = 1; l->rsp_opc = l->opc; l->rsp_boff = (uint8_t)((l->base + l->off) & 3u);
        } else l->rsp_pend = 0;
        if (lsu_a_we[p]) l->base = lsu_a_d[p];
        if (lsu_w_we[p]) l->wdata = lsu_w_d[p];
        if (lsu_t_we[p]) { l->off = lsu_t_off[p]; l->opc = lsu_t_op[p]; l->req_pend = 1; }
        else l->req_pend = 0;
    }

    // GCU
    if (s->wcoll_reg) s->wcoll_sticky = 1;
    s->wcoll_reg = wcoll_pulse;
    for (int i = 1; i >= 0; i--) {
        if (pfwe[i]) { s->fz = pfz[i]; s->fc = pfc[i]; s->fany = pfa[i]; s->fall = pfl[i]; }
    }
    if (b0_we) s->fb0 = b0_d;
    if (b1_we) s->fb1 = b1_d;
    if (gcu_a_we) s->gcu_a = gcu_a_d;

    int trig_br = 0; uint32_t redir_target = 0;
    if (s->tbl_jump_pend) {
        s->tbl_jump_pend = 0; trig_br = 1;
        redir_target = s->tbl_base + (s->tbl_idx << s->tbl_stride);
    } else if (gcu_t_we) {
        if (gcu_t_op == 0) { trig_br = 1; redir_target = gcu_t_b; }
        else if (gcu_t_op == 1) { s->link_reg = s->pc_exec + 16u; trig_br = 1; redir_target = gcu_t_b; }
        else if (gcu_t_op == 2) { s->tbl_base = gcu_t_b; s->tbl_stride = (uint8_t)(s->gcu_a & 0xFu); }
        else if (gcu_t_op == 3) { s->tbl_idx = gcu_t_b; s->tbl_jump_pend = 1; }
        else if (gcu_t_op == 4) { s->gcu_csr = read_csr(s, gcu_t_b); }
        else if (gcu_t_op == 5) {
            uint32_t caddr = gcu_t_b & 0xFFu;
            if (caddr == 0x00u) {
                if ((s->gcu_a & 1u) == 0u) s->wcoll_sticky = 0;
                if ((s->gcu_a & 4u) == 0u) s->err_sticky = 0;
            } else if (caddr == 0x03u) {
                s->rf_sink_en = (uint8_t)((s->gcu_a >> 6) & 1u);
                s->rf_sink_idx = (uint8_t)(s->gcu_a & 0x3Fu);
            }
        }
    }

    s->gcu_redirect = trig_br ? 1u : 0u;
    rep_last = (s->rep_cnt == 1u) ? 1u : 0u;
    if (!s->halted) {
        if (trig_br) {
            s->rep_cnt = 0;
            s->pc_fetch = redir_target;
        } else if (bundle_val && inst->halt && s->rep_cnt == 0u) {
            s->halted = 1;
        } else if (bundle_val && s->rep_cnt != 0u) {
            s->rep_cnt--;
            if (s->rep_cnt == 0u) {
                s->pc_exec = s->pc_fetch;
                s->pc_fetch += 16u;
            }
        } else if (bundle_val && inst->repeat != 0u) {
            s->rep_cnt = inst->repeat;
        } else {
            s->pc_exec = s->pc_fetch;
            s->pc_fetch += 16u;
        }
    }
    if (!s->halted) {
        s->if_valid = 1;
        if (gcu_redir_pre) s->rep_act = 0;
        else if (bundle_val && inst->repeat != 0u && !s->rep_act) {
            s->rep_act = 1; s->rep_inst = *inst;
        } else if (s->rep_act && rep_last) {
            s->rep_act = 0;
        }
    }
}

static int load_hex128(const char *path, DecInst **out, uint32_t *out_depth) {
    FILE *fp = fopen(path, "r");
    if (!fp) { perror(path); return -1; }
    uint32_t cap = DEFAULT_IMEM_DEPTH, n = 0;
    DecInst *arr = (DecInst *)calloc(cap, sizeof(DecInst));
    char line[256];
    while (fgets(line, sizeof(line), fp)) {
        char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '\0' || *p == '\n' || *p == '\r') continue;
        char hbuf[17], lbuf[17];
        size_t len = strspn(p, "0123456789abcdefABCDEF");
        if (len < 16) continue;
        if (len == 32) {
            memcpy(hbuf, p, 16); hbuf[16] = 0;
            memcpy(lbuf, p + 16, 16); lbuf[16] = 0;
        } else {
            char pad[33]; memset(pad, '0', 32); pad[32] = 0;
            memcpy(pad + (32 - len), p, len);
            memcpy(hbuf, pad, 16); hbuf[16] = 0;
            memcpy(lbuf, pad + 16, 16); lbuf[16] = 0;
        }
        uint64_t hi = strtoull(hbuf, NULL, 16);
        uint64_t lo = strtoull(lbuf, NULL, 16);
        if (n >= cap) {
            cap *= 2;
            arr = (DecInst *)realloc(arr, cap * sizeof(DecInst));
        }
        decode_inst(hi, lo, &arr[n++]);
    }
    fclose(fp);
    *out = arr; *out_depth = cap;
    return 0;
}

static int load_ext_file(const char *path, uint32_t *ext_ram, uint32_t byte_off) {
    FILE *fp = fopen(path, "rb");
    if (!fp) { perror(path); return -1; }
    size_t len = strlen(path);
    if (len >= 4 && strcmp(path + len - 4, ".hex") == 0) {
        fclose(fp);
        fp = fopen(path, "r");
        if (!fp) return -1;
        char line[128];
        uint32_t widx = byte_off >> 2;
        while (fgets(line, sizeof(line), fp) && widx < EXT_RAM_WORDS) {
            char *p = line;
            while (*p == ' ' || *p == '\t') p++;
            if (*p == '\0' || *p == '\n' || *p == '\r') continue;
            ext_ram[widx++] = (uint32_t)strtoul(p, NULL, 16);
        }
        fclose(fp);
        return 0;
    }
    fseek(fp, 0, SEEK_END);
    long sz = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    if (byte_off + (uint32_t)sz > EXT_RAM_BYTES) {
        fprintf(stderr, "File %s too large for 64 MiB RAM\n", path);
        fclose(fp);
        return -1;
    }
    size_t got = fread((uint8_t *)ext_ram + byte_off, 1, (size_t)sz, fp);
    fclose(fp);
    fprintf(stderr, "[fast_sim] Loaded %zu bytes from %s at 0x%08X\n", got, path, 0x80000000u + byte_off);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "Usage: %s <imem.hex> [--alu-lat 1|2] [--max-cycles N] [--linux-soc] [--ext-ram file] [--ext-dtb file] [--dtb-addr hex] [--uart-out file] [--uart-stdout] [--trace file]\n", argv[0]);
        return 2;
    }
    const char *imem_path = argv[1];
    const char *ext_path = NULL, *dtb_path = NULL, *uart_path = NULL, *trace_path = NULL;
    const char *s_stop_uart_arg = NULL;
    uint32_t dtb_addr = 0x80400000u, ext_ram_addr = 0x80000000u, boot_pc = 0u;
    uint32_t dmem_words = DEFAULT_DMEM_WORDS;
    uint64_t max_cycles = 1000000ULL;
    uint32_t mtime_div = 1u;
    int alu_lat = 2, linux_soc = 0, uart_stdout = 0, has_boot_pc = 0;

    for (int i = 2; i < argc; i++) {
        if (!strcmp(argv[i], "--alu-lat") && i + 1 < argc) alu_lat = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--max-cycles") && i + 1 < argc) max_cycles = strtoull(argv[++i], NULL, 10);
        else if (!strcmp(argv[i], "--mtime-div") && i + 1 < argc) mtime_div = (uint32_t)strtoul(argv[++i], NULL, 10);
        else if (!strcmp(argv[i], "--dmem-words") && i + 1 < argc) dmem_words = (uint32_t)strtoul(argv[++i], NULL, 0);
        else if (!strcmp(argv[i], "--ext-ram-addr") && i + 1 < argc) ext_ram_addr = (uint32_t)strtoul(argv[++i], NULL, 0);
        else if (!strcmp(argv[i], "--boot-pc") && i + 1 < argc) { boot_pc = (uint32_t)strtoul(argv[++i], NULL, 0); has_boot_pc = 1; }
        else if (!strcmp(argv[i], "--linux-soc")) linux_soc = 1;
        else if (!strcmp(argv[i], "--ext-ram") && i + 1 < argc) ext_path = argv[++i];
        else if (!strcmp(argv[i], "--ext-dtb") && i + 1 < argc) dtb_path = argv[++i];
        else if (!strcmp(argv[i], "--dtb-addr") && i + 1 < argc) dtb_addr = (uint32_t)strtoul(argv[++i], NULL, 0);
        else if (!strcmp(argv[i], "--uart-out") && i + 1 < argc) uart_path = argv[++i];
        else if (!strcmp(argv[i], "--uart-stdout")) uart_stdout = 1;
        else if (!strcmp(argv[i], "--stop-uart") && i + 1 < argc) s_stop_uart_arg = argv[++i];
        else if (!strcmp(argv[i], "--trace") && i + 1 < argc) trace_path = argv[++i];
    }

    MahoragaSim *s = (MahoragaSim *)calloc(1, sizeof(MahoragaSim));
    if (dmem_words == 0 || (dmem_words & (dmem_words - 1u)) != 0) {
        fprintf(stderr, "Error: --dmem-words must be a power of 2\n");
        return 2;
    }
    s->dmem_words = dmem_words;
    s->dmem_mask = dmem_words - 1u;
    s->dmem = (uint32_t *)calloc(dmem_words, sizeof(uint32_t));
    s->alu_lat = alu_lat;
    s->linux_soc = linux_soc;
    s->tbl_stride = 4;
    s->clint_mtimecmp = ~0ULL;
    s->mtime_div = mtime_div ? mtime_div : 1u;
    s->uart_stdout = uart_stdout;
    if (s_stop_uart_arg && s_stop_uart_arg[0]) {
        s->stop_uart = s_stop_uart_arg;
        s->stop_uart_len = strlen(s_stop_uart_arg);
    }

    if (load_hex128(imem_path, &s->imem, &s->imem_depth) != 0) return 1;
    if (linux_soc || ext_path || dtb_path) {
        s->linux_soc = 1;
        s->ext_ram = (uint32_t *)calloc(EXT_RAM_WORDS, sizeof(uint32_t));
        if (ext_path && load_ext_file(ext_path, s->ext_ram, ext_ram_addr & 0x7FFFFFFFu) != 0) return 1;
        if (dtb_path) {
            uint32_t off = dtb_addr & 0x7FFFFFFFu;
            if (load_ext_file(dtb_path, s->ext_ram, off) != 0) return 1;
            s->dmem[1] = dtb_addr;
        }
        if (has_boot_pc) s->dmem[2] = boot_pc;
    }
    if (uart_path) s->uart_fp = fopen(uart_path, "wb");
    FILE *trace_fp = trace_path ? fopen(trace_path, "w") : NULL;

    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    uint64_t cyc = 0;
    for (cyc = 0; cyc < max_cycles && !s->halted && !s->stop_uart_hit; cyc++) {
        step_sim(s, cyc, trace_fp);
    }
    clock_gettime(CLOCK_MONOTONIC, &t1);
    double dt = (double)(t1.tv_sec - t0.tv_sec) + (double)(t1.tv_nsec - t0.tv_nsec) * 1e-9;
    double mcycs = dt > 0 ? ((double)cyc / dt / 1e6) : 0.0;

    if (trace_fp) fclose(trace_fp);
    if (s->uart_fp) fclose(s->uart_fp);

    fprintf(stderr, "[fast_sim] Simulated %llu cycles in %.3f s (%.2f Mcyc/s) | halted=%u dmem[0]=0x%08X syscon=%u/0x%08X uart_tx=%llu\n",
            (unsigned long long)cyc, dt, mcycs, s->halted, s->dmem[0],
            s->syscon_halt, s->syscon_code, (unsigned long long)s->uart_tx_count);
    if (s->linux_soc) {
        uint64_t g_ins = ((uint64_t)s->dmem[0x24>>2] << 32) | s->rf[34];
        fprintf(stderr, "[fast_sim] Guest: pc=0x%08X priv=%u satp=0x%08X minstret=%llu (HCPI=%.2f) mcycle=%u mstatus=0x%08X stvec=0x%08X sepc=0x%08X scause=0x%08X stval=0x%08X sie=0x%08X sip=0x%08X\n",
                s->rf[32], s->rf[59], s->rf[56], (unsigned long long)g_ins,
                g_ins ? ((double)cyc / (double)g_ins) : 0.0, s->rf[54], s->rf[39],
                s->dmem[0x10>>2], s->dmem[0x18>>2], s->dmem[0x1C>>2], s->dmem[0x20>>2],
                s->rf[45], s->rf[46]);
        fprintf(stderr, "[fast_sim] Regs : ra=0x%08X sp=0x%08X a0=0x%08X a1=0x%08X a2=0x%08X a3=0x%08X a7=0x%08X t0=0x%08X s0=0x%08X raw_inst=0x%08X\n",
                s->rf[1], s->rf[2], s->rf[10], s->rf[11], s->rf[12], s->rf[13], s->rf[17], s->rf[5], s->rf[8], s->rf[33]);
    }
    free(s->imem);
    free(s->dmem);
    if (s->ext_ram) free(s->ext_ram);
    free(s);
    return 0;
}
