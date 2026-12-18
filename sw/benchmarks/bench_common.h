// SPDX-License-Identifier: Apache-2.0
// Mahoraga v0 - Dual-Target Benchmark Common Helpers
#ifndef BENCH_COMMON_H
#define BENCH_COMMON_H

#include <stdint.h>

#if defined(__TCE__) && !defined(_UINT64_T_DECLARED) && !defined(__uint64_t_defined)
typedef unsigned long long uint64_t;
typedef long long          int64_t;
#endif

static inline uint32_t bench_mix32(uint32_t h, uint32_t x) {
    h ^= x;
    h *= 0x85EBCA6BU;
    h ^= (h >> 13U);
    return h;
}

#if defined(__riscv)
static inline uint64_t bench_cycles(void) {
    uint32_t lo, hi, hi2;
    do {
        __asm__ volatile("rdcycleh %0" : "=r"(hi));
        __asm__ volatile("rdcycle %0" : "=r"(lo));
        __asm__ volatile("rdcycleh %0" : "=r"(hi2));
    } while (hi != hi2);
    return ((uint64_t)hi << 32U) | lo;
}
#else
static inline uint64_t bench_cycles(void) {
    return 0ULL;
}
#endif

#endif // BENCH_COMMON_H
