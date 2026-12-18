# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.5.1 Super-Pipelined Native Adaptation Kernel: ADAPT_ID=1 (proto_manchester_hdlc)
# Uses 16-entry manch_nib + rev4 + crc16_nib LUTs in DMEM (dual LSU0+LSU1), pipelined PEXT (0x55555555/0xAAAAAAAA),
# and super-pipelined stuff/destuff loops with delay-slot packing.
# Expected golden checksum at dmem[0]: 0xDEA6A4D1

    IMM(0x55AA1234) -> r32                       # chk
    IMM(0) -> r1                                 # blk
    IMM(0x55555555) -> r33
    IMM(0xAAAAAAAA) -> r34
    IMM(0x85EBCA6B) -> r35
    IMM(0x3C95) -> r36
    IMM(0x1357) -> r37
    IMM(0xFFFF) -> r38
    IMM(0x1021) -> r39
    IMM(0x100) -> r40                            # manch_nib LUT base
    IMM(0x140) -> r41                            # rev4 LUT base
    IMM(0x180) -> r42                            # crc16_nib LUT base
    IMM(0x3C) -> r43                             # nibble*4 mask

    # Build 16-entry LUTs (n = 0..15)
    IMM(0) -> r2                                 # n = 0
lut_init:
    # spread2[n] = (n&1) | ((n&2)<<1) | ((n&4)<<2) | ((n&8)<<3)
    r2 -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND       # n&1
    r2 -> ALU1.A ; IMM(2) -> ALU1.TRIG_AND       # n&2
    r2 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL   # n<<2
    ALU0.RES -> r3                               # n&1
    ALU1.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL # (n&2)<<1
    SHIFT0.RES -> ALU0.A ; IMM(16) -> ALU0.TRIG_AND # (n&4)<<2
    r2 -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SLL   # n<<3
    SHIFT0.RES -> ALU1.A ; r3 -> ALU1.TRIG_OR    # s01
    ALU0.RES -> r3                               # (n&4)<<2
    SHIFT0.RES -> ALU0.A ; IMM(64) -> ALU0.TRIG_AND # (n&8)<<3
    ALU1.RES -> ALU1.A ; r3 -> ALU1.TRIG_OR      # s012
    NOP
    ALU0.RES -> r3                               # (n&8)<<3
    ALU1.RES -> ALU0.A ; r3 -> ALU0.TRIG_OR      # spread2[n]
    NOP
    NOP
    ALU0.RES -> r3                               # r3 = spread2[n]
    r3 -> ALU0.A ; IMM(0x55) -> ALU0.TRIG_XOR    # spread2 ^ 0x55
    NOP
    NOP
    ALU0.RES -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    NOP
    NOP
    SHIFT0.RES -> ALU0.A ; r3 -> ALU0.TRIG_OR    # manch_nib[n]
    r2 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL   # n*4
    NOP
    SHIFT0.RES -> r10 ; ALU0.RES -> LSU0.WDATA   # r10 = n*4
    NOP
    r10 -> LSU0.ADDR ; r40 -> LSU0.TRIG_ST_W     # store manch_nib[n]

    # rev4[n] = ((n&1)<<3) | ((n&2)<<1) | ((n>>1)&2) | ((n>>3)&1)
    r2 -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SLL
    r2 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL
    SHIFT0.RES -> ALU0.A ; IMM(8) -> ALU0.TRIG_AND
    r2 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU1.A ; IMM(4) -> ALU1.TRIG_AND
    ALU0.RES -> r3
    SHIFT0.RES -> ALU0.A ; IMM(2) -> ALU0.TRIG_AND # (n>>1)&2 (reads n>>1!)
    r2 -> SHIFT0.A ; IMM(3) -> SHIFT0.TRIG_SRL   # n>>3
    ALU1.RES -> ALU1.A ; r3 -> ALU1.TRIG_OR      # s01
    SHIFT0.RES -> r3                             # (n>>3)&1 (ready +2!)
    ALU0.RES -> ALU0.A ; r3 -> ALU0.TRIG_OR      # (n>>1)&2 | (n>>3)&1
    NOP
    ALU1.RES -> ALU0.A ; ALU0.RES -> ALU0.TRIG_OR # rev4[n]
    NOP
    NOP
    ALU0.RES -> LSU0.WDATA ; r10 -> LSU0.ADDR
    r41 -> LSU0.TRIG_ST_W                        # store rev4[n]

    # crc16_nib[n]: 4 steps starting from c = n << 12
    r2 -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_SLL
    IMM(0) -> r11                                # k = 0..3
    NOP
    SHIFT0.RES -> r3                             # c
crc_lut_step:
    r3 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL   # c << 1 (ready +2)
    r3 -> SHIFT0.A ; IMM(15) -> SHIFT0.TRIG_SRL  # c >> 15 (ready +3)
    SHIFT0.RES -> ALU0.A ; r38 -> ALU0.TRIG_AND  # (c<<1)&0xFFFF
    SHIFT0.RES -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ # bit15 == 0 -> B0
    r11 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # k + 1
    ALU0.RES -> r3 ; ALU1.RES -> B0
    NB0? r3 -> ALU0.A ; NB0? r39 -> ALU0.TRIG_XOR ; ALU1.RES -> r11
    r11 -> ALU1.A ; IMM(4) -> ALU1.TRIG_CMP_LTU
    NOP
    NB0? ALU0.RES -> r3
    ALU1.RES -> B0
    B0? IMM(crc_lut_step) -> GCU0.TRIG_JUMP
    NOP

    r3 -> LSU0.WDATA ; r10 -> LSU0.ADDR
    r42 -> LSU0.TRIG_ST_W                        # store crc16_nib[n]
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

blk_loop:
    # payload = (0x3C95 + blk * 0x1357) & 0xFFFF
    r1 -> MUL0.A
    r37 -> MUL0.TRIG_MUL
    NOP
    NOP
    NOP
    MUL0.RES -> ALU0.A ; r36 -> ALU0.TRIG_ADD
    NOP
    NOP
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_AND
    NOP
    NOP
    ALU0.RES -> r2                               # r2 = payload

    # Fast Manchester encode via manch_nib LUT (4 nibbles -> r4)
    r2 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL   # (payload & 0xF) << 2
    r2 -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SRL   # ((payload>>4)&0xF)<<2
    SHIFT0.RES -> ALU0.A ; r43 -> ALU0.TRIG_AND
    SHIFT0.RES -> ALU1.A ; r43 -> ALU1.TRIG_AND
    r2 -> SHIFT0.A ; IMM(6) -> SHIFT0.TRIG_SRL ; ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W
    r2 -> SHIFT0.A ; IMM(10) -> SHIFT0.TRIG_SRL
    SHIFT0.RES -> ALU0.A ; r43 -> ALU0.TRIG_AND ; ALU1.RES -> LSU1.ADDR # nib2, nib1 addr
    SHIFT0.RES -> ALU1.A ; r43 -> ALU1.TRIG_AND ; r40 -> LSU1.TRIG_LD_W ; LSU0.RDATA -> r11 # nib3, nib1 load, r11=m0
    ALU0.RES -> LSU0.ADDR ; r40 -> LSU0.TRIG_LD_W # nib2 load
    ALU1.RES -> LSU1.ADDR                        # nib3 addr
    r40 -> LSU1.TRIG_LD_W                        # nib3 load
    LSU1.RDATA -> SHIFT0.A ; IMM(8) -> SHIFT0.TRIG_SLL # m1<<8 (ready +2)
    NOP
    SHIFT0.RES -> ALU0.A ; r11 -> ALU0.TRIG_OR ; LSU0.RDATA -> r12 # m0|(m1<<8), r12=m2
    r12 -> SHIFT0.A ; IMM(16) -> SHIFT0.TRIG_SLL # m2<<16
    LSU1.RDATA -> r44 ; ALU0.RES -> r11          # r44=m3, r11=m01
    SHIFT0.RES -> ALU0.A ; r11 -> ALU0.TRIG_OR   # m012 (ready at +2)
    r44 -> SHIFT0.A ; IMM(24) -> SHIFT0.TRIG_SLL # m3<<24 (ready at +2)
    NOP
    SHIFT0.RES -> ALU1.A ; ALU0.RES -> ALU1.TRIG_OR # manch = m012 | (m3<<24)
    NOP
    NOP
    ALU1.RES -> r4                               # r4 = manch

    # Fast 4-step nibble CRC-16-CCITT via rev4 + crc16_nib LUTs
    # Also issue pipelined PEXT for dec_data (r15) and dec_inv (r16) in parallel!
    r4 -> SHIFT0.A ; r33 -> SHIFT0.TRIG_PEXT     # dec_data (ready +3)
    r4 -> SHIFT0.A ; r34 -> SHIFT0.TRIG_PEXT     # dec_inv (ready +4)
    r38 -> r3                                    # crc = 0xFFFF
    SHIFT0.RES -> r15                            # dec_data (+3)
    SHIFT0.RES -> r16                            # dec_inv (+4)
    IMM(0) -> r11                                # shift = 0, 4, 8, 12
crc_nib_loop:
    r2 -> SHIFT0.A ; r11 -> SHIFT0.TRIG_SRL      # payload >> shift (ready +2)
    r3 -> SHIFT0.A ; IMM(12) -> SHIFT0.TRIG_SRL  # crc >> 12 (ready +3)
    SHIFT0.RES -> ALU0.A ; IMM(0xF) -> ALU0.TRIG_AND # nib (ready +4)
    SHIFT0.RES -> r12 ; r3 -> SHIFT0.A ; IMM(4) -> SHIFT0.TRIG_SLL # r12=crc>>12, crc<<4 (+5)
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL # nib * 4 (+6)
    SHIFT0.RES -> ALU1.A ; r38 -> ALU1.TRIG_AND  # (crc<<4)&0xFFFF (+7)
    SHIFT0.RES -> r13 ; r11 -> ALU0.A ; IMM(4) -> ALU0.TRIG_ADD # r13=nib*4, shift+4 (+8)
    r13 -> LSU0.ADDR ; r41 -> LSU0.TRIG_LD_W ; ALU1.RES -> r3 # rev4[nib] (+10)
    ALU0.RES -> r11 ; ALU0.RES -> ALU1.A ; IMM(16) -> ALU1.TRIG_CMP_LTU
    NOP
    LSU0.RDATA -> ALU0.A ; r12 -> ALU0.TRIG_XOR
    ALU1.RES -> B0
    ALU0.RES -> SHIFT0.A ; IMM(2) -> SHIFT0.TRIG_SLL # idx * 4
    NOP
    SHIFT0.RES -> r13
    r13 -> LSU0.ADDR ; r42 -> LSU0.TRIG_LD_W    # crc16_nib[idx]
    NOP
    NOP
    LSU0.RDATA -> ALU0.A ; r3 -> ALU0.TRIG_XOR   # crc_next (ready +2)
    NOP
    NOP
    ALU0.RES -> r3                               # update crc BEFORE jump!
    B0? IMM(crc_nib_loop) -> GCU0.TRIG_JUMP
    NOP

    # stream = payload | (crc << 16) -> r17
    r3 -> SHIFT0.A ; IMM(16) -> SHIFT0.TRIG_SLL
    IMM(0) -> r5                                 # stuffed_lo
    IMM(0) -> r6                                 # stuffed_hi
    SHIFT0.RES -> ALU0.A ; r2 -> ALU0.TRIG_OR
    IMM(0) -> r7                                 # sp = 0
    IMM(0) -> r8                                 # ones = 0
    ALU0.RES -> r17                              # r17 = stream
    IMM(0) -> r11                                # i = 0

    # Super-pipelined stuff_loop (~16 cycles/bit)
stuff_loop:
    r7 -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU
    r17 -> SHIFT0.A ; r11 -> SHIFT0.TRIG_SRL
    ALU1.RES -> B1 ; r7 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND ; r11 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    ALU0.RES -> r13
    ALU0.RES -> SHIFT0.A ; r13 -> SHIFT0.TRIG_SLL
    ALU1.RES -> r11 ; ALU1.RES -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ
    r7 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD ; ALU1.RES -> r14
    SHIFT0.RES -> ALU0.A ; B1? r5 -> ALU0.TRIG_OR
    NB1? r6 -> ALU0.TRIG_OR ; ALU1.RES -> r7 ; ALU0.RES -> B0 # B0=(b==0), r7=sp+1
    NB0? r8 -> ALU1.A ; NB0? IMM(1) -> ALU1.TRIG_ADD
    B0? IMM(0) -> r8
    B1? ALU0.RES -> r5
    NB1? ALU0.RES -> r6
    NB0? ALU1.RES -> r8
    r8 -> ALU0.A ; IMM(5) -> ALU0.TRIG_CMP_EQ    # ones == 5
    r14 -> B1                                    # B1 = (i < 32)
    NOP
    ALU0.RES -> B0                               # B0 = (ones == 5)
    B0? r7 -> ALU0.A ; B0? IMM(1) -> ALU0.TRIG_ADD
    B0? IMM(0) -> r8
    NOP
    B0? ALU0.RES -> r7                           # update sp BEFORE jump!
    B1? IMM(stuff_loop) -> GCU0.TRIG_JUMP
    NOP

    # Manchester valid_manch = ((dec_data ^ dec_inv) == 0xFFFF) ? 1 : 0
    r15 -> ALU0.A ; r16 -> ALU0.TRIG_XOR
    IMM(0) -> r9                                 # destuffed = 0
    IMM(0) -> r10                                # dp = 0
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_CMP_EQ
    IMM(0) -> r8                                 # ones = 0
    IMM(0) -> r11                                # i = 0
    ALU0.RES -> SHIFT0.A ; IMM(24) -> SHIFT0.TRIG_SLL
    NOP
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x01000000) -> ALU0.TRIG_AND
    r7 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ    # sp == 0?
    NOP
    ALU0.RES -> r18                              # valid_manch << 24
    ALU1.RES -> B0
    B0? IMM(destuff_done) -> GCU0.TRIG_JUMP
    NOP

    # Super-pipelined destuff_loop (~20 cycles/bit)
destuff_loop:
    r11 -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU # i < 32 -> B1
    r11 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND     # i & 31
    r8 -> ALU1.A ; IMM(5) -> ALU1.TRIG_CMP_EQ    # ones == 5 -> B0
    ALU1.RES -> B1 ; ALU0.RES -> r13
    ALU1.RES -> B0
    B0? IMM(0) -> r8
    B0? IMM(destuff_next) -> GCU0.TRIG_JUMP
    B1? r5 -> SHIFT0.A                           # delay slot!
    NB1? r6 -> SHIFT0.A
    r13 -> SHIFT0.TRIG_SRL
    r10 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # dp + 1 (ready +2)
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND # b (ready +2)
    r11 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # i + 1 (ready +2; ALU1.RES=dp+1 is HERE? NO! +2 is NEXT!)
    ALU0.RES -> SHIFT0.A ; r10 -> SHIFT0.TRIG_SLL ; ALU1.RES -> r10 # b << dp, dp+1
    ALU0.RES -> r12                              # b
    r12 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ   # b == 0 -> B0 (ready +2)
    SHIFT0.RES -> ALU0.A ; r9 -> ALU0.TRIG_OR ; ALU1.RES -> r11 # destuffed | (b<<dp), i+1
    r10 -> ALU0.A ; IMM(32) -> ALU0.TRIG_CMP_LTU # dp < 32 (ready +2, ALU0.RES is destuffed HERE? NO, ready at +2 = NEXT!)
    ALU1.RES -> B0 ; ALU0.RES -> r9              # B0=(b==0), r9=destuffed
    NB0? r8 -> ALU0.A ; NB0? IMM(1) -> ALU0.TRIG_ADD ; ALU0.RES -> r14
    r11 -> ALU1.A ; r7 -> ALU1.TRIG_CMP_LTU ; B0? IMM(0) -> r8
    NB0? ALU0.RES -> r8
    NOP
    ALU1.RES -> ALU0.A ; r14 -> ALU0.TRIG_AND    # (i<sp) & (dp<32)
    NOP
    NOP
    ALU0.RES -> B0
    B0? IMM(destuff_loop) -> GCU0.TRIG_JUMP
    NOP

destuff_next:
    r11 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD      # i + 1
    r10 -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU # dp < 32
    NOP
    ALU0.RES -> r11
    ALU0.RES -> ALU0.A ; r7 -> ALU0.TRIG_CMP_LTU # i < sp
    ALU1.RES -> r14
    NOP
    ALU0.RES -> ALU0.A ; r14 -> ALU0.TRIG_AND
    NOP
    NOP
    ALU0.RES -> B0
    B0? IMM(destuff_loop) -> GCU0.TRIG_JUMP
    NOP

destuff_done:
    # chk = bench_mix32(r32, dec_data ^ destuffed ^ (valid_manch << 24))
    r15 -> ALU0.A ; r9 -> ALU0.TRIG_XOR
    NOP
    NOP
    ALU0.RES -> ALU0.A ; r18 -> ALU0.TRIG_XOR
    NOP
    NOP
    r32 -> ALU0.A ; ALU0.RES -> ALU0.TRIG_XOR
    NOP
    NOP
    ALU0.RES -> MUL0.A
    r35 -> MUL0.TRIG_MUL
    NOP
    NOP
    NOP
    MUL0.RES -> SHIFT0.A ; MUL0.RES -> r19
    IMM(13) -> SHIFT0.TRIG_SRL
    r1 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD       # blk + 1
    SHIFT0.RES -> ALU0.A ; r19 -> ALU0.TRIG_XOR
    ALU1.RES -> r1
    ALU1.RES -> ALU1.A ; IMM(16) -> ALU1.TRIG_CMP_LTU
    ALU0.RES -> r32
    NOP
    ALU1.RES -> B0
    B0? IMM(blk_loop) -> GCU0.TRIG_JUMP
    NOP

    IMM(0) -> LSU0.ADDR ; r32 -> LSU0.WDATA ; IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
