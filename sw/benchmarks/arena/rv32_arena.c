// SPDX-License-Identifier: Apache-2.0
// Minimal RV32IM Arena Firmware (PicoRV32 / NEORV32 / GEMMrv32)
#include <stdint.h>
#include "../bench_common.h"
#include "../../compiler/mahoraga_intrinsics.h"

#define ARENA_OUT_ADDR  ((volatile uint32_t *)0x90000000U)
#define ARENA_HALT_ADDR ((volatile uint32_t *)0x90000004U)

#ifdef GEMMRV32_CFS
#define CFS_BASE        ((volatile uint32_t *)0xFFEB0000U)
#endif

static inline uint32_t rdcycle32(void) {
    uint32_t c;
    __asm__ volatile("rdcycle %0" : "=r"(c));
    return c;
}

uint32_t bench_scalar_control(void) {
    uint32_t a = 0U, b = 1U, acc = 0U;
    for (uint32_t i = 0; i < 32U; i++) {
        uint32_t next = a + b;
        a = b;
        b = next;
        if ((next & 3U) == 0U) {
            acc += (next >> 1U);
        } else if ((next & 1U) != 0U) {
            acc ^= next;
        } else {
            acc += 7U;
        }
    }
    return bench_mix32(acc, b);
}

uint32_t bench_bitmanip_wire(void) {
    uint32_t crc = 0xFFFFFFFFU, gathered = 0U;
    for (uint32_t i = 0; i < 64U; i++) {
        uint32_t word = 0xA5A50000U ^ (i * 0x01010101U);
        uint32_t fields = mhg_pext(word, 0x0F0F00FFU);
        gathered = bench_mix32(gathered, fields);
        crc ^= (word & 0xFFU);
        for (uint32_t bit = 0; bit < 8U; bit++) {
            uint32_t mask = (uint32_t)(-(int32_t)(crc & 1U));
            crc = (crc >> 1U) ^ (0xEDB88320U & mask);
        }
    }
    return bench_mix32(crc ^ 0xFFFFFFFFU, gathered);
}

uint32_t bench_swar_pixel_blend(void) {
    uint32_t chk = 0x12345678U;
    for (uint32_t i = 0; i < 64U; i++) {
        uint32_t p0 = 0x70605040U + (i * 0x01010101U);
        uint32_t p1 = 0x20304050U ^ (i * 0x00020103U);
        uint32_t blended = mhg_swar_add8_sat(p0, p1);
        chk = bench_mix32(chk, blended);
    }
    return chk;
}

uint32_t bench_int8_gemm8x8(void) {
    static int8_t A[8][8] __attribute__((aligned(32)));
    static int8_t B[8][8] __attribute__((aligned(32)));
    static int32_t C[8][8] __attribute__((aligned(32)));

    for (uint32_t r = 0; r < 8U; r++) {
        for (uint32_t c = 0; c < 8U; c++) {
            A[r][c] = (int8_t)(((int32_t)(r * 3U + c) & 0x1F) - 16);
            B[r][c] = (int8_t)(((int32_t)(r + c * 5U) & 0x1F) - 16);
        }
    }

#ifdef GEMMRV32_CFS
    CFS_BASE[0] = (uint32_t)A;
    CFS_BASE[1] = (uint32_t)B;
    CFS_BASE[2] = (uint32_t)C;
    CFS_BASE[3] = 8U;
    CFS_BASE[4] = 8U;
    CFS_BASE[5] = 8U;
    CFS_BASE[7] = (8U << 16U) | (8U << 8U) | 8U;
    CFS_BASE[6] = (1U << 0U) | (1U << 1U) | (1U << 2U); // start + clear + store
    while ((CFS_BASE[6] & (1U << 2U)) == 0U) {}
    CFS_BASE[6] = 0U;
    while ((CFS_BASE[6] & (1U << 2U)) != 0U) {}
#else
    for (uint32_t r = 0; r < 8U; r++) {
        for (uint32_t c = 0; c < 8U; c++) {
            int32_t acc = 0;
            for (uint32_t k = 0; k < 8U; k++) {
                acc += (int32_t)A[r][k] * (int32_t)B[k][c];
            }
            C[r][c] = acc;
        }
    }
#endif

    uint32_t chk = 0xCAFE0000U;
    for (uint32_t r = 0; r < 8U; r++) {
        for (uint32_t c = 0; c < 8U; c++) {
            chk = bench_mix32(chk, (uint32_t)C[r][c]);
        }
    }
    return chk;
}

int main(void) {
    uint32_t t0, t1, res;

    t0 = rdcycle32(); res = bench_scalar_control();   t1 = rdcycle32();
    *ARENA_OUT_ADDR = 1U; *ARENA_OUT_ADDR = t1 - t0; *ARENA_OUT_ADDR = res;

    t0 = rdcycle32(); res = bench_bitmanip_wire();    t1 = rdcycle32();
    *ARENA_OUT_ADDR = 2U; *ARENA_OUT_ADDR = t1 - t0; *ARENA_OUT_ADDR = res;

    t0 = rdcycle32(); res = bench_swar_pixel_blend(); t1 = rdcycle32();
    *ARENA_OUT_ADDR = 3U; *ARENA_OUT_ADDR = t1 - t0; *ARENA_OUT_ADDR = res;

    t0 = rdcycle32(); res = bench_int8_gemm8x8();     t1 = rdcycle32();
    *ARENA_OUT_ADDR = 4U; *ARENA_OUT_ADDR = t1 - t0; *ARENA_OUT_ADDR = res;

    *ARENA_HALT_ADDR = 1U;
    while (1) {}
    return 0;
}
