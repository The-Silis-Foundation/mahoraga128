# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.5.1 Native Adaptation Kernel: ADAPT_ID=1 (proto_manchester_hdlc)
# Exploits pipelined SHIFT0.PEXT (0x55555555/0xAAAAAAAA), B0/B1 predication, and register-resident bitstreams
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

blk_loop:
    # payload = (0x3C95 + blk * 0x1357) & 0xFFFF
    r1 -> MUL0.A
    r37 -> MUL0.TRIG_MUL
    IMM(0) -> r11                                # i = 0 for CRC
    r38 -> r3                                    # crc = 0xFFFF
    MUL0.RES -> ALU0.A ; r36 -> ALU0.TRIG_ADD
    IMM(0) -> r4                                 # manch = 0
    NOP
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_AND    # payload
    NOP
    NOP
    ALU0.RES -> r2                               # r2 = payload

crc_manch_loop:
    # b = (payload >> i) & 1 ; crc_msb = ((crc >> 15) ^ b) & 1
    r2 -> SHIFT0.A ; r11 -> SHIFT0.TRIG_SRL
    r3 -> SHIFT0.A ; IMM(15) -> SHIFT0.TRIG_SRL
    r3 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL ; SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND # crc<<1, b
    SHIFT0.RES -> ALU1.A ; IMM(1) -> ALU1.TRIG_AND # crc >> 15
    SHIFT0.RES -> r12                            # crc << 1
    ALU0.RES -> r13                              # r13 = b
    ALU1.RES -> ALU0.A ; r13 -> ALU0.TRIG_XOR    # msb
    r12 -> ALU1.A ; r38 -> ALU1.TRIG_AND         # (crc<<1) & 0xFFFF
    r11 -> SHIFT0.A ; IMM(1) -> SHIFT0.TRIG_SLL  # i * 2
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ # msb == 0 -> B0
    ALU1.RES -> r3                               # r3 = crc_next
    r13 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ   # b == 0 -> B1
    ALU0.RES -> B0
    SHIFT0.RES -> r14                            # r14 = i*2
    ALU1.RES -> B1
    NB0? r3 -> ALU0.A ; NB0? r39 -> ALU0.TRIG_XOR # if msb: crc ^= 0x1021
    B1? IMM(2) -> SHIFT0.A                       # b==0 -> sym=2
    NB1? IMM(1) -> SHIFT0.A                      # b==1 -> sym=1
    r14 -> SHIFT0.TRIG_SLL                       # sym << (i*2)
    NB0? ALU0.RES -> r3
    r11 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # i + 1
    SHIFT0.RES -> ALU0.A ; r4 -> ALU0.TRIG_OR    # manch |= ...
    ALU1.RES -> r11
    ALU1.RES -> ALU1.A ; IMM(16) -> ALU1.TRIG_CMP_LTU
    ALU0.RES -> r4
    NOP
    ALU1.RES -> B0
    B0? IMM(crc_manch_loop) -> GCU0.TRIG_JUMP
    NOP

    # stream = payload | (crc << 16)
    r3 -> SHIFT0.A ; IMM(16) -> SHIFT0.TRIG_SLL
    # Pipelined Manchester decode via PEXT!
    r4 -> SHIFT0.A ; r33 -> SHIFT0.TRIG_PEXT     # dec_data (ready T+4)
    r4 -> SHIFT0.A ; r34 -> SHIFT0.TRIG_PEXT     # dec_inv (ready T+5)
    SHIFT0.RES -> ALU0.A ; r2 -> ALU0.TRIG_OR    # stream
    SHIFT0.RES -> r15                            # r15 = dec_data (ready T+5)
    SHIFT0.RES -> r16                            # r16 = dec_inv (ready T+6)
    ALU0.RES -> r17                              # r17 = stream
    IMM(0) -> r5                                 # stuffed_lo
    IMM(0) -> r6                                 # stuffed_hi
    IMM(0) -> r7                                 # sp = 0
    IMM(0) -> r8                                 # ones = 0
    IMM(0) -> r11                                # i = 0

stuff_loop:
    r17 -> SHIFT0.A ; r11 -> SHIFT0.TRIG_SRL
    r7 -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU  # sp < 32 -> B1
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND # b
    ALU1.RES -> B1
    r7 -> ALU1.A ; IMM(31) -> ALU1.TRIG_AND      # sp & 31
    ALU0.RES -> r12                              # r12 = b
    ALU0.RES -> ALU0.A ; IMM(0) -> ALU0.TRIG_CMP_EQ # b == 0 -> B0
    ALU1.RES -> r13                              # r13 = sp & 31
    r12 -> SHIFT0.A ; r13 -> SHIFT0.TRIG_SLL     # b << (sp & 31)
    ALU0.RES -> B0
    r7 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD       # sp + 1
    SHIFT0.RES -> ALU0.A ; B1? r5 -> ALU0.TRIG_OR
    NB1? r6 -> ALU0.TRIG_OR ; ALU1.RES -> r7
    NB0? r8 -> ALU1.A ; NB0? IMM(1) -> ALU1.TRIG_ADD # ones + 1
    B0? IMM(0) -> r8                             # if b==0: ones=0
    B1? ALU0.RES -> r5
    NB1? ALU0.RES -> r6
    NB0? ALU1.RES -> r8
    r8 -> ALU0.A ; IMM(5) -> ALU0.TRIG_CMP_EQ    # ones == 5 -> B0
    r11 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # i + 1
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> r11
    B0? r7 -> ALU0.A ; B0? IMM(1) -> ALU0.TRIG_ADD # if ones==5: sp++
    B0? IMM(0) -> r8                             # if ones==5: ones=0
    r11 -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU # i < 32
    B0? ALU0.RES -> r7
    NOP
    ALU1.RES -> B0
    B0? IMM(stuff_loop) -> GCU0.TRIG_JUMP
    NOP

    # Manchester valid_manch = ((dec_data ^ dec_inv) == 0xFFFF) ? 1 : 0
    r15 -> ALU0.A ; r16 -> ALU0.TRIG_XOR
    IMM(0) -> r9                                 # destuffed = 0
    IMM(0) -> r10                                # dp = 0
    ALU0.RES -> ALU0.A ; r38 -> ALU0.TRIG_CMP_EQ
    IMM(0) -> r8                                 # ones = 0
    IMM(0) -> r11                                # i = 0
    ALU0.RES -> SHIFT0.A ; IMM(24) -> SHIFT0.TRIG_SLL # (valid ? 0xFF000000 : 0)
    NOP
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(0x01000000) -> ALU0.TRIG_AND # valid_manch << 24
    r7 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ    # sp == 0?
    NOP
    ALU0.RES -> r18                              # r18 = valid_manch << 24
    ALU1.RES -> B0
    B0? IMM(destuff_done) -> GCU0.TRIG_JUMP
    NOP

destuff_loop:
    r11 -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU # i < 32 -> B1
    r11 -> ALU0.A ; IMM(31) -> ALU0.TRIG_AND     # i & 31
    r8 -> ALU1.A ; IMM(5) -> ALU1.TRIG_CMP_EQ    # ones == 5 -> B0
    ALU1.RES -> B1
    ALU0.RES -> r13                              # i & 31
    ALU1.RES -> B0
    B0? IMM(0) -> r8
    B0? IMM(destuff_next) -> GCU0.TRIG_JUMP
    NOP
    B1? r5 -> SHIFT0.A
    NB1? r6 -> SHIFT0.A
    r13 -> SHIFT0.TRIG_SRL
    NOP
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND # b
    NOP
    NOP
    ALU0.RES -> SHIFT0.A ; r10 -> SHIFT0.TRIG_SLL # b << dp
    ALU0.RES -> r12                              # b
    r10 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # dp + 1
    SHIFT0.RES -> ALU0.A ; r9 -> ALU0.TRIG_OR    # destuffed |= b << dp
    ALU1.RES -> r10
    r12 -> ALU1.A ; IMM(0) -> ALU1.TRIG_CMP_EQ   # b == 0 -> B0
    ALU0.RES -> r9
    ALU1.RES -> B0
    NB0? r8 -> ALU0.A ; NB0? IMM(1) -> ALU0.TRIG_ADD
    B0? IMM(0) -> r8
    NOP
    NB0? ALU0.RES -> r8
destuff_next:
    r11 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD      # i + 1
    r10 -> ALU1.A ; IMM(32) -> ALU1.TRIG_CMP_LTU # dp < 32 -> B1
    NOP
    ALU0.RES -> r11
    ALU0.RES -> ALU0.A ; r7 -> ALU0.TRIG_CMP_LTU # i < sp
    NOP
    NOP
    ALU0.RES -> ALU0.A ; ALU1.RES -> ALU0.TRIG_AND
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

    r32 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
