// SPDX-License-Identifier: Apache-2.0
// Mahoraga v0.5.1 - Adaptation Arena Benchmark Suite (4 Workloads, Dual-Target C99)
// Workloads:
//   ADAPT_ID=0 : proto_can_codec         (CAN 2.0B 29b-ID + CRC-15 + 5-bit stuffing/destuffing)
//   ADAPT_ID=1 : proto_manchester_hdlc   (IEEE 802.3 Manchester + HDLC 0x7E/stuffing + CRC-16)
//   ADAPT_ID=2 : proto_quad_wire_uart_spi (4-ch packed GPIO 2xUART + 2xSPI bit-bang demux)
//   ADAPT_ID=3 : emu_rv32i_guest         (Software RV32I interpreter running compiled guest)

#include <stdint.h>
#include "bench_common.h"
#include "../compiler/mahoraga_intrinsics.h"

volatile uint32_t g_zero = 0U;

// -----------------------------------------------------------------------------
// ADAPT_ID=0: Software-Defined CAN 2.0B Transceiver Codec
// -----------------------------------------------------------------------------
static uint32_t can_crc15_step(uint32_t crc, uint32_t bit) {
#ifdef __MAHORAGA__
    uint32_t nxtbit = (bit ^ mhg_bext(crc, 14U | (1U << 6U))) & 1U;
    crc = mhg_bext(crc << 1U, 0U | (15U << 6U));
#else
    uint32_t nxtbit = (bit ^ (crc >> 14U)) & 1U;
    crc = (crc << 1U) & 0x7FFFU;
#endif
    if (nxtbit) {
        crc ^= 0x4599U;
    }
    return crc;
}

__attribute__((noinline))
uint32_t adapt_proto_can_codec(void) {
    uint32_t z = g_zero;
    uint32_t chk = 0x1A2B3C4DU ^ z;
    uint32_t tx_words[8];

    for (uint32_t f = 0U; f < 6U + z; f++) {
        uint32_t id29 = (0x15A5A500U + f * 0x01030701U) & 0x1FFFFFFFU;
        uint32_t dlc  = 4U;
        uint32_t data = 0xCAFE0000U ^ (f * 0x11223344U);

        // Build unstuffed frame bits: SOF(1)=0, ID_A(11), SRR=1, IDE=1, ID_B(18), RTR=0, r1=0, r0=0, DLC(4), DATA(32) = 70 bits
        uint32_t raw_bits[3] = {0U, 0U, 0U};
        uint32_t bit_pos = 0U;
        uint32_t crc = 0U;

        #define PUSH_RAW_BIT(bval) do { \
            uint32_t bv = (bval) & 1U; \
            raw_bits[bit_pos >> 5U] |= (bv << (bit_pos & 31U)); \
            crc = can_crc15_step(crc, bv); \
            bit_pos++; \
        } while (0)

        PUSH_RAW_BIT(0U); // SOF
        for (int32_t i = 28; i >= 18; i--) PUSH_RAW_BIT(id29 >> (uint32_t)i);
        PUSH_RAW_BIT(1U); // SRR
        PUSH_RAW_BIT(1U); // IDE
        for (int32_t i = 17; i >= 0; i--) PUSH_RAW_BIT(id29 >> (uint32_t)i);
        PUSH_RAW_BIT(0U); PUSH_RAW_BIT(0U); PUSH_RAW_BIT(0U); // RTR, r1, r0
        for (int32_t i = 3; i >= 0; i--) PUSH_RAW_BIT(dlc >> (uint32_t)i);
        for (int32_t i = 31; i >= 0; i--) PUSH_RAW_BIT(data >> (uint32_t)i);
        uint32_t tx_crc = crc;
        for (int32_t i = 14; i >= 0; i--) {
            uint32_t bv = (tx_crc >> (uint32_t)i) & 1U;
            raw_bits[bit_pos >> 5U] |= (bv << (bit_pos & 31U));
            bit_pos++;
        }
        #undef PUSH_RAW_BIT

        // Bit-stuffing (insert complement after 5 identical consecutive bits)
        for (uint32_t w = 0U; w < 8U; w++) tx_words[w] = 0U;
        uint32_t tx_pos = 0U;
        uint32_t last_b = 2U;
        uint32_t run = 0U;
        for (uint32_t i = 0U; i < bit_pos; i++) {
            uint32_t bv = (raw_bits[i >> 5U] >> (i & 31U)) & 1U;
            tx_words[tx_pos >> 5U] |= (bv << (tx_pos & 31U));
            tx_pos++;
            if (bv == last_b) {
                run++;
                if (run == 5U) {
                    uint32_t sb = bv ^ 1U;
                    tx_words[tx_pos >> 5U] |= (sb << (tx_pos & 31U));
                    tx_pos++;
                    last_b = sb;
                    run = 1U;
                }
            } else {
                last_b = bv;
                run = 1U;
            }
        }

        // Destuff, verify CRC-15, and unpack
        uint32_t rx_bits[3] = {0U, 0U, 0U};
        uint32_t rx_pos = 0U;
        last_b = 2U;
        run = 0U;
        for (uint32_t i = 0U; i < tx_pos; i++) {
            uint32_t bv = (tx_words[i >> 5U] >> (i & 31U)) & 1U;
            if (run == 5U) {
                // Skip stuffed bit
                last_b = bv;
                run = 1U;
                continue;
            }
            rx_bits[rx_pos >> 5U] |= (bv << (rx_pos & 31U));
            rx_pos++;
            if (bv == last_b) {
                run++;
            } else {
                last_b = bv;
                run = 1U;
            }
        }

        // Recompute CRC-15 over first 70 bits & extract fields
        uint32_t rx_crc = 0U;
        for (uint32_t i = 0U; i < 70U; i++) {
            uint32_t bv = (rx_bits[i >> 5U] >> (i & 31U)) & 1U;
            rx_crc = can_crc15_step(rx_crc, bv);
        }
        uint32_t wire_crc = 0U;
        for (uint32_t i = 70U; i < 85U; i++) {
            uint32_t bv = (rx_bits[i >> 5U] >> (i & 31U)) & 1U;
            wire_crc = (wire_crc << 1U) | bv;
        }
        uint32_t rx_id = 0U;
        for (uint32_t i = 1U; i <= 11U; i++) {
            rx_id = (rx_id << 1U) | ((rx_bits[i >> 5U] >> (i & 31U)) & 1U);
        }
        for (uint32_t i = 14U; i <= 31U; i++) {
            rx_id = (rx_id << 1U) | ((rx_bits[i >> 5U] >> (i & 31U)) & 1U);
        }
        uint32_t rx_data = 0U;
        for (uint32_t i = 38U; i < 70U; i++) {
            rx_data = (rx_data << 1U) | ((rx_bits[i >> 5U] >> (i & 31U)) & 1U);
        }
        chk = bench_mix32(chk, rx_id ^ rx_data ^ ((rx_crc == wire_crc) ? 0xA5A50001U : 0U));
    }
    return chk;
}

// -----------------------------------------------------------------------------
// ADAPT_ID=1: Manchester (IEEE 802.3) + HDLC Framing & CRC-16-CCITT
// -----------------------------------------------------------------------------
__attribute__((noinline))
uint32_t adapt_proto_manchester_hdlc(void) {
    uint32_t z = g_zero;
    uint32_t chk = 0x55AA1234U ^ z;

    for (uint32_t blk = 0U; blk < 16U + z; blk++) {
        uint16_t payload = (uint16_t)((0x3C95U + blk * 0x1357U) & 0xFFFFU);

        // CRC-16-CCITT over 16-bit payload
        uint32_t crc = 0xFFFFU;
        for (uint32_t i = 0U; i < 16U; i++) {
            uint32_t b = ((uint32_t)payload >> i) & 1U;
            uint32_t msb = ((crc >> 15U) ^ b) & 1U;
            crc = (crc << 1U) & 0xFFFFU;
            if (msb) crc ^= 0x1021U;
        }

        // Manchester encode 16-bit payload -> 32-bit symbol (bit i -> 2*i='b', 2*i+1='!b')
        uint32_t manch = 0U;
        for (uint32_t i = 0U; i < 16U; i++) {
            uint32_t b = ((uint32_t)payload >> i) & 1U;
            uint32_t sym = b ? 1U : 2U;
            manch |= (sym << (i * 2U));
        }

        // HDLC 5-ones bit stuffing on 32-bit payload+CRC stream
        uint32_t stream = ((uint32_t)payload) | (crc << 16U);
        uint32_t stuffed[2] = {0U, 0U};
        uint32_t sp = 0U;
        uint32_t ones = 0U;
        for (uint32_t i = 0U; i < 32U; i++) {
            uint32_t b = (stream >> i) & 1U;
            stuffed[sp >> 5U] |= (b << (sp & 31U));
            sp++;
            if (b) {
                ones++;
                if (ones == 5U) {
                    sp++; // insert 0 bit
                    ones = 0U;
                }
            } else {
                ones = 0U;
            }
        }

        // Manchester decode + error check (data bits at even positions, inverted at odd)
#ifdef __MAHORAGA__
        uint32_t dec_data = mhg_pext(manch, 0x55555555U);
        uint32_t dec_inv  = mhg_pext(manch, 0xAAAAAAAAU);
#else
        uint32_t dec_data = 0U;
        uint32_t dec_inv  = 0U;
        for (uint32_t i = 0U; i < 16U; i++) {
            dec_data |= ((manch >> (i * 2U)) & 1U) << i;
            dec_inv  |= ((manch >> (i * 2U + 1U)) & 1U) << i;
        }
#endif
        uint32_t valid_manch = ((dec_data ^ dec_inv) == 0xFFFFU) ? 1U : 0U;

        // HDLC destuff
        uint32_t destuffed = 0U;
        uint32_t dp = 0U;
        ones = 0U;
        for (uint32_t i = 0U; i < sp && dp < 32U; i++) {
            uint32_t b = (stuffed[i >> 5U] >> (i & 31U)) & 1U;
            if (ones == 5U) {
                ones = 0U;
                continue;
            }
            destuffed |= (b << dp);
            dp++;
            ones = b ? (ones + 1U) : 0U;
        }
        chk = bench_mix32(chk, dec_data ^ destuffed ^ (valid_manch << 24U));
    }
    return chk;
}

// -----------------------------------------------------------------------------
// ADAPT_ID=2: 4-Channel Packed GPIO Bit-Bang Demux (2x UART 8N1 + 2x SPI)
// -----------------------------------------------------------------------------
__attribute__((noinline))
uint32_t adapt_proto_quad_wire_uart_spi(void) {
    uint32_t z = g_zero;
    uint32_t chk = 0x2468ACE0U ^ z;

    for (uint32_t pkt = 0U; pkt < 16U + z; pkt++) {
        uint32_t u0_tx = (0x41U + pkt * 3U) & 0xFFU;
        uint32_t u1_tx = (0x9AU ^ pkt * 7U) & 0xFFU;
        uint32_t s0_tx = (0x55U + pkt * 11U) & 0xFFU;
        uint32_t s1_tx = (0xF0U ^ pkt * 13U) & 0xFFU;

        // Pack 8 time-samples per 32-bit GPIO word (4 channels in bits [3:0] of each nibble)
        // UART 8N1: start=0, 8 data bits, stop=1 (10 bits total -> 2 GPIO words, 16 samples)
        uint32_t u0_frame = (0U) | (u0_tx << 1U) | (1U << 9U) | (0x3FU << 10U);
        uint32_t u1_frame = (0U) | (u1_tx << 1U) | (1U << 9U) | (0x3FU << 10U);
        uint32_t s0_frame = s0_tx | (s0_tx << 8U);
        uint32_t s1_frame = s1_tx | (s1_tx << 8U);

        uint32_t gpio_w0 = 0U;
        uint32_t gpio_w1 = 0U;
        for (uint32_t t = 0U; t < 8U; t++) {
            uint32_t nib0 = (((u0_frame >> t) & 1U) << 0U)
                          | (((u1_frame >> t) & 1U) << 1U)
                          | (((s0_frame >> t) & 1U) << 2U)
                          | (((s1_frame >> t) & 1U) << 3U);
            uint32_t nib1 = (((u0_frame >> (t + 8U)) & 1U) << 0U)
                          | (((u1_frame >> (t + 8U)) & 1U) << 1U)
                          | (((s0_frame >> (t + 8U)) & 1U) << 2U)
                          | (((s1_frame >> (t + 8U)) & 1U) << 3U);
            gpio_w0 |= (nib0 << (t * 4U));
            gpio_w1 |= (nib1 << (t * 4U));
        }

        // Software demux of all 4 parallel wires
#ifdef __MAHORAGA__
        uint32_t ch0_lo = mhg_pext(gpio_w0, 0x11111111U);
        uint32_t ch0_hi = mhg_pext(gpio_w1, 0x11111111U);
        uint32_t ch1_lo = mhg_pext(gpio_w0, 0x22222222U);
        uint32_t ch1_hi = mhg_pext(gpio_w1, 0x22222222U);
        uint32_t ch2_lo = mhg_pext(gpio_w0, 0x44444444U);
        uint32_t ch3_lo = mhg_pext(gpio_w0, 0x88888888U);
#else
        uint32_t ch0_lo = 0U, ch0_hi = 0U, ch1_lo = 0U, ch1_hi = 0U, ch2_lo = 0U, ch3_lo = 0U;
        for (uint32_t t = 0U; t < 8U; t++) {
            ch0_lo |= ((gpio_w0 >> (t * 4U + 0U)) & 1U) << t;
            ch0_hi |= ((gpio_w1 >> (t * 4U + 0U)) & 1U) << t;
            ch1_lo |= ((gpio_w0 >> (t * 4U + 1U)) & 1U) << t;
            ch1_hi |= ((gpio_w1 >> (t * 4U + 1U)) & 1U) << t;
            ch2_lo |= ((gpio_w0 >> (t * 4U + 2U)) & 1U) << t;
            ch3_lo |= ((gpio_w0 >> (t * 4U + 3U)) & 1U) << t;
        }
#endif
        uint32_t rx_u0 = ch0_lo | (ch0_hi << 8U);
        uint32_t rx_u1 = ch1_lo | (ch1_hi << 8U);
        uint32_t u0_ok = ((rx_u0 & 1U) == 0U && ((rx_u0 >> 9U) & 1U) == 1U) ? 1U : 0U;
        uint32_t u1_ok = ((rx_u1 & 1U) == 0U && ((rx_u1 >> 9U) & 1U) == 1U) ? 1U : 0U;
        uint32_t b0 = (rx_u0 >> 1U) & 0xFFU;
        uint32_t b1 = (rx_u1 >> 1U) & 0xFFU;
        uint32_t packed = b0 | (b1 << 8U) | (ch2_lo << 16U) | (ch3_lo << 24U);
        chk = bench_mix32(chk, packed ^ (u0_ok << 30U) ^ (u1_ok << 31U));
    }
    return chk;
}

// -----------------------------------------------------------------------------
// ADAPT_ID=3: Software RV32I Interpreter Running Real Compiled Guest Binary
// -----------------------------------------------------------------------------
static const uint32_t rv32i_guest_rom[58] = {
    0x3FC00113U, 0x20000513U, 0x02C000EFU, 0x00100073U, 0x00551713U, 0x00359793U,
    0x00A74733U, 0x40B787B3U, 0x00E787B3U, 0x0037D513U, 0x01D79793U, 0x00A78533U,
    0x00008067U, 0xFE010113U, 0x00912A23U, 0x01412423U, 0x135724B7U, 0x9E378A37U,
    0x01212823U, 0x01312623U, 0x01512223U, 0x00112E23U, 0x00812C23U, 0x00050A93U,
    0x46848493U, 0x9B9A0A13U, 0x00000913U, 0x04000993U, 0x00994533U, 0x00090413U,
    0x00190913U, 0x00090593U, 0xF91FF0EFU, 0x00747793U, 0xFFF40413U, 0x00279793U,
    0x00747413U, 0x00FA87B3U, 0x00241413U, 0x00A7A023U, 0x008A8433U, 0x00042783U,
    0x00F484B3U, 0x009544B3U, 0x0034F793U, 0x00079463U, 0x014484B3U, 0xFB391AE3U,
    0x01C12083U, 0x01812403U, 0x01012903U, 0x00C12983U, 0x00812A03U, 0x00412A83U,
    0x00048513U, 0x01412483U, 0x02010113U, 0x00008067U
};

static inline int32_t sext32(uint32_t val, uint32_t bits) {
    uint32_t sh = 32U - bits;
    return (int32_t)(val << sh) >> sh;
}

__attribute__((noinline))
uint32_t adapt_emu_rv32i_guest(uint32_t *out_insns) {
    uint32_t z = g_zero;
    uint32_t regs[32];
    uint32_t mem[256]; // 1 KB guest RAM (word-addressed, 0x000..0x3FC)
    for (uint32_t i = 0U; i < 32U; i++) regs[i] = 0U;
    for (uint32_t i = 0U; i < 256U; i++) mem[i] = 0U;

    uint32_t pc = z;
    uint32_t insns = 0U;

    for (uint32_t step = 0U; step < 4096U; step++) {
        uint32_t ir = rv32i_guest_rom[(pc >> 2U) & 63U];
        insns++;

#ifdef __MAHORAGA__
        uint32_t opc = mhg_bext(ir, 0U | (7U << 6U));
        uint32_t rd  = mhg_bext(ir, 7U | (5U << 6U));
        uint32_t f3  = mhg_bext(ir, 12U | (3U << 6U));
        uint32_t rs1 = mhg_bext(ir, 15U | (5U << 6U));
        uint32_t rs2 = mhg_bext(ir, 20U | (5U << 6U));
        uint32_t f7  = mhg_bext(ir, 25U | (7U << 6U));
#else
        uint32_t opc = ir & 0x7FU;
        uint32_t rd  = (ir >> 7U) & 0x1FU;
        uint32_t f3  = (ir >> 12U) & 0x7U;
        uint32_t rs1 = (ir >> 15U) & 0x1FU;
        uint32_t rs2 = (ir >> 20U) & 0x1FU;
        uint32_t f7  = (ir >> 25U) & 0x7FU;
#endif
        uint32_t v1 = regs[rs1];
        uint32_t v2 = regs[rs2];
        uint32_t next_pc = pc + 4U;

        if (opc == 0x37U) { // LUI
            if (rd) regs[rd] = ir & 0xFFFFF000U;
        } else if (opc == 0x17U) { // AUIPC
            if (rd) regs[rd] = pc + (ir & 0xFFFFF000U);
        } else if (opc == 0x6FU) { // JAL
#ifdef __MAHORAGA__
            uint32_t imm20 = (mhg_pext(ir, 0x7FE00000U) << 1U)
                           | (mhg_bext(ir, 20U | (1U << 6U)) << 11U)
                           | (mhg_bext(ir, 12U | (8U << 6U)) << 12U)
                           | (mhg_bext(ir, 31U | (1U << 6U)) << 20U);
#else
            uint32_t imm20 = (((ir >> 21U) & 0x3FFU) << 1U)
                           | (((ir >> 20U) & 1U) << 11U)
                           | (((ir >> 12U) & 0xFFU) << 12U)
                           | (((ir >> 31U) & 1U) << 20U);
#endif
            if (rd) regs[rd] = next_pc;
            next_pc = pc + (uint32_t)sext32(imm20, 21U);
        } else if (opc == 0x67U) { // JALR
            uint32_t t = (v1 + (uint32_t)sext32(ir >> 20U, 12U)) & ~1U;
            if (rd) regs[rd] = next_pc;
            next_pc = t;
        } else if (opc == 0x63U) { // BRANCH
#ifdef __MAHORAGA__
            uint32_t bimm = (mhg_bext(ir, 8U | (4U << 6U)) << 1U)
                          | (mhg_bext(ir, 25U | (6U << 6U)) << 5U)
                          | (mhg_bext(ir, 7U | (1U << 6U)) << 11U)
                          | (mhg_bext(ir, 31U | (1U << 6U)) << 12U);
#else
            uint32_t bimm = (((ir >> 8U) & 0xFU) << 1U)
                          | (((ir >> 25U) & 0x3FU) << 5U)
                          | (((ir >> 7U) & 1U) << 11U)
                          | (((ir >> 31U) & 1U) << 12U);
#endif
            uint32_t taken = 0U;
            if (f3 == 0U) taken = (v1 == v2);
            else if (f3 == 1U) taken = (v1 != v2);
            else if (f3 == 4U) taken = ((int32_t)v1 < (int32_t)v2);
            else if (f3 == 5U) taken = ((int32_t)v1 >= (int32_t)v2);
            else if (f3 == 6U) taken = (v1 < v2);
            else if (f3 == 7U) taken = (v1 >= v2);
            if (taken) next_pc = pc + (uint32_t)sext32(bimm, 13U);
        } else if (opc == 0x03U) { // LOAD (LW)
            uint32_t addr = v1 + (uint32_t)sext32(ir >> 20U, 12U);
            if (rd) regs[rd] = mem[(addr >> 2U) & 255U];
        } else if (opc == 0x23U) { // STORE (SW)
#ifdef __MAHORAGA__
            uint32_t simm = mhg_bext(ir, 7U | (5U << 6U)) | (mhg_bext(ir, 25U | (7U << 6U)) << 5U);
#else
            uint32_t simm = ((ir >> 7U) & 0x1FU) | (((ir >> 25U) & 0x7FU) << 5U);
#endif
            uint32_t addr = v1 + (uint32_t)sext32(simm, 12U);
            mem[(addr >> 2U) & 255U] = v2;
        } else if (opc == 0x13U) { // OP-IMM
            uint32_t imm = (uint32_t)sext32(ir >> 20U, 12U);
            uint32_t sh = rs2;
            uint32_t res = 0U;
            if (f3 == 0U) res = v1 + imm;
            else if (f3 == 1U) res = v1 << sh;
            else if (f3 == 2U) res = ((int32_t)v1 < (int32_t)imm) ? 1U : 0U;
            else if (f3 == 3U) res = (v1 < imm) ? 1U : 0U;
            else if (f3 == 4U) res = v1 ^ imm;
            else if (f3 == 5U) res = (f7 & 0x20U) ? (uint32_t)((int32_t)v1 >> sh) : (v1 >> sh);
            else if (f3 == 6U) res = v1 | imm;
            else res = v1 & imm;
            if (rd) regs[rd] = res;
        } else if (opc == 0x33U) { // OP
            uint32_t res = 0U;
            if (f3 == 0U) res = (f7 & 0x20U) ? (v1 - v2) : (v1 + v2);
            else if (f3 == 1U) res = v1 << (v2 & 31U);
            else if (f3 == 2U) res = ((int32_t)v1 < (int32_t)v2) ? 1U : 0U;
            else if (f3 == 3U) res = (v1 < v2) ? 1U : 0U;
            else if (f3 == 4U) res = v1 ^ v2;
            else if (f3 == 5U) res = (f7 & 0x20U) ? (uint32_t)((int32_t)v1 >> (v2 & 31U)) : (v1 >> (v2 & 31U));
            else if (f3 == 6U) res = v1 | v2;
            else res = v1 & v2;
            if (rd) regs[rd] = res;
        } else if (opc == 0x73U) { // EBREAK
            break;
        }
        pc = next_pc;
    }

    if (out_insns) *out_insns = insns;
    return bench_mix32(regs[10], insns);
}

#if defined(__HOST_BENCH__)
#include <stdio.h>
int main(void) {
    uint32_t guest_insns = 0U;
    uint32_t c0 = adapt_proto_can_codec();
    uint32_t c1 = adapt_proto_manchester_hdlc();
    uint32_t c2 = adapt_proto_quad_wire_uart_spi();
    uint32_t c3 = adapt_emu_rv32i_guest(&guest_insns);
    printf("proto_can_codec          : 0x%08X\n", c0);
    printf("proto_manchester_hdlc    : 0x%08X\n", c1);
    printf("proto_quad_wire_uart_spi : 0x%08X\n", c2);
    printf("emu_rv32i_guest          : 0x%08X (guest_insns=%u)\n", c3, guest_insns);
    return 0;
}
#else
#ifndef ADAPT_ID
#define ADAPT_ID 0
#endif

volatile uint32_t *const MHG_OUT = (volatile uint32_t *)0x80000000U;

int main(void) {
    uint32_t res = 0U;
#if ADAPT_ID == 0
    res = adapt_proto_can_codec();
#elif ADAPT_ID == 1
    res = adapt_proto_manchester_hdlc();
#elif ADAPT_ID == 2
    res = adapt_proto_quad_wire_uart_spi();
#elif ADAPT_ID == 3
    res = adapt_emu_rv32i_guest((uint32_t *)0);
#endif
    *MHG_OUT = res;
    return (int)res;
}
#endif
