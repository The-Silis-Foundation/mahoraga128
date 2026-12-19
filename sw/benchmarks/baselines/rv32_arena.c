// SPDX-License-Identifier: Apache-2.0
// 7-Workload (9 sub-benchmarks) RV32IM Arena Firmware (PicoRV32 / NEORV32 / GEMMrv32)
#include <stdint.h>
#include "../bench_common.h"
#include "../../compiler/mahoraga_intrinsics.h"

#define ARENA_OUT_ADDR  ((volatile uint32_t *)0x90000000U)
#define ARENA_HALT_ADDR ((volatile uint32_t *)0x90000004U)

#ifdef GEMMRV32_CFS
#define CFS_BASE        ((volatile uint32_t *)0xFFEB0000U)
static void hw_gemm_tile(const int8_t *A, const int8_t *B, int32_t *C,
                         int stride_A, int stride_B, int stride_C,
                         int tile_M, int tile_K, int tile_N,
                         int clear, int store) {
    CFS_BASE[0] = (uint32_t)A;
    CFS_BASE[1] = (uint32_t)B;
    CFS_BASE[2] = (uint32_t)C;
    CFS_BASE[3] = (uint32_t)stride_A;
    CFS_BASE[4] = (uint32_t)stride_B;
    CFS_BASE[5] = (uint32_t)stride_C;
    CFS_BASE[7] = ((uint32_t)(tile_M & 0xFF) << 16U) | ((uint32_t)(tile_K & 0xFF) << 8U) | (uint32_t)(tile_N & 0xFF);
    uint32_t cmd = 1U;
    if (clear) cmd |= 2U;
    if (store) cmd |= 4U;
    __asm__ volatile("fence" ::: "memory");
    CFS_BASE[6] = cmd;
    while ((CFS_BASE[6] & (1U << 2U)) == 0U) {}
    CFS_BASE[6] = 0U;
    while ((CFS_BASE[6] & (1U << 2U)) != 0U) {}
    __asm__ volatile("fence" ::: "memory");
}
#endif

static inline uint32_t rdcycle32(void) {
    uint32_t c;
    __asm__ volatile("rdcycle %0" : "=r"(c));
    return c;
}

static inline uint32_t sf_mul(uint32_t a, uint32_t b) {
    uint32_t sa = a >> 31U, sb = b >> 31U;
    uint32_t s = (sa ^ sb) << 31U;
    uint32_t ea = (a >> 23U) & 0xFFU, eb = (b >> 23U) & 0xFFU;
    if (ea == 0U || eb == 0U) return s;
    uint32_t ma = (a & 0x7FFFFFU) | 0x800000U;
    uint32_t mb = (b & 0x7FFFFFU) | 0x800000U;
    uint64_t prod = (uint64_t)ma * (uint64_t)mb;
    int32_t exp = (int32_t)ea + (int32_t)eb - 127;
    uint32_t mant;
    if ((prod >> 47U) & 1ULL) {
        exp += 1;
        uint32_t guard = (uint32_t)((prod >> 23U) & 1ULL);
        uint32_t sticky = ((prod & 0x7FFFFFULL) != 0ULL) ? 1U : 0U;
        mant = (uint32_t)(prod >> 24U);
        if (guard && (sticky || (mant & 1U))) mant++;
    } else {
        uint32_t guard = (uint32_t)((prod >> 22U) & 1ULL);
        uint32_t sticky = ((prod & 0x3FFFFFULL) != 0ULL) ? 1U : 0U;
        mant = (uint32_t)(prod >> 23U);
        if (guard && (sticky || (mant & 1U))) mant++;
    }
    if (mant >= 0x1000000U) { mant >>= 1U; exp += 1; }
    if (exp <= 0) return s;
    if (exp >= 255) return s | 0x7F800000U;
    return s | ((uint32_t)exp << 23U) | (mant & 0x7FFFFFU);
}

static inline uint32_t sf_add(uint32_t a, uint32_t b) {
    uint32_t ea = (a >> 23U) & 0xFFU, eb = (b >> 23U) & 0xFFU;
    if (ea == 0U) return b;
    if (eb == 0U) return a;
    if ((a & 0x7FFFFFFFU) < (b & 0x7FFFFFFFU)) {
        uint32_t t = a; a = b; b = t;
        t = ea; ea = eb; eb = t;
    }
    uint32_t sa = a >> 31U, sb = b >> 31U;
    uint32_t ma = ((a & 0x7FFFFFU) | 0x800000U) << 3U;
    uint32_t mb = ((b & 0x7FFFFFU) | 0x800000U) << 3U;
    uint32_t diff = ea - eb;
    if (diff >= 27U) {
        mb = (mb != 0U) ? 1U : 0U;
    } else if (diff > 0U) {
        uint32_t lost = mb & ((1U << diff) - 1U);
        mb = (mb >> diff) | (lost ? 1U : 0U);
    }
    int32_t exp = (int32_t)ea;
    uint32_t res_m;
    if (sa == sb) {
        res_m = ma + mb;
        if (res_m & (1U << 27U)) {
            uint32_t st = res_m & 1U;
            res_m = (res_m >> 1U) | st;
            exp += 1;
        }
    } else {
        res_m = ma - mb;
        if (res_m == 0U) return 0U;
        uint32_t lz = mhg_clz(res_m);
        if (lz > 5U) {
            uint32_t sh = lz - 5U;
            res_m <<= sh;
            exp -= (int32_t)sh;
        }
    }
    uint32_t grs = res_m & 7U;
    uint32_t mant = res_m >> 3U;
    if ((grs > 4U) || (grs == 4U && (mant & 1U))) {
        mant++;
        if (mant >= 0x1000000U) { mant >>= 1U; exp += 1; }
    }
    if (exp <= 0) return (sa << 31U);
    if (exp >= 255) return (sa << 31U) | 0x7F800000U;
    return (sa << 31U) | ((uint32_t)exp << 23U) | (mant & 0x7FFFFFU);
}

uint32_t bench_scalar_control(void) {
    uint32_t a = 0U, b = 1U, acc = 0U;
    for (uint32_t i = 0U; i < 32U; i++) {
        uint32_t next = a + b;
        a = b; b = next;
        if ((next & 3U) == 0U) acc += (next >> 1U);
        else if ((next & 1U) != 0U) acc ^= next;
        else acc += 7U;
    }
    return bench_mix32(acc, b);
}

uint32_t bench_fast_math(void) {
    uint32_t chk = 0x2468ACE0U;
    for (uint32_t i = 1U; i <= 16U; i++) {
        uint32_t n = 100000U + i * 7919U;
        uint32_t d = 17U + (i & 7U) * 13U;
        uint32_t q = n / d, r = n % d;
        uint32_t x = n, res = 0U, bit = 1U << 16U;
        while (bit > x) bit >>= 2U;
        while (bit != 0U) {
            if (x >= res + bit) { x -= res + bit; res = (res >> 1U) + bit; }
            else { res >>= 1U; }
            bit >>= 2U;
        }
        uint32_t p = ((3U * i + 5U) * i + 7U) * i + 11U;
        chk = bench_mix32(chk, q ^ r ^ res ^ p);
    }
    return chk;
}

uint32_t bench_bitmanip_wire(void) {
    uint32_t crc = 0xFFFFFFFFU, gathered = 0U;
    for (uint32_t i = 0U; i < 64U; i++) {
        uint32_t word = 0xA5A50000U ^ (i * 0x01010101U);
        uint32_t fields = mhg_pext(word, 0x0F0F00FFU);
        gathered = bench_mix32(gathered, fields);
        crc ^= (word & 0xFFU);
        for (uint32_t bit = 0U; bit < 8U; bit++) {
            uint32_t mask = (uint32_t)(-(int32_t)(crc & 1U));
            crc = (crc >> 1U) ^ (0xEDB88320U & mask);
        }
    }
    return bench_mix32(crc ^ 0xFFFFFFFFU, gathered);
}

uint32_t bench_swar_pixel_blend(void) {
    uint32_t chk = 0x12345678U;
    for (uint32_t i = 0U; i < 64U; i++) {
        uint32_t p0 = 0x70605040U + (i * 0x01010101U);
        uint32_t p1 = 0x20304050U ^ (i * 0x00020103U);
        chk = bench_mix32(chk, mhg_swar_add8_sat(p0, p1));
    }
    return chk;
}

uint32_t bench_swar_fir16(void) {
    uint32_t chk = 0x87654321U;
    for (uint32_t i = 0U; i < 32U; i++) {
        int16_t x0 = (int16_t)((i * 13U) & 0xFFU) - 64;
        int16_t x1 = (int16_t)((i * 29U) & 0xFFU) - 64;
        int32_t y = (int32_t)x0 * 17 + (int32_t)x1 * (-9);
        chk = bench_mix32(chk, (uint32_t)y);
    }
    return chk;
}

static inline uint32_t rotl32(uint32_t x, uint32_t n) { return (x << n) | (x >> (32U - n)); }

uint32_t bench_crypto_chacha_mix(void) {
    uint32_t a = 0x61707865U, b = 0x3320646EU, c = 0x79622D32U, d = 0x6B206574U;
    for (uint32_t i = 0U; i < 20U; i++) {
        a += b; d ^= a; d = rotl32(d, 16U);
        c += d; b ^= c; b = rotl32(b, 12U);
        a += b; d ^= a; d = rotl32(d, 8U);
        c += d; b ^= c; b = rotl32(b, 7U);
    }
    return bench_mix32(a ^ b, c ^ d);
}

uint32_t bench_int8_gemm_sz(uint32_t N) {
    static int8_t A[32][32] __attribute__((aligned(32)));
    static int8_t B[32][32] __attribute__((aligned(32)));
    static int32_t C[32][32] __attribute__((aligned(32)));
    for (uint32_t r = 0U; r < N; r++) {
        for (uint32_t c = 0U; c < N; c++) {
            A[r][c] = (int8_t)(((int32_t)(r * 3U + c) & 0x1F) - 16);
            B[r][c] = (int8_t)(((int32_t)(r + c * 5U) & 0x1F) - 16);
        }
    }
#ifdef GEMMRV32_CFS
    for (uint32_t m = 0U; m < N; m += 8U) {
        uint32_t tm = (N - m < 8U) ? (N - m) : 8U;
        for (uint32_t n = 0U; n < N; n += 8U) {
            uint32_t tn = (N - n < 8U) ? (N - n) : 8U;
            for (uint32_t k = 0U; k < N; k += 8U) {
                uint32_t tk = (N - k < 8U) ? (N - k) : 8U;
                hw_gemm_tile(&A[m][k], &B[k][n], &C[m][n], 32, 32, 32, (int)tm, (int)tk, (int)tn,
                             (k == 0U), (k + 8U >= N));
            }
        }
    }
#else
    for (uint32_t r = 0U; r < N; r++) {
        for (uint32_t c = 0U; c < N; c++) {
            int32_t acc = 0;
            for (uint32_t k = 0U; k < N; k++) acc += (int32_t)A[r][k] * (int32_t)B[k][c];
            C[r][c] = acc;
        }
    }
#endif
    uint32_t chk = 0xCAFE0000U;
    for (uint32_t r = 0U; r < N; r++)
        for (uint32_t c = 0U; c < N; c++)
            chk = bench_mix32(chk, (uint32_t)C[r][c]);
    return chk;
}

uint32_t bench_fp32_matmul8x8(void) {
    static const uint32_t vals[8] = {
        0x3F800000U, 0x3FC00000U, 0xBF400000U, 0x40200000U,
        0xBE800000U, 0x3E800000U, 0xC0000000U, 0x3F000000U
    };
    uint32_t chk = 0xF7540000U;
    for (uint32_t r = 0U; r < 8U; r++) {
        for (uint32_t c = 0U; c < 8U; c++) {
            uint32_t acc = 0U;
            for (uint32_t k = 0U; k < 8U; k++) {
                acc = sf_add(acc, sf_mul(vals[(r + k) & 7U], vals[(k * 3U + c) & 7U]));
            }
            chk = bench_mix32(chk, acc);
        }
    }
    return chk;
}

#define RUN_W(ID, FN) do { \
    t0 = rdcycle32(); res = (FN); t1 = rdcycle32(); \
    *ARENA_OUT_ADDR = (ID); *ARENA_OUT_ADDR = t1 - t0; *ARENA_OUT_ADDR = res; \
} while (0)

int main(void) {
    uint32_t t0, t1, res;
    RUN_W(1U, bench_scalar_control());
    RUN_W(2U, bench_fast_math());
    RUN_W(3U, bench_bitmanip_wire());
    RUN_W(4U, bench_swar_pixel_blend());
    RUN_W(5U, bench_swar_fir16());
    RUN_W(6U, bench_crypto_chacha_mix());
    RUN_W(7U, bench_int8_gemm_sz(8U));
    RUN_W(8U, bench_int8_gemm_sz(32U));
    RUN_W(9U, bench_fp32_matmul8x8());
    *ARENA_HALT_ADDR = 1U;
    while (1) {}
    return 0;
}
