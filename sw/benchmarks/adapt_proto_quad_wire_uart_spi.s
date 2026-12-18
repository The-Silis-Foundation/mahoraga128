# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.5.1 Native Adaptation Kernel: ADAPT_ID=2 (proto_quad_wire_uart_spi)
# Exploits pipelined SHIFT0.PEXT (0x11111111/22222222/44444444/88888888) + dual ALU
# Expected golden checksum at dmem[0]: 0x4C99E9B5

    IMM(0x2468ACE0) -> r32
    IMM(0) -> r1                                 # r32=chk, r1=pkt
    IMM(0x11111111) -> r33
    IMM(0x22222222) -> r34
    IMM(0x44444444) -> r35
    IMM(0x88888888) -> r36
    IMM(0xFE00) -> r37
    IMM(0x85EBCA6B) -> r38
    IMM(0xC2B2AE35) -> r39

pkt_loop:
    # u0_tx = (0x41 + pkt*3) & 0xFF, u1_tx = (0x9A ^ (pkt*7)) & 0xFF
    # s0_tx = (0x55 + pkt*11) & 0xFF, s1_tx = (0xF0 ^ (pkt*13)) & 0xFF
    r1 -> MUL0.A
    IMM(3) -> MUL0.TRIG_MUL ; r1 -> SHIFT0.A
    IMM(3) -> SHIFT0.TRIG_SLL                    # pkt << 3 (8*pkt)
    IMM(11) -> MUL0.TRIG_MUL                     # pkt*11
    NOP                                          # wait for pkt*3
    MUL0.RES -> ALU0.A ; IMM(0x41) -> ALU0.TRIG_ADD # u0_tx_raw
    SHIFT0.RES -> ALU1.A ; r1 -> ALU1.TRIG_SUB   # pkt*7
    NOP
    ALU0.RES -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND # u0_tx
    IMM(13) -> MUL0.TRIG_MUL                     # pkt*13
    ALU1.RES -> ALU1.A ; IMM(0x9A) -> ALU1.TRIG_XOR # u1_tx_raw
    ALU0.RES -> r2                               # r2 = u0_tx
    NOP
    ALU1.RES -> ALU1.A ; IMM(0xFF) -> ALU1.TRIG_AND # u1_tx
    r2 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL   # u0_tx << 1
    NOP
    MUL0.RES -> ALU0.A ; IMM(0xF0) -> ALU0.TRIG_XOR # s1_tx_raw (from pkt*13)
    ALU1.RES -> r3                               # r3 = u1_tx
    SHIFT0.RES -> ALU1.A ; r37 -> ALU1.TRIG_OR   # u0_frame
    NOP
    r3 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL   # u1_tx << 1
    ALU0.RES -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND # s1_tx
    ALU1.RES -> r4                               # r4 = u0_frame
    IMM(11) -> MUL0.TRIG_MUL
    SHIFT0.RES -> ALU1.A ; r37 -> ALU1.TRIG_OR   # u1_frame
    ALU0.RES -> r7                               # r7 = s1_tx
    NOP
    ALU1.RES -> r5                               # r5 = u1_frame
    MUL0.RES -> ALU0.A ; IMM(0x55) -> ALU0.TRIG_ADD # s0_tx_raw
    NOP
    NOP
    ALU0.RES -> ALU0.A ; IMM(0xFF) -> ALU0.TRIG_AND # s0_tx
    NOP
    NOP
    ALU0.RES -> r6                               # r6 = s0_tx
    # s0_frame = s0_tx | (s0_tx << 8), s1_frame = s1_tx | (s1_tx << 8)
    r6 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL
    r7 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL
    SHIFT0.RES -> ALU0.A ; r6 -> ALU0.TRIG_OR    # s0_frame
    SHIFT0.RES -> ALU1.A ; r7 -> ALU1.TRIG_OR    # s1_frame
    NOP
    NOP
    ALU0.RES -> r6                               # r6 = s0_frame
    ALU1.RES -> r7                               # r7 = s1_frame

    # Build gpio_w0 (r8) and gpio_w1 (r9) for t = 0..7
    IMM(0) -> r8
    IMM(0) -> r9
    IMM(0) -> r10                                # r10 = t
t_loop:
    # nib0 = ((u0_frame >> t)&1) | (((u1_frame >> t)&1)<<1) | (((s0_frame >> t)&1)<<2) | (((s1_frame >> t)&1)<<3)
    r4 -> SHIFT0.A ; r10 -> SHIFT0.TRIG_SRL        # u0 (T+0)
    r5 -> SHIFT0.A ; r10 -> SHIFT0.TRIG_SRL        # u1 (T+1)
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND ; r6 -> SHIFT0.A # u0_b (T+2), s0.A
    r10 -> SHIFT0.TRIG_SRL ; SHIFT0.RES -> ALU1.A  # s0 (T+3), u1_b.A
    IMM(1) -> ALU1.TRIG_AND ; r7 -> SHIFT0.A       # u1_b (T+4), s1.A
    r10 -> SHIFT0.TRIG_SRL ; ALU0.RES -> r12 ; SHIFT0.RES -> ALU0.A # s1 (T+5), r12=u0_b, s0_b.A
    IMM(1) -> ALU0.TRIG_AND                        # s0_b (T+6)
    ALU1.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL ; SHIFT0.RES -> ALU1.A
    IMM(1) -> ALU1.TRIG_AND
    ALU0.RES -> SHIFT0.A
    IMM(2) -> SHIFT0.TRIG_SLL ; SHIFT0.RES -> r13  # s0_b<<2, r13=u1_b<<1
    r12 -> ALU0.A ; r13 -> ALU0.TRIG_OR ; ALU1.RES -> SHIFT0.A
    IMM(3) -> SHIFT0.TRIG_SLL ; SHIFT0.RES -> r15  # s1_b<<3, r15=s0_b<<2
    r10 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL    # t*4 (T+12)
    ALU0.RES -> ALU0.A ; r15 -> ALU0.TRIG_OR ; SHIFT0.RES -> r16 # (T+13), r16=s1_b<<3
    SHIFT0.RES -> r17                              # r17=t*4 (T+14)
    ALU0.RES -> ALU0.A ; r16 -> ALU0.TRIG_OR     # nib0 (T+15)
    NOP
    ALU0.RES -> SHIFT0.A ; r17 -> SHIFT0.TRIG_SLL # nib0 << (t*4)
    r10 -> ALU1.A ; IMM(8) -> ALU1.TRIG_ADD      # t + 8
    NOP
    SHIFT0.RES -> ALU0.A ; r8 -> ALU0.TRIG_OR    # gpio_w0 |= ...
    ALU1.RES -> r18                              # t+8
    # Now t+8 for nib1
    r4 -> SHIFT0.A ; r18 -> SHIFT0.TRIG_SRL
    r5 -> SHIFT0.A ; r18 -> SHIFT0.TRIG_SRL
    ALU0.RES -> r8 ; SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND ; r6 -> SHIFT0.A
    r18 -> SHIFT0.TRIG_SRL ; SHIFT0.RES -> ALU1.A
    IMM(1) -> ALU1.TRIG_AND ; r7 -> SHIFT0.A
    r18 -> SHIFT0.TRIG_SRL ; ALU0.RES -> r12 ; SHIFT0.RES -> ALU0.A
    IMM(1) -> ALU0.TRIG_AND
    ALU1.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL ; SHIFT0.RES -> ALU1.A
    IMM(1) -> ALU1.TRIG_AND
    ALU0.RES -> SHIFT0.A
    IMM(2) -> SHIFT0.TRIG_SLL ; SHIFT0.RES -> r13
    r12 -> ALU0.A ; r13 -> ALU0.TRIG_OR ; ALU1.RES -> SHIFT0.A
    IMM(3) -> SHIFT0.TRIG_SLL ; SHIFT0.RES -> r15
    r10 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # t + 1
    ALU0.RES -> ALU0.A ; r15 -> ALU0.TRIG_OR ; SHIFT0.RES -> r16
    ALU1.RES -> r10
    ALU0.RES -> ALU0.A ; r16 -> ALU0.TRIG_OR     # nib1
    NOP
    NOP
    ALU0.RES -> SHIFT0.A ; r17 -> SHIFT0.TRIG_SLL # nib1 << (t*4)
    r10 -> ALU1.A ; IMM(8) -> ALU1.TRIG_CMP_LTU
    NOP
    SHIFT0.RES -> ALU0.A ; r9 -> ALU0.TRIG_OR
    ALU1.RES -> B0
    NOP
    ALU0.RES -> r9
    B0? IMM(t_loop) -> GCU0.TRIG_JUMP
    NOP

    # Pipelined PEXT demux of all 4 wires (3-cycle latency, 1/cycle issue!)
    r8 -> SHIFT0.A ; r33 -> SHIFT0.TRIG_PEXT     # ch0_lo (T+0)
    r9 -> SHIFT0.A ; r33 -> SHIFT0.TRIG_PEXT     # ch0_hi (T+1)
    r8 -> SHIFT0.A ; r34 -> SHIFT0.TRIG_PEXT     # ch1_lo (T+2)
    r9 -> SHIFT0.A ; r34 -> SHIFT0.TRIG_PEXT ; SHIFT0.RES -> r11 # ch1_hi (T+3), read ch0_lo
    r8 -> SHIFT0.A ; r35 -> SHIFT0.TRIG_PEXT ; SHIFT0.RES -> r12 # ch2_lo (T+4), read ch0_hi
    r8 -> SHIFT0.A ; r36 -> SHIFT0.TRIG_PEXT ; SHIFT0.RES -> r13 # ch3_lo (T+5), read ch1_lo
    SHIFT0.RES -> r14                            # read ch1_hi (T+6)
    SHIFT0.RES -> r15                            # read ch2_lo (T+7)
    SHIFT0.RES -> r16                            # read ch3_lo (T+8)

    # rx_u0 = ch0_lo | (ch0_hi << 8), rx_u1 = ch1_lo | (ch1_hi << 8)
    r12 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL
    r14 -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL
    SHIFT0.RES -> ALU0.A ; r11 -> ALU0.TRIG_OR   # rx_u0
    SHIFT0.RES -> ALU1.A ; r13 -> ALU1.TRIG_OR   # rx_u1
    NOP
    NOP
    ALU0.RES -> r11                              # r11 = rx_u0
    ALU1.RES -> r12                              # r12 = rx_u1

    # Check u0_ok = ((rx_u0 & 1)==0 && ((rx_u0 >> 9)&1)==1)
    # Use BEXT(0x201)?? No: rx_u0 & 0x201 == 0x200! Single AND + CMP_EQ!
    r11 -> ALU0.A ; IMM(0x201) -> ALU0.TRIG_AND
    r12 -> ALU1.A ; IMM(0x201) -> ALU1.TRIG_AND
    r11 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL  # rx_u0 >> 1
    r12 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL  # rx_u1 >> 1
    ALU0.RES -> ALU0.A ; IMM(0x200) -> ALU0.TRIG_CMP_EQ ; SHIFT0.RES -> r13
    ALU1.RES -> ALU1.A ; IMM(0x200) -> ALU1.TRIG_CMP_EQ ; SHIFT0.RES -> r14
    ALU0.RES -> SHIFT0.A ; IMM(30) -> SHIFT0.TRIG_SLL # u0_ok << 30 (only bit 30 needed)
    ALU1.RES -> SHIFT0.A
    IMM(31) -> SHIFT0.TRIG_SLL                   # u1_ok << 31 (bit 31)
    SHIFT0.RES -> ALU0.A ; IMM(0x40000000) -> ALU0.TRIG_AND # mask bit 30
    r13 -> ALU1.A ; IMM(0xFF) -> ALU1.TRIG_AND   # b0 (Wait: r13 is rx_u0>>1)
    SHIFT0.RES -> r18 ; r14 -> ALU1.A            # r18 = u1_ok<<31 (ready now!)
    ALU0.RES -> r17                              # r17 = u0_ok<<30
    ALU1.RES -> r13 ; IMM(0xFF) -> ALU1.TRIG_AND # r13 = b0, b1 (ready in 2)
    r15 -> SHIFT0.A ; IMM(16) -> SHIFT0.TRIG_SLL # ch2_lo << 16
    r16 -> SHIFT0.A ; IMM(24) -> SHIFT0.TRIG_SLL # ch3_lo << 24
    SHIFT0.RES -> ALU0.A ; r13 -> ALU0.TRIG_OR   # b0 | (b1 << 8)
    SHIFT0.RES -> ALU1.A ; r17 -> ALU1.TRIG_XOR  # (ch2_lo<<16) ^ (u0_ok<<30)
    SHIFT0.RES -> r19                            # ch3_lo << 24
    NOP
    ALU0.RES -> ALU0.A ; ALU1.RES -> ALU0.TRIG_OR # wait: XOR vs OR!
    # packed = b0 | (b1<<8) | (ch2_lo<<16) | (ch3_lo<<24)
    # word = packed ^ (u0_ok<<30) ^ (u1_ok<<31)
    # Note u0_ok<<30 and u1_ok<<31 are bits 30..31, ch3_lo<<24 is bits 24..31 -> must XOR!
    NOP
    # Redo cleanly:
    r15 -> SHIFT0.A ; IMM(16) -> SHIFT0.TRIG_SLL # ch2_lo << 16
    r17 -> ALU1.A ; r18 -> ALU1.TRIG_XOR         # (u0_ok<<30) ^ (u1_ok<<31)
    NOP
    SHIFT0.RES -> ALU0.A ; r13 -> ALU0.TRIG_OR   # b0 | (ch2_lo<<16)
    r14 -> ALU1.A ; IMM(0xFF) -> ALU1.TRIG_AND   # b1
    ALU1.RES -> r20                              # ok_bits
    NOP
    ALU0.RES -> r13                              # b0 | (ch2_lo<<16)
    ALU1.RES -> SHIFT0.A
    IMM(8) -> SHIFT0.TRIG_SLL                    # b1 << 8
    NOP
    NOP
    SHIFT0.RES -> ALU0.A ; r13 -> ALU0.TRIG_OR   # b0 | (b1<<8) | (ch2_lo<<16)
    NOP
    NOP
    ALU0.RES -> ALU0.A ; r19 -> ALU0.TRIG_OR     # packed
    NOP
    NOP
    ALU0.RES -> ALU0.A ; r20 -> ALU0.TRIG_XOR    # word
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

    r32 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
