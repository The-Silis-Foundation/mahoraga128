# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.5.1 Native Adaptation Kernel: ADAPT_ID=0 (proto_can_codec)
# Register-resident bitstreams (raw_bits[0..2], tx_words[0..3], rx_bits[0..2]),
# B0/B1 predication (zero inner-loop branches in CRC-15), and dual ALU0+ALU1
# Expected golden checksum at dmem[0]: 0x1D23AD72

    IMM(0x1A2B3C4D) -> r32                       # chk
    IMM(0) -> r1                                 # f = 0..5
    IMM(0x85EBCA6B) -> r33
    IMM(0x15A5A500) -> r34
    IMM(0x01030701) -> r35
    IMM(0xCAFE0000) -> r36
    IMM(0x11223344) -> r37
    IMM(0x1FFFFFFF) -> r38
    IMM(0x4599) -> r39
    IMM(0x7FFF) -> r40

frame_loop:
    # id29 = (0x15A5A500 + f * 0x01030701) & 0x1FFFFFFF
    # data = 0xCAFE0000 ^ (f * 0x11223344)
    r1 -> MUL0.A
    r35 -> MUL0.TRIG_MUL                         # f * 0x01030701 (ready T+3)
    IMM(0) -> r2                                 # raw_bits[0]
    IMM(0) -> r3                                 # raw_bits[1]
    MUL0.RES -> ALU0.A ; r34 -> ALU0.TRIG_ADD    # id29_raw
    r37 -> MUL0.TRIG_MUL                         # f * 0x11223344 (ready T+3)
    IMM(0) -> r4                                 # raw_bits[2]
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_AND    # id29
    MUL0.RES -> ALU1.A ; r36 -> ALU1.TRIG_XOR    # data
    IMM(0) -> r12                                # crc = 0
    ALU0.RES -> r13                              # r13 = id29
    ALU1.RES -> r14                              # r14 = data
    IMM(0) -> r15                                # bit_pos = 0

    # Push 1: SOF=0
    IMM(0) -> r16
    IMM(1) -> r17
    IMM(ret_p1) -> r41
    IMM(push_msb_bits) -> GCU0.TRIG_JUMP
    NOP
ret_p1:
    # Push 11: id29[28:18] = (id29 >> 18) & 0x7FF
    r13 -> SHIFT0.A ; IMM(18) -> SHIFT0.TRIG_SRL
    IMM(11) -> r17
    IMM(ret_p2) -> r41
    SHIFT0.RES -> r16
    IMM(push_msb_bits) -> GCU0.TRIG_JUMP
    NOP
ret_p2:
    # Push 2: SRR=1, IDE=1 -> 0x3, 2 bits
    IMM(3) -> r16
    IMM(2) -> r17
    IMM(ret_p3) -> r41
    IMM(push_msb_bits) -> GCU0.TRIG_JUMP
    NOP
ret_p3:
    # Push 18: id29[17:0]
    r13 -> r16
    IMM(18) -> r17
    IMM(ret_p4) -> r41
    IMM(push_msb_bits) -> GCU0.TRIG_JUMP
    NOP
ret_p4:
    # Push 3: RTR,r1,r0 = 0
    IMM(0) -> r16
    IMM(3) -> r17
    IMM(ret_p5) -> r41
    IMM(push_msb_bits) -> GCU0.TRIG_JUMP
    NOP
ret_p5:
    # Push 4: DLC = 4
    IMM(4) -> r16
    IMM(4) -> r17
    IMM(ret_p6) -> r41
    IMM(push_msb_bits) -> GCU0.TRIG_JUMP
    NOP
ret_p6:
    # Push 32: data
    r14 -> r16
    IMM(32) -> r17
    IMM(ret_p7) -> r41
    IMM(push_msb_bits) -> GCU0.TRIG_JUMP
    NOP
ret_p7:
    # Save tx_crc (r12), push 15 bits without updating crc (just push into raw_bits)
    r12 -> r16
    IMM(15) -> r17
    IMM(ret_p8) -> r41
    IMM(push_msb_bits) -> GCU0.TRIG_JUMP
    NOP
ret_p8:

    # Bit-stuffing: raw_bits[0..2] (85 bits) -> tx_words[0..3] (r5..r8)
    IMM(0) -> r5
    IMM(0) -> r18                                # tx_words[0]=0, tx_pos=0
    IMM(0) -> r6
    IMM(2) -> r19                                # tx_words[1]=0, last_b=2
    IMM(0) -> r7
    IMM(0) -> r20                                # tx_words[2]=0, run=0
    IMM(0) -> r8
    IMM(0) -> r21                                # tx_words[3]=0, i=0

stuff_loop:
    # Read bv = (raw_bits[i>>5] >> (i&31)) & 1
    r21 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SRL  # i >> 5
    r21 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND     # i & 31
    NOP
    SHIFT0.RES -> r22                            # w_idx
    ALU0.RES -> r23                              # b_idx
    r22 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ   # w_idx == 0 -> B0
    r22 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ   # w_idx == 1 -> B1
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r2 -> SHIFT0.A
    B1? r3 -> SHIFT0.A
    r22 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0
    B0? r4 -> SHIFT0.A
    r23 -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    NOP
    NOP
    ALU0.RES -> r24                              # r24 = bv
    # Write bv to tx_words[tx_pos>>5] |= bv << (tx_pos&31), tx_pos++
    r24 -> r16
    IMM(ret_w1) -> r42
    IMM(write_tx_bit) -> GCU0.TRIG_JUMP
    NOP
ret_w1:
    # if bv == last_b: run++; if run==5: write sb=bv^1, last_b=sb, run=1
    # else: last_b=bv, run=1
    r24 -> ALU0.A ; r19 -> ALU0.TRIG_CMP_EQ      # bv == last_b -> B0
    r20 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # run + 1
    NOP
    ALU0.RES -> B0
    B0? ALU1.RES -> r20
    NB0? r24 -> r19
    NB0? IMM(1) -> r20
    NB0? IMM(stuff_next) -> GCU0.TRIG_JUMP
    NOP
    r20 -> ALU0.A ; IMM(5) -> ALU0.TRIG_CMP_EQ   # run == 5 -> B0
    NOP
    NOP
    ALU0.RES -> B0
    NB0? IMM(stuff_next) -> GCU0.TRIG_JUMP
    NOP
    r24 -> ALU0.A ; IMM(1) -> ALU0.TRIG_XOR      # sb = bv ^ 1
    IMM(1) -> r20                                # run = 1
    NOP
    ALU0.RES -> r19                              # last_b = sb
    ALU0.RES -> r16
    IMM(ret_w2) -> r42
    IMM(write_tx_bit) -> GCU0.TRIG_JUMP
    NOP
ret_w2:
stuff_next:
    r21 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r21
    ALU0.RES -> ALU0.A ; IMM(85) -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    ALU0.RES -> B0
    B0? IMM(stuff_loop) -> GCU0.TRIG_JUMP
    NOP

    # Destuff tx_words[0..3] (0..tx_pos-1) -> rx_bits[0..2] (r9, r10, r11)
    IMM(0) -> r9
    IMM(0) -> r22                                # rx_bits[0]=0, rx_pos=0
    IMM(0) -> r10
    IMM(2) -> r19                                # rx_bits[1]=0, last_b=2
    IMM(0) -> r11
    IMM(0) -> r20                                # rx_bits[2]=0, run=0
    IMM(0) -> r21                                # i = 0

destuff_loop:
    r21 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SRL
    r21 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> r23                            # w_idx
    ALU0.RES -> r24                              # b_idx
    r23 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r23 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r5 -> SHIFT0.A
    B1? r6 -> SHIFT0.A
    r23 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r23 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r7 -> SHIFT0.A
    B1? r8 -> SHIFT0.A
    r24 -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    r20 -> ALU1.A ; IMM(5) -> ALU1.TRIG_CMP_EQ   # run == 5 -> B0
    NOP
    ALU0.RES -> r25                              # r25 = bv
    ALU1.RES -> B0
    B0? r25 -> r19                               # last_b = bv
    B0? IMM(1) -> r20                            # run = 1
    B0? IMM(destuff_next) -> GCU0.TRIG_JUMP
    NOP
    # rx_bits[rx_pos>>5] |= bv << (rx_pos&31), rx_pos++
    r22 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SRL
    r22 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> r23                            # rx_w
    ALU0.RES -> r24                              # rx_b
    r25 -> SHIFT0.A ; r24 -> SHIFT0.TRIG_SLL     # bv << (rx_pos&31)
    r23 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r23 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    SHIFT0.RES -> r26                            # shifted_bit
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r9 -> ALU0.A ; B0? r26 -> ALU0.TRIG_OR
    B1? r10 -> ALU1.A ; B1? r26 -> ALU1.TRIG_OR
    NOP
    NOP
    B0? ALU0.RES -> r9
    B1? ALU1.RES -> r10
    r23 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r22 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> r22
    B0? r11 -> ALU0.A ; B0? r26 -> ALU0.TRIG_OR
    r25 -> ALU1.A ; r19 -> ALU1.TRIG_CMP_EQ      # bv == last_b -> B1
    NOP
    B0? ALU0.RES -> r11
    ALU1.RES -> B1
    B1? r20 -> ALU0.A ; B1? IMM(1) -> ALU0.TRIG_ADD
    NB1? r25 -> r19
    NB1? IMM(1) -> r20
    B1? ALU0.RES -> r20
destuff_next:
    r21 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    ALU0.RES -> r21
    ALU0.RES -> ALU0.A ; r18 -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    ALU0.RES -> B0
    B0? IMM(destuff_loop) -> GCU0.TRIG_JUMP
    NOP

    # Recompute CRC-15 over first 70 bits of rx_bits (r9, r10, r11)
    IMM(0) -> r12                                # rx_crc = 0
    IMM(0) -> r21                                # i = 0
rxcrc_loop:
    r21 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SRL
    r21 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> r23
    ALU0.RES -> r24
    r23 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r23 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> B1
    NB0? r11 -> SHIFT0.A
    B0? r9 -> SHIFT0.A
    B1? r10 -> SHIFT0.A
    r24 -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    r12 -> SHIFT0.A ; IMM(14) -> SHIFT0.TRIG_SRL
    r12 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    SHIFT0.RES -> ALU1.A ; ALU0.RES -> ALU1.TRIG_XOR # bit ^ (crc>>14)
    SHIFT0.RES -> r26                            # crc << 1
    ALU0.RES -> r25                              # bv
    ALU1.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND # nxtbit
    r26 -> ALU1.A ; r40 -> ALU1.TRIG_AND         # (crc<<1) & 0x7FFF
    NOP
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    ALU1.RES -> r12
    NOP
    ALU0.RES -> B0
    NB0? r12 -> ALU0.A ; NB0? r39 -> ALU0.TRIG_XOR
    r21 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    NOP
    NB0? ALU0.RES -> r12
    ALU1.RES -> r21
    ALU1.RES -> ALU1.A ; IMM(70) -> ALU1.TRIG_CMP_LTU
    NOP
    NOP
    ALU1.RES -> B0
    B0? IMM(rxcrc_loop) -> GCU0.TRIG_JUMP
    NOP

    # Extract wire_crc (bits 70..84 of rx_bits: bits 6..20 of r11)
    # Extract rx_id (bits 1..11 and 14..31 of r9), rx_data (bits 38..69)
    IMM(0) -> r27                                # wire_crc
    IMM(70) -> r21
wcrc_loop:
    r21 -> ALU0.A ; IMM(64) -> ALU0.TRIG_SUB
    r27 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    NOP
    ALU0.RES -> r23
    r11 -> SHIFT0.A
    r23 -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> r27                            # wire_crc << 1
    r21 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU1.RES -> r21
    ALU1.RES -> ALU1.A ; IMM(85) -> ALU1.TRIG_CMP_LTU
    ALU0.RES -> ALU0.A ; r27 -> ALU0.TRIG_OR
    NOP
    ALU1.RES -> B0
    ALU0.RES -> r27
    B0? IMM(wcrc_loop) -> GCU0.TRIG_JUMP
    NOP

    # rx_id: bits 1..11 (11 bits) + bits 14..31 (18 bits) from r9
    IMM(0) -> r28                                # rx_id
    IMM(1) -> r21
rxid1_loop:
    r9 -> SHIFT0.A ; r21 -> SHIFT0.TRIG_SRL
    r28 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    r21 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD ; SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    SHIFT0.RES -> r28
    ALU1.RES -> r21
    ALU0.RES -> ALU0.A ; r28 -> ALU0.TRIG_OR
    ALU1.RES -> ALU1.A ; IMM(12) -> ALU1.TRIG_CMP_LTU
    NOP
    ALU0.RES -> r28
    ALU1.RES -> B0
    B0? IMM(rxid1_loop) -> GCU0.TRIG_JUMP
    NOP

    IMM(14) -> r21
rxid2_loop:
    r9 -> SHIFT0.A ; r21 -> SHIFT0.TRIG_SRL
    r28 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    r21 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD ; SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    SHIFT0.RES -> r28
    ALU1.RES -> r21
    ALU0.RES -> ALU0.A ; r28 -> ALU0.TRIG_OR
    ALU1.RES -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU
    NOP
    ALU0.RES -> r28
    ALU1.RES -> B0
    B0? IMM(rxid2_loop) -> GCU0.TRIG_JUMP
    NOP

    # rx_data: bits 38..69 (bits 6..31 of r10, then bits 0..5 of r11)
    IMM(0) -> r29                                # rx_data
    IMM(38) -> r21
rxdata_loop:
    r21 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SRL
    r21 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> r23
    ALU0.RES -> r24
    r23 -> ALU0.A ; IMM(1) -> ALU0.TRIG_CMP_EQ
    r29 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    NOP
    ALU0.RES -> B0
    B0? r10 -> SHIFT0.A
    NB0? r11 -> SHIFT0.A
    r24 -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> r29                            # rx_data << 1
    r21 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND
    ALU1.RES -> r21
    ALU1.RES -> ALU1.A ; IMM(70) -> ALU1.TRIG_CMP_LTU
    ALU0.RES -> ALU0.A ; r29 -> ALU0.TRIG_OR
    NOP
    ALU1.RES -> B0
    ALU0.RES -> r29
    B0? IMM(rxdata_loop) -> GCU0.TRIG_JUMP
    NOP

    # chk = bench_mix32(chk, rx_id ^ rx_data ^ (rx_crc==wire_crc ? 0xA5A50001 : 0))
    r12 -> ALU0.A ; r27 -> ALU0.TRIG_CMP_EQ
    r28 -> ALU1.A ; r29 -> ALU1.TRIG_XOR
    NOP
    ALU0.RES -> B0
    ALU1.RES -> r23                              # rx_id ^ rx_data
    B0? r23 -> ALU0.A ; B0? IMM(0xA5A50001) -> ALU0.TRIG_XOR
    NOP
    NOP
    B0? ALU0.RES -> r23
    r32 -> ALU0.A ; r23 -> ALU0.TRIG_XOR
    NOP
    NOP
    ALU0.RES -> MUL0.A
    r33 -> MUL0.TRIG_MUL
    NOP
    NOP
    MUL0.RES -> SHIFT0.A ; MUL0.RES -> r23
    IMM(13) -> SHIFT0.TRIG_SRL
    r1 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    SHIFT0.RES -> ALU0.A ; r23 -> ALU0.TRIG_XOR
    ALU1.RES -> r1
    ALU1.RES -> ALU1.A ; IMM(6) -> ALU1.TRIG_CMP_LTU
    ALU0.RES -> r32
    NOP
    ALU1.RES -> B0
    B0? IMM(frame_loop) -> GCU0.TRIG_JUMP
    NOP

    r32 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT

# -----------------------------------------------------------------------------
# Subroutine: push_msb_bits (r16 = val, r17 = count)
# Pushes r17 bits MSB-first into raw_bits (r2,r3,r4), updating r15 (bit_pos) and r12 (crc)
# -----------------------------------------------------------------------------
push_msb_bits:
    r17 -> ALU0.A ; IMM(1) -> ALU0.TRIG_SUB
    NOP
    NOP
    ALU0.RES -> r18                              # shift = count - 1
push_bit_loop:
    r16 -> SHIFT0.A ; r18 -> SHIFT0.TRIG_SRL
    r15 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND     # bit_pos & 31
    r15 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SRL  # bit_pos >> 5
    SHIFT0.RES -> ALU1.A ; IMM(1) -> ALU1.TRIG_AND # bv
    ALU0.RES -> r19                              # b_idx
    SHIFT0.RES -> r20                            # w_idx
    ALU1.RES -> r21                              # bv
    r21 -> SHIFT0.A ; r19 -> SHIFT0.TRIG_SLL     # bv << b_idx
    r20 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r20 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    SHIFT0.RES -> r22
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r2 -> ALU0.A ; B0? r22 -> ALU0.TRIG_OR
    B1? r3 -> ALU1.A ; B1? r22 -> ALU1.TRIG_OR
    NOP
    NOP
    B0? ALU0.RES -> r2
    B1? ALU1.RES -> r3
    r20 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r12 -> SHIFT0.A ; IMM(14) -> SHIFT0.TRIG_SRL
    r12 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    ALU0.RES -> B0 ; SHIFT0.RES -> ALU1.A ; r21 -> ALU1.TRIG_XOR
    SHIFT0.RES -> r23
    B0? r4 -> ALU0.A ; B0? r22 -> ALU0.TRIG_OR
    NOP
    ALU1.RES -> ALU1.A ; IMM(1) -> ALU1.TRIG_AND # nxtbit (T+3)
    r23 -> ALU1.A ; r40 -> ALU1.TRIG_AND         # (crc<<1)&0x7FFF (T+4)
    B0? ALU0.RES -> r4 ; ALU1.RES -> r43         # nxtbit ready at T+2 -> r43 (RF_B)!
    ALU1.RES -> r12                              # (crc<<1)&0x7FFF ready at T+3!
    r43 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r15 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> r15
    NB0? r12 -> ALU0.A ; NB0? r39 -> ALU0.TRIG_XOR
    r18 -> ALU1.A ; IMM(1) -> ALU1.TRIG_SUB
    NOP
    NB0? ALU0.RES -> r12
    ALU1.RES -> r18
    r18 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_LTS
    NOP
    NOP
    ALU0.RES -> B0
    NB0? IMM(push_bit_loop) -> GCU0.TRIG_JUMP
    NOP
    r41 -> GCU0.TRIG_JUMP
    NOP

# -----------------------------------------------------------------------------
# Subroutine: write_tx_bit (r16 = bv, r18 = tx_pos) -> writes tx_words[0..3] (r5..r8)
# -----------------------------------------------------------------------------
write_tx_bit:
    r18 -> SHIFT0.A ; IMM(5) -> SHIFT0.TRIG_SRL
    r18 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND
    NOP
    SHIFT0.RES -> r22                            # w_idx
    ALU0.RES -> r23                              # b_idx
    r16 -> SHIFT0.A ; r23 -> SHIFT0.TRIG_SLL
    r22 -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r22 -> ALU1.A ; IMM(1) -> ALU1.TRIG_CMP_EQ
    SHIFT0.RES -> r30
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r5 -> ALU0.A ; B0? r30 -> ALU0.TRIG_OR
    B1? r6 -> ALU1.A ; B1? r30 -> ALU1.TRIG_OR
    NOP
    NOP
    B0? ALU0.RES -> r5
    B1? ALU1.RES -> r6
    r22 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_EQ
    r22 -> ALU1.A ; IMM(3) -> ALU1.TRIG_CMP_EQ
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> B1
    B0? r7 -> ALU0.A ; B0? r30 -> ALU0.TRIG_OR
    B1? r8 -> ALU1.A ; B1? r30 -> ALU1.TRIG_OR
    NOP
    NOP
    B0? ALU0.RES -> r7
    B1? ALU1.RES -> r8
    r18 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    NOP
    NOP
    ALU0.RES -> r18
    r42 -> GCU0.TRIG_JUMP
    NOP
