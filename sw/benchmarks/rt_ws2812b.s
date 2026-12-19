# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.5.1 - Real-Time Zero-Jitter 800 kHz WS2812B LED Protocol Generator
# Clock assumption: 100 MHz (10 ns / cycle)
#   T0H = 40 cycles (400 ns), T0L = 85 cycles (850 ns)  -> 125 cycles / bit (1,250 ns)
#   T1H = 80 cycles (800 ns), T1L = 45 cycles (450 ns)  -> 125 cycles / bit (1,250 ns)
# Drives 2 RGB LEDs (48 bits total) with parallel LANE=4X saturating brightness math.
# Emits rising/falling pulse events to DMEM[0x200] (1 = high, 0 = low).
# Writes bit count (48) to DMEM[0] on completion.

    # Parallel SWAR LANE=4X color brightness blend (executes before reset-free frame)
    IMM(0x10402008) -> r1
    IMM(0x00BF6038) -> r2
    IMM(0x05102030) -> r3
    IMM(0x000285C0) -> r4
    LANE=4X ; r1 -> ALU0.A ; r2 -> ALU0.TRIG_ADD_SAT
    LANE=4X ; r3 -> ALU1.A ; r4 -> ALU1.TRIG_ADD_SAT
    NOP
    ALU0.RES -> r1                               # LED0 blended GRB word (24-bit used)
    ALU1.RES -> r2                               # LED1 blended GRB word (24-bit used)

    IMM(0x200) -> LSU0.ADDR
    IMM(1) -> r10                                # pulse HIGH value
    IMM(0) -> r11                                # pulse LOW value
    IMM(0) -> r12                                # total bits sent = 0
    IMM(0) -> r13                                # led_idx = 0 (0..1)
    r1 -> r3                                     # cur_word = LED0

led_loop:
    IMM(23) -> r4                                # bit_idx = 23 down to 0

bit_loop:
    # ---- Rising edge (t = 0) ----
    r10 -> LSU0.WDATA ; IMM(0) -> LSU0.TRIG_ST_W

    # Extract MSB bit: (cur_word >> bit_idx) & 1 -> B0 (B0=0 for '0', B0=1 for '1')
    r3 -> SHIFT0.A ; r4 -> SHIFT0.TRIG_SRL       # t=1
    r12 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD      # t=2
    SHIFT0.RES -> ALU0.A ; IMM(1) -> ALU0.TRIG_AND # t=3
    ALU1.RES -> r12                              # t=4
    ALU0.RES -> B0                               # t=5
    NOP                                          # t=6
    REPEAT=16 ; NOP                              # t=7..22
    REPEAT=16 ; NOP                              # t=23..38
    NB0? r11 -> LSU0.WDATA                       # t=39

    # ---- '0'-bit falling edge at t = 40 exact ----
    NB0? IMM(0) -> LSU0.TRIG_ST_W                # t=40 (emits LOW if bit==0)

    REPEAT=16 ; NOP                              # t=41..56
    REPEAT=16 ; NOP                              # t=57..72
    REPEAT=6 ; NOP                               # t=73..78
    B0? r11 -> LSU0.WDATA                        # t=79

    # ---- '1'-bit falling edge at t = 80 exact ----
    B0? IMM(0) -> LSU0.TRIG_ST_W                 # t=80 (emits LOW if bit==1)

    r4 -> ALU0.A ; IMM(1) -> ALU0.TRIG_SUB       # t=81 (bit_idx - 1)
    NOP                                          # t=82
    ALU0.RES -> r4                               # t=83
    ALU0.RES -> ALU1.A ; IMM(-1) -> ALU1.TRIG_CMP_EQ # t=84 (done 24 bits?)
    REPEAT=16 ; NOP                              # t=85..100
    REPEAT=16 ; NOP                              # t=101..116
    REPEAT=6 ; NOP                               # t=117..122
    Z? IMM(bit_loop) -> GCU0.TRIG_JUMP           # t=123 (next rise at t=125!)
    NOP                                          # t=124 (squashed when taken)

    # Next LED
    r13 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD
    r2 -> r3
    NOP
    ALU0.RES -> r13
    ALU0.RES -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    ALU0.RES -> B0
    B0? IMM(led_loop) -> GCU0.TRIG_JUMP
    NOP

    # Write total bit count (48) to DMEM[0]
    IMM(0) -> LSU0.ADDR ; r12 -> LSU0.WDATA ; IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
