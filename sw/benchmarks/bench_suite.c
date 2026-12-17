// SPDX-License-Identifier: Apache-2.0
// Mahoraga v0 - Dual-Target PPA Benchmark Suite (Host / RV32 / Mahoraga)
#include <stdint.h>
#include "bench_common.h"
#include "../compiler/mahoraga_intrinsics.h"

#ifdef __HOST_BENCH__
#include <stdio.h>
#endif

// 1. Scalar Control: Fibonacci + branchy array reduction
uint32_t bench_scalar_control(void) {
    uint32_t a = 0U, b = 1U;
    uint32_t acc = 0U;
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

// 2. Bit-Manipulation / Wire Protocol: CRC-32 + non-contiguous bitfield gather
uint32_t bench_bitmanip_wire(void) {
    uint32_t crc = 0xFFFFFFFFU;
    uint32_t gathered = 0U;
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

// 3. SWAR Image / Signal: 4x8 saturating ARGB pixel blend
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

// 4. Dense 8x8 INT8 GEMM (head-to-head workload vs GEMMrv32)
uint32_t bench_int8_gemm8x8(void) {
    int8_t A[8][8];
    int8_t B[8][8];
    int32_t C[8][8];

    for (uint32_t r = 0; r < 8U; r++) {
        for (uint32_t c = 0; c < 8U; c++) {
            A[r][c] = (int8_t)(((int32_t)(r * 3U + c) & 0x1F) - 16);
            B[r][c] = (int8_t)(((int32_t)(r + c * 5U) & 0x1F) - 16);
        }
    }

    for (uint32_t r = 0; r < 8U; r++) {
        for (uint32_t c = 0; c < 8U; c++) {
            uint32_t a0 = ((uint32_t)(uint8_t)A[r][0]) |
                          (((uint32_t)(uint8_t)A[r][1]) << 8U) |
                          (((uint32_t)(uint8_t)A[r][2]) << 16U) |
                          (((uint32_t)(uint8_t)A[r][3]) << 24U);
            uint32_t a1 = ((uint32_t)(uint8_t)A[r][4]) |
                          (((uint32_t)(uint8_t)A[r][5]) << 8U) |
                          (((uint32_t)(uint8_t)A[r][6]) << 16U) |
                          (((uint32_t)(uint8_t)A[r][7]) << 24U);
            uint32_t b0 = ((uint32_t)(uint8_t)B[0][c]) |
                          (((uint32_t)(uint8_t)B[1][c]) << 8U) |
                          (((uint32_t)(uint8_t)B[2][c]) << 16U) |
                          (((uint32_t)(uint8_t)B[3][c]) << 24U);
            uint32_t b1 = ((uint32_t)(uint8_t)B[4][c]) |
                          (((uint32_t)(uint8_t)B[5][c]) << 8U) |
                          (((uint32_t)(uint8_t)B[6][c]) << 16U) |
                          (((uint32_t)(uint8_t)B[7][c]) << 24U);
            C[r][c] = mhg_dot8(a0, b0) + mhg_dot8(a1, b1);
        }
    }

    uint32_t chk = 0xCAFE0000U;
    for (uint32_t r = 0; r < 8U; r++) {
        for (uint32_t c = 0; c < 8U; c++) {
            chk = bench_mix32(chk, (uint32_t)C[r][c]);
        }
    }
    return chk;
}

int main(void) {
    uint32_t c1 = bench_scalar_control();
    uint32_t c2 = bench_bitmanip_wire();
    uint32_t c3 = bench_swar_pixel_blend();
    uint32_t c4 = bench_int8_gemm8x8();

#ifdef __HOST_BENCH__
    printf("scalar_control   : 0x%08X\n", c1);
    printf("bitmanip_wire    : 0x%08X\n", c2);
    printf("swar_pixel_blend : 0x%08X\n", c3);
    printf("int8_gemm8x8     : 0x%08X\n", c4);
#endif
    return (int)((c1 ^ c2 ^ c3 ^ c4) & 0xFFU);
}
