# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.5.1 Super-Pipelined Native Kernel: ADAPT_ID=2 (proto_quad_wire_uart_spi)
# Uses 16-entry spread4 LUT in DMEM (dual LSU0+LSU1) + pipelined SHIFT0.PEXT + dual ALU0+ALU1
# Expected golden checksum at dmem[0]: 0x4C99E9B5

    IMM(0x2468ACE0) -> r32                       # chk
    IMM(0) -> r1                                 # pkt = 0..15
    IMM(0x11111111) -> r33
    IMM(0x22222222) -> r34
    IMM(0x44444444) -> r35
    IMM(0x88888888) -> r36
    IMM(0xFE00) -> r37
    IMM(0x85EBCA6B) -> r38
    IMM(0x100) -> r40                            # spread4 LUT base in DMEM (0x100..0x13C)
    IMM(0x3C) -> r39                             # nibble*4 mask
    IMM(16) -> r41                               # shift-by-16 constant

    # Build 16-entry spread4 LUT at DMEM[0x100 + n*4] (n=0..15)
    IMM(0) -> r2                                 # n = 0
lut_init:
    r2 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND       # b0
    r2 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL   # n >> 1
    r2 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL   # n >> 2
    ALU0.RES -> r3 ; SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND # b0, b1
    SHIFT0.RES -> ALU1.A ; IMM(1) -> ALU1.TRIG_AND # b2
    r2 -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SRL   # n >> 3
    ALU0.RES -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SLL # b1 << 4
    ALU1.RES -> SHIFT0.A ; SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND # b3
    IMM(8) -> SHIFT0.TRIG_SLL                    # b2 << 8
    SHIFT0.RES -> ALU1.A ; r3 -> ALU1.TRIG_OR    # b0 | (b1<<4)
    SHIFT0.RES -> r4                             # b2 << 8
    ALU0.RES -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_SLL # b3 << 12
    ALU1.RES -> ALU1.A ; r4 -> ALU1.TRIG_OR      # b0 | (b1<<4) | (b2<<8)
    r2 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL   # n * 4
    SHIFT0.RES -> r5                             # b3 << 12
    ALU1.RES -> ALU0.A ; r5 -> ALU0.TRIG_OR      # spread4[n]
    SHIFT0.RES -> ALU1.A ; r40 -> ALU1.TRIG_ADD  # 0x100 + n*4
    NOP
    ALU0.RES -> LSU0.WDATA ; ALU1.RES -> LSU0.ADDR
    IMM(0) -> LSU0.TRIG_ST_W
    r2 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD       # n + 1
    NOP
    NOP
    ALU1.RES -> r2
    ALU1.RES -> ALU1.A ; IMM(16) -> ALU1.TRIG_CMP_LTU
    NOP
    NOP
    ALU1.RES -> B0
    B0? IMM(lut_init) -> GCU0.TRIG_JUMP
    NOP

pkt_loop:
    # u0_tx = (0x41 + pkt*3)&0xFF, u1_tx = (0x9A ^ (pkt*7))&0xFF
    # s0_tx = (0x55 + pkt*11)&0xFF, s1_tx = (0xF0 ^ (pkt*13))&0xFF
    r1 -> MUL0.A
    IMM(3) -> MUL0.TRIG_MUL ; r1 -> SHIFT0.A     # T+0: pkt*3
    IMM(3) -> SHIFT0.TRIG_SLL                    # T+1: pkt*8
    IMM(11) -> MUL0.TRIG_MUL                     # T+2: pkt*11
    IMM(13) -> MUL0.TRIG_MUL                     # T+3: pkt*13; MUL0.RES = pkt*3
    MUL0.RES -> ALU0.A ; IMM(0x41) -> ALU0.TRIG_ADD # T+4: u0_tx_raw
    SHIFT0.RES -> ALU1.A ; r1 -> ALU1.TRIG_SUB ; MUL0.RES -> r6 # T+5: pkt*7, r6=pkt*11
    MUL0.RES -> r7                               # T+6: r7=pkt*13
    ALU0.RES -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND # u0_tx
    ALU1.RES -> ALU1.A ; IMM(0x9A) -> ALU1.TRIG_XOR # u1_tx_raw
    NOP
    ALU0.RES -> r2                               # u0_tx
    ALU1.RES -> ALU1.A ; IMM(0xFF) -> ALU1.TRIG_AND # u1_tx
    r6 -> ALU0.A ; IMM(0x55) -> ALU0.TRIG_ADD    # s0_tx_raw
    r2 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL   # u0_tx << 1
    ALU1.RES -> r3                               # u1_tx
    ALU0.RES -> r6                               # s0_tx_raw
    SHIFT0.RES -> ALU1.A ; r37 -> ALU1.TRIG_OR   # u0_frame
    r3 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL   # u1_tx << 1
    ALU1.RES -> r4                               # r4 = u0_frame
    SHIFT0.RES -> ALU1.A ; r37 -> ALU1.TRIG_OR   # u1_frame
    NOP
    ALU1.RES -> r5                               # r5 = u1_frame
    r6 -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND    # s0_tx
    r7 -> ALU1.A ; IMM(0xF0) -> ALU1.TRIG_XOR    # s1_tx_raw
    NOP
    ALU0.RES -> r6                               # s0_tx
    ALU1.RES -> ALU1.A ; IMM(0xFF) -> ALU1.TRIG_AND # s1_tx
    r6 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL   # s0_tx << 8
    NOP
    ALU1.RES -> r7                               # s1_tx
    SHIFT0.RES -> ALU0.A ; r6 -> ALU0.TRIG_OR    # s0_frame
    r7 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL   # s1_tx << 8
    NOP
    ALU0.RES -> r6                               # r6 = s0_frame
    SHIFT0.RES -> ALU1.A ; r7 -> ALU1.TRIG_OR    # s1_frame
    NOP
    NOP
    ALU1.RES -> r7                               # r7 = s1_frame

    # Word-level spread4 interleaving for gpio_w0 (r8) and gpio_w1 (r9)
    # Helper macro-pattern per channel w (r4,r5,r6,r7):
    # w_lo = spread4[w & 0xF] | (spread4[(w>>4)&0xF] << 16)
    # w_hi = spread4[(w>>8)&0xF] | (spread4[(w>>12)&0xF] << 16)
    # Note: (w & 0xF) << 2 is (w << 2) & 0x3C! ((w>>4)&0xF)<<2 is (w>>2)&0x3C!
    # ((w>>8)&0xF)<<2 is (w>>6)&0x3C! ((w>>12)&0xF)<<2 is (w>>10)&0x3C!

    # --- Channel 0 (u0_frame = r4) -> r8 (w0), r9 (w1) ---
    r4 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    r4 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_AND
    SHIFT0.RES -> ALU1.A ; r39 -> ALU1.TRIG_AND
    r4 -> SHIFT0.A ; IMM(6) -> SHIFT0.TRIG_SRL ; ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    r4 -> SHIFT0.A ; IMM(10) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_AND ; ALU1.RES -> LSU1.ADDR
    SHIFT0.RES -> ALU1.A ; r39 -> ALU1.TRIG_AND ; r40 -> LSU1.TRIG_LD_W ; LSU0.RDATA -> r11
    ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    ALU1.RES -> LSU1.ADDR
    r40 -> LSU1.TRIG_LD_W ; LSU1.RDATA -> SHIFT0.A ; r41 -> SHIFT0.TRIG_SLL
    LSU0.RDATA -> r12
    SHIFT0.RES -> ALU0.A ; r11 -> ALU0.TRIG_OR
    LSU1.RDATA -> SHIFT0.A ; r41 -> SHIFT0.TRIG_SLL
    ALU0.RES -> r8
    SHIFT0.RES -> ALU1.A ; r12 -> ALU1.TRIG_OR
    NOP
    ALU1.RES -> r9                               # gpio_w1 = u0_hi

    # --- Channel 1 (u1_frame = r5) -> <<1 into r8, r9 ---
    r5 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    r5 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_AND
    SHIFT0.RES -> ALU1.A ; r39 -> ALU1.TRIG_AND
    r5 -> SHIFT0.A ; IMM(6) -> SHIFT0.TRIG_SRL ; ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    r5 -> SHIFT0.A ; IMM(10) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_AND ; ALU1.RES -> LSU1.ADDR
    SHIFT0.RES -> ALU1.A ; r39 -> ALU1.TRIG_AND ; r40 -> LSU1.TRIG_LD_W ; LSU0.RDATA -> r11
    ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    ALU1.RES -> LSU1.ADDR
    r40 -> LSU1.TRIG_LD_W ; LSU1.RDATA -> SHIFT0.A ; r41 -> SHIFT0.TRIG_SLL
    LSU0.RDATA -> r12
    SHIFT0.RES -> ALU0.A ; r11 -> ALU0.TRIG_OR
    LSU1.RDATA -> SHIFT0.A ; r41 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU1.A ; r12 -> ALU1.TRIG_OR
    ALU0.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    NOP
    NOP
    SHIFT0.RES -> ALU0.A ; r8 -> ALU0.TRIG_OR
    ALU1.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    NOP
    ALU0.RES -> r8
    SHIFT0.RES -> ALU1.A ; r9 -> ALU1.TRIG_OR
    NOP
    ALU1.RES -> r9

    # --- Channel 2 (s0_frame = r6) -> <<2 into r8, r9 ---
    r6 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    r6 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_AND
    SHIFT0.RES -> ALU1.A ; r39 -> ALU1.TRIG_AND
    r6 -> SHIFT0.A ; IMM(6) -> SHIFT0.TRIG_SRL ; ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    r6 -> SHIFT0.A ; IMM(10) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_AND ; ALU1.RES -> LSU1.ADDR
    SHIFT0.RES -> ALU1.A ; r39 -> ALU1.TRIG_AND ; r40 -> LSU1.TRIG_LD_W ; LSU0.RDATA -> r11
    ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    ALU1.RES -> LSU1.ADDR
    r40 -> LSU1.TRIG_LD_W ; LSU1.RDATA -> SHIFT0.A ; r41 -> SHIFT0.TRIG_SLL
    LSU0.RDATA -> r12
    SHIFT0.RES -> ALU0.A ; r11 -> ALU0.TRIG_OR
    LSU1.RDATA -> SHIFT0.A ; r41 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU1.A ; r12 -> ALU1.TRIG_OR
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    NOP
    NOP
    SHIFT0.RES -> ALU0.A ; r8 -> ALU0.TRIG_OR
    ALU1.RES -> SHIFT0.A
    IMM(2) -> SHIFT0.TRIG_SLL
    ALU0.RES -> r8
    NOP
    SHIFT0.RES -> ALU1.A ; r9 -> ALU1.TRIG_OR
    NOP
    ALU1.RES -> r9

    # --- Channel 3 (s1_frame = r7) -> <<3 into r8, r9 ---
    r7 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL
    r7 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_AND
    SHIFT0.RES -> ALU1.A ; r39 -> ALU1.TRIG_AND
    r7 -> SHIFT0.A ; IMM(6) -> SHIFT0.TRIG_SRL ; ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    r7 -> SHIFT0.A ; IMM(10) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r39 -> ALU0.TRIG_AND ; ALU1.RES -> LSU1.ADDR
    SHIFT0.RES -> ALU1.A ; r39 -> ALU1.TRIG_AND ; r40 -> LSU1.TRIG_LD_W ; LSU0.RDATA -> r11
    ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    ALU1.RES -> LSU1.ADDR
    r40 -> LSU1.TRIG_LD_W ; LSU1.RDATA -> SHIFT0.A ; r41 -> SHIFT0.TRIG_SLL
    LSU0.RDATA -> r12
    SHIFT0.RES -> ALU0.A ; r11 -> ALU0.TRIG_OR
    LSU1.RDATA -> SHIFT0.A ; r41 -> SHIFT0.TRIG_SLL
    NOP
    SHIFT0.RES -> ALU1.A ; r12 -> ALU1.TRIG_OR
    ALU0.RES -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SLL
    NOP
    NOP
    SHIFT0.RES -> ALU0.A ; r8 -> ALU0.TRIG_OR
    ALU1.RES -> SHIFT0.A
    IMM(3) -> SHIFT0.TRIG_SLL
    ALU0.RES -> r8
    NOP
    SHIFT0.RES -> ALU1.A ; r9 -> ALU1.TRIG_OR
    NOP
    ALU1.RES -> r9

    # Pipelined PEXT demux of all 4 wires (3-cycle latency, 1/cycle issue!)
    r8 -> SHIFT0.A ; r33 -> SHIFT0.TRIG_PEXT     # ch0_lo (T+0)
    r9 -> SHIFT0.A ; r33 -> SHIFT0.TRIG_PEXT     # ch0_hi (T+1)
    r8 -> SHIFT0.A ; r34 -> SHIFT0.TRIG_PEXT     # ch1_lo (T+2)
    r9 -> SHIFT0.A ; r34 -> SHIFT0.TRIG_PEXT ; SHIFT0.RES -> r11 # ch1_hi (T+3), ch0_lo
    r8 -> SHIFT0.A ; r35 -> SHIFT0.TRIG_PEXT ; SHIFT0.RES -> r12 # ch2_lo (T+4), ch0_hi
    r8 -> SHIFT0.A ; r36 -> SHIFT0.TRIG_PEXT ; SHIFT0.RES -> r13 # ch3_lo (T+5), ch1_lo
    SHIFT0.RES -> r14                            # ch1_hi (T+6)
    SHIFT0.RES -> r15                            # ch2_lo (T+7)
    SHIFT0.RES -> r16                            # ch3_lo (T+8)

    # rx_u0 = ch0_lo | (ch0_hi << 8), rx_u1 = ch1_lo | (ch1_hi << 8)
    r12 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL
    r14 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL
    SHIFT0.RES -> ALU0.A ; r11 -> ALU0.TRIG_OR   # rx_u0
    SHIFT0.RES -> ALU1.A ; r13 -> ALU1.TRIG_OR   # rx_u1
    NOP
    NOP
    ALU0.RES -> r11                              # r11 = rx_u0
    ALU1.RES -> r12                              # r12 = rx_u1

    # Check u0_ok/u1_ok and pack word
    r11 -> ALU0.A ; IMM(0x201) -> ALU0.TRIG_AND
    r12 -> ALU1.A ; IMM(0x201) -> ALU1.TRIG_AND
    r11 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL
    r12 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL
    ALU0.RES -> ALU0.A ; IMM(0x200) -> ALU0.TRIG_CMP_EQ ; SHIFT0.RES -> r13
    ALU1.RES -> ALU1.A ; IMM(0x200) -> ALU1.TRIG_CMP_EQ ; SHIFT0.RES -> r14
    r15 -> SHIFT0.A ; IMM(16) -> SHIFT0.TRIG_SLL # ch2_lo << 16
    r16 -> SHIFT0.A ; IMM(24) -> SHIFT0.TRIG_SLL # ch3_lo << 24
    ALU0.RES -> SHIFT0.A ; IMM(30) -> SHIFT0.TRIG_SLL ; SHIFT0.RES -> r19 # u0_ok<<30, r19=ch2<<16
    ALU1.RES -> SHIFT0.A ; SHIFT0.RES -> r20     # r20=ch3<<24
    IMM(31) -> SHIFT0.TRIG_SLL                   # u1_ok << 31
    r13 -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND ; SHIFT0.RES -> r17 # b0, r17=u0_ok_raw
    r14 -> ALU1.A ; IMM(0xFF) -> ALU1.TRIG_AND ; SHIFT0.RES -> r18 # b1, r18=u1_ok<<31
    ALU0.RES -> r13 ; r17 -> ALU0.A ; IMM(0x40000000) -> ALU0.TRIG_AND
    ALU1.RES -> r14                              # b1
    r14 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL  # b1<<8
    ALU0.RES -> ALU1.A ; r18 -> ALU1.TRIG_XOR    # ok_bits
    r19 -> ALU0.A ; r13 -> ALU0.TRIG_OR          # b0 | (ch2_lo<<16)
    ALU1.RES -> r21                              # ok_bits
    SHIFT0.RES -> ALU1.A ; r20 -> ALU1.TRIG_OR   # (b1<<8) | (ch3_lo<<24)
    ALU0.RES -> r13
    ALU1.RES -> ALU0.A ; r13 -> ALU0.TRIG_OR     # packed
    NOP
    NOP
    ALU0.RES -> ALU0.A ; r21 -> ALU0.TRIG_XOR    # word
    NOP
    NOP
    # bench_mix32(r32, ALU0.RES)
    r32 -> ALU0.A ; ALU0.RES -> ALU0.TRIG_XOR
    NOP
    NOP
    ALU0.RES -> MUL0.A
    r38 -> MUL0.TRIG_MUL
    NOP
    NOP
    NOP
    MUL0.RES -> SHIFT0.A ; MUL0.RES -> r21
    IMM(13) -> SHIFT0.TRIG_SRL
    r1 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD       # pkt + 1
    SHIFT0.RES -> ALU0.A ; r21 -> ALU0.TRIG_XOR
    ALU1.RES -> r1
    ALU1.RES -> ALU1.A ; IMM(16) -> ALU1.TRIG_CMP_LTU
    ALU0.RES -> r32
    NOP
    ALU1.RES -> B0
    B0? IMM(pkt_loop) -> GCU0.TRIG_JUMP
    NOP

    IMM(0) -> LSU0.ADDR ; r32 -> LSU0.WDATA ; IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
