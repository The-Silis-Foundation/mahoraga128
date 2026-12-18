// SPDX-License-Identifier: Apache-2.0
// Mahoraga v0 - Dual-Target 7-Workload Modern Compute Suite
#include <stdint.h>
#include "bench_common.h"
#include "../compiler/mahoraga_intrinsics.h"

#ifdef __HOST_BENCH__
#include <stdio.h>
#endif

static volatile uint32_t g_zero = 0U;

// ---------------------------------------------------------------------------
// Exact IEEE-754 Soft-Float Helpers (Round-to-Nearest-Even, Normal/Subnormal=0)
// Guarantees bit-for-bit identical results across Host, RV32IM, and Mahoraga.
// ---------------------------------------------------------------------------
static inline uint32_t sf_mul(uint32_t a, uint32_t b) {
    uint32_t sa = a >> 31U, sb = b >> 31U;
    uint32_t s = (sa ^ sb) << 31U;
    uint32_t ea = (a >> 23U) & 0xFFU, eb = (b >> 23U) & 0xFFU;
    if (ea == 0U || eb == 0U) return s;
    uint32_t ma = (a & 0x7FFFFFU) | 0x800000U;
    uint32_t mb = (b & 0x7FFFFFU) | 0x800000U;
    uint32_t a0 = ma & 0xFFFU, a1 = ma >> 12U;
    uint32_t b0 = mb & 0xFFFU, b1 = mb >> 12U;
    uint32_t p00 = a0 * b0;
    uint32_t p01 = a0 * b1 + a1 * b0 + (p00 >> 12U);
    uint32_t lo24 = (p00 & 0xFFFU) | ((p01 & 0xFFFU) << 12U);
    uint32_t hi24 = a1 * b1 + (p01 >> 12U); // bits [47:24]
    int32_t exp = (int32_t)ea + (int32_t)eb - 127;
    uint32_t mant;
    if ((hi24 >> 23U) & 1U) {
        exp += 1;
        uint32_t guard = (lo24 >> 23U) & 1U;
        uint32_t sticky = ((lo24 & 0x7FFFFFU) != 0U) ? 1U : 0U;
        mant = hi24;
        if (guard && (sticky || (mant & 1U))) mant++;
    } else {
        uint32_t guard = (lo24 >> 22U) & 1U;
        uint32_t sticky = ((lo24 & 0x3FFFFFU) != 0U) ? 1U : 0U;
        mant = ((hi24 & 0x7FFFFFU) << 1U) | (lo24 >> 23U);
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
    uint32_t ma = ((a & 0x7FFFFFU) | 0x800000U) << 3U; // 27-bit with GRS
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

// 1. Scalar Control: Fibonacci + branchy array reduction
uint32_t bench_scalar_control(void) {
    uint32_t z = g_zero;
    uint32_t a = z, b = 1U + z, acc = z;
    for (uint32_t i = 0U; i < 32U + z; i++) {
        uint32_t next = a + b;
        a = b; b = next;
        if ((next & 3U) == 0U) acc += (next >> 1U);
        else if ((next & 1U) != 0U) acc ^= next;
        else acc += 7U;
    }
    return bench_mix32(acc, b);
}

// 2. Fast Arithmetic / Math: MUL/DIV/MOD, integer sqrt & Horner polynomial
uint32_t bench_fast_math(void) {
    uint32_t z = g_zero;
    uint32_t chk = 0x2468ACE0U ^ z;
    for (uint32_t i = 1U; i <= 16U + z; i++) {
        uint32_t n = 100000U + i * 7919U;
        uint32_t d = 17U + (i & 7U) * 13U;
        uint32_t q = n / d;
        uint32_t r = n % d;
        // Integer sqrt(n)
        uint32_t x = n, res = 0U, bit = 1U << 16U;
        while (bit > x) bit >>= 2U;
        while (bit != 0U) {
            if (x >= res + bit) { x -= res + bit; res = (res >> 1U) + bit; }
            else { res >>= 1U; }
            bit >>= 2U;
        }
        // Horner: ((3*i + 5)*i + 7)*i + 11
        uint32_t p = ((3U * i + 5U) * i + 7U) * i + 11U;
        chk = bench_mix32(chk, q ^ r ^ res ^ p);
    }
    return chk;
}

// 3. Bit-Manip & Wire: CRC-32 + non-contiguous PEXT gather
uint32_t bench_bitmanip_wire(void) {
    uint32_t z = g_zero;
    uint32_t crc = 0xFFFFFFFFU ^ z, gathered = z;
    for (uint32_t i = 0U; i < 64U + z; i++) {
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

// 4. SIMD / SWAR: 4x8 saturating ARGB pixel blend + 2x16 FIR dot-product
uint32_t bench_swar_pixel_blend(void) {
    uint32_t z = g_zero;
    uint32_t chk = 0x12345678U ^ z;
    for (uint32_t i = 0U; i < 64U + z; i++) {
        uint32_t p0 = 0x70605040U + (i * 0x01010101U);
        uint32_t p1 = 0x20304050U ^ (i * 0x00020103U);
        chk = bench_mix32(chk, mhg_swar_add8_sat(p0, p1));
    }
    return chk;
}

uint32_t bench_swar_fir16(void) {
    uint32_t z = g_zero;
    uint32_t chk = 0x87654321U ^ z;
#ifdef __MAHORAGA__
    const uint32_t coeffs = (uint32_t)(uint8_t)17U | ((uint32_t)(uint8_t)(int8_t)-9 << 8U);
    for (uint32_t i = 0U; i < 32U + z; i++) {
        uint32_t s0 = ((i * 13U) & 0xFFU) ^ 0x80U;
        uint32_t s1 = ((i * 29U) & 0xFFU) ^ 0x80U;
        int32_t y = mhg_dot8(s0 | (s1 << 8U), coeffs) + 512;
        chk = bench_mix32(chk, (uint32_t)y);
    }
#else
    for (uint32_t i = 0U; i < 32U + z; i++) {
        int16_t x0 = (int16_t)((i * 13U) & 0xFFU) - 64;
        int16_t x1 = (int16_t)((i * 29U) & 0xFFU) - 64;
        int16_t c0 = 17, c1 = -9;
        int32_t y = (int32_t)x0 * (int32_t)c0 + (int32_t)x1 * (int32_t)c1;
        chk = bench_mix32(chk, (uint32_t)y);
    }
#endif
    return chk;
}

// 5. Crypto / Hash: ChaCha20 quarter-round mixing
static inline uint32_t rotl32(uint32_t x, uint32_t n) {
#ifdef __MAHORAGA__
    return mhg_rol(x, n);
#else
    return (x << n) | (x >> (32U - n));
#endif
}

uint32_t bench_crypto_chacha_mix(void) {
    uint32_t z = g_zero;
    uint32_t a = 0x61707865U ^ z, b = 0x3320646EU, c = 0x79622D32U, d = 0x6B206574U;
    for (uint32_t i = 0U; i < 20U + z; i++) {
        a += b; d ^= a; d = rotl32(d, 16U);
        c += d; b ^= c; b = rotl32(b, 12U);
        a += b; d ^= a; d = rotl32(d, 8U);
        c += d; b ^= c; b = rotl32(b, 7U);
    }
    return bench_mix32(a ^ b, c ^ d);
}

// 6. INT8 Tiled GEMM (8x8 and 32x32)
uint32_t bench_int8_gemm_sz(uint32_t N) {
    static int8_t A[32][32] __attribute__((aligned(4)));
    static int8_t B[32][32] __attribute__((aligned(4)));
    static int32_t C[32][32];
#ifdef __MAHORAGA__
    static int8_t B_T[32][32] __attribute__((aligned(4)));
#endif
    N += g_zero;
    for (uint32_t r = 0U; r < N; r++) {
        for (uint32_t c = 0U; c < N; c++) {
            int8_t a = (int8_t)(((int32_t)(r * 3U + c) & 0x1F) - 16);
            int8_t b = (int8_t)(((int32_t)(r + c * 5U) & 0x1F) - 16);
            A[r][c] = a;
            B[r][c] = b;
#ifdef __MAHORAGA__
            B_T[c][r] = b;
#endif
        }
    }
    for (uint32_t r = 0U; r < N; r++) {
#ifdef __MAHORAGA__
        const uint32_t *ap = (const uint32_t *)&A[r][0];
        for (uint32_t c = 0U; c < N; c++) {
            const uint32_t *bp = (const uint32_t *)&B_T[c][0];
            int32_t acc = 0;
            for (uint32_t k = 0U; k < (N >> 2U); k++) {
                acc += mhg_dot8(ap[k], bp[k]);
            }
            C[r][c] = acc;
        }
#else
        for (uint32_t c = 0U; c < N; c++) {
            int32_t acc = 0;
            for (uint32_t k = 0U; k < N; k++) acc += (int32_t)A[r][k] * (int32_t)B[k][c];
            C[r][c] = acc;
        }
#endif
    }
    uint32_t chk = 0xCAFE0000U;
    for (uint32_t r = 0U; r < N; r++)
        for (uint32_t c = 0U; c < N; c++)
            chk = bench_mix32(chk, (uint32_t)C[r][c]);
    return chk;
}

// 7. FP32 8x8 MatMul (Exact IEEE-754 Soft-Float)
uint32_t bench_fp32_matmul8x8(void) {
    static const uint32_t vals[8] = {
        0x3F800000U, // 1.0
        0x3FC00000U, // 1.5
        0xBF400000U, // -0.75
        0x40200000U, // 2.5
        0xBE800000U, // -0.25
        0x3E800000U, // 0.25
        0xC0000000U, // -2.0
        0x3F000000U  // 0.5
    };
    uint32_t z = g_zero;
    uint32_t chk = 0xF7540000U ^ z;
    for (uint32_t r = 0U; r < 8U + z; r++) {
        for (uint32_t c = 0U; c < 8U; c++) {
            uint32_t acc = 0U;
            for (uint32_t k = 0U; k < 8U; k++) {
                uint32_t a = vals[(r + k) & 7U];
                uint32_t b = vals[(k * 3U + c) & 7U];
                acc = sf_add(acc, sf_mul(a, b));
            }
            chk = bench_mix32(chk, acc);
        }
    }
    return chk;
}

int main(void) {
#if defined(__TCE__) && defined(KERNEL_ID)
    volatile uint32_t *mhg_out = (volatile uint32_t *)0x80000000U;
    uint32_t res = 0U;
#if KERNEL_ID == 0
    res = bench_scalar_control();
#elif KERNEL_ID == 1
    res = bench_fast_math();
#elif KERNEL_ID == 2
    res = bench_bitmanip_wire();
#elif KERNEL_ID == 3
    res = bench_swar_pixel_blend();
#elif KERNEL_ID == 4
    res = bench_swar_fir16();
#elif KERNEL_ID == 5
    res = bench_crypto_chacha_mix();
#elif KERNEL_ID == 6
    res = bench_int8_gemm_sz(8U);
#elif KERNEL_ID == 7
    res = bench_int8_gemm_sz(32U);
#elif KERNEL_ID == 8
    res = bench_fp32_matmul8x8();
#endif
    *mhg_out = res;
    return (int)(res & 0xFFU);
#elif defined(__TCE__)
    volatile uint32_t *mhg_out = (volatile uint32_t *)0x80000000U;
    uint32_t c1  = bench_scalar_control();   mhg_out[0] = c1;
    uint32_t c2  = bench_fast_math();        mhg_out[1] = c2;
    uint32_t c3  = bench_bitmanip_wire();    mhg_out[2] = c3;
    uint32_t c4a = bench_swar_pixel_blend(); mhg_out[3] = c4a;
    uint32_t c4b = bench_swar_fir16();       mhg_out[4] = c4b;
    uint32_t c5  = bench_crypto_chacha_mix();mhg_out[5] = c5;
    uint32_t c6a = bench_int8_gemm_sz(8U);   mhg_out[6] = c6a;
    uint32_t c6b = bench_int8_gemm_sz(32U);  mhg_out[7] = c6b;
    uint32_t c7  = bench_fp32_matmul8x8();   mhg_out[8] = c7;
#else
    uint32_t c1 = bench_scalar_control();
    uint32_t c2 = bench_fast_math();
    uint32_t c3 = bench_bitmanip_wire();
    uint32_t c4a = bench_swar_pixel_blend();
    uint32_t c4b = bench_swar_fir16();
    uint32_t c5 = bench_crypto_chacha_mix();
    uint32_t c6a = bench_int8_gemm_sz(8U);
    uint32_t c6b = bench_int8_gemm_sz(32U);
    uint32_t c7 = bench_fp32_matmul8x8();
#endif

#ifdef __HOST_BENCH__
    printf("scalar_control   : 0x%08X\n", c1);
    printf("fast_math        : 0x%08X\n", c2);
    printf("bitmanip_wire    : 0x%08X\n", c3);
    printf("swar_pixel_blend : 0x%08X\n", c4a);
    printf("swar_fir16       : 0x%08X\n", c4b);
    printf("crypto_chacha    : 0x%08X\n", c5);
    printf("int8_gemm8x8     : 0x%08X\n", c6a);
    printf("int8_gemm32x32    : 0x%08X\n", c6b);
    printf("fp32_matmul8x8   : 0x%08X\n", c7);
#endif
#if !defined(__TCE__) || !defined(KERNEL_ID)
    return (int)((c1 ^ c2 ^ c3 ^ c4a ^ c4b ^ c5 ^ c6a ^ c6b ^ c7) & 0xFFU);
#endif
}
