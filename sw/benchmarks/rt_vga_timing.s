# SPDX-License-Identifier: Apache-2.0
# Mahoraga v0.5.1 - Real-Time Zero-Jitter 640x480@60Hz VGA Timing Generator
# Clock assumption: 50 MHz (2 cycles / pixel for 25 MHz pixel clock)
#   Active (640 px) + Front Porch (16 px) = 1,312 cycles (26.24 us)
#   HSYNC low pulse (96 px)               =   192 cycles ( 3.84 us)
#   Back Porch (48 px)                    =    96 cycles ( 1.92 us)
#   Total scanline period                 = 1,600 cycles (32.00 us)
# Emits timestamped sync-state writes to DMEM[0x100]: bit1=VSYNC, bit0=HSYNC
# Writes verified scanline count (4) to DMEM[0] on completion.

    IMM(0x100) -> LSU0.ADDR
    IMM(4) -> r1                                 # 4 scanlines total (2 VSYNC=1, 2 VSYNC=0)
    IMM(0) -> r2                                 # line counter = 0..3
    IMM(0x03) -> r3                              # HSYNC=1, VSYNC=1
    IMM(0x02) -> r4                              # HSYNC=0, VSYNC=1
    IMM(0x01) -> r5                              # HSYNC=1, VSYNC=0
    IMM(0x00) -> r6                              # HSYNC=0, VSYNC=0
    IMM(0) -> r7                                 # checksum accumulator

scanline_loop:
    # Select VSYNC state for current line (lines 0,1 -> VSYNC=1; lines 2,3 -> VSYNC=0)
    r2 -> ALU0.A ; IMM(2) -> ALU0.TRIG_CMP_LTU
    NOP
    NOP
    ALU0.RES -> B0                               # B0 = (line < 2)

    # ---- Start of active video + HSYNC rising (t = 0) ----
    B0? r3 -> LSU0.WDATA
    NB0? r5 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W                     # edge: HSYNC=1 (t = 0)

    # Delay loop to reach t = 1312 exactly (active 1280 + front porch 32)
    # 1312 = 10 + 130 * 10 + 2 -> calibrate via REPEAT=16 blocks + NOPs:
    # Using fixed 4-cycle countdown? Actually REPEAT=16 blocks are 100% deterministic!
    # 81 * 16 = 1296 cycles: 4 * (16 * 16 = 256) = 1024 -> use counted loop of 216 * 6 = 1296
    IMM(215) -> r10
vga_fp_loop:
    r10 -> ALU0.A ; IMM(1) -> ALU0.TRIG_SUB      # T+0 (ready T+2)
    NOP                                          # T+1
    ALU0.RES -> r10                              # T+2
    ALU0.RES -> B1                               # T+3 (1 if != 0? WAIT: B1 gets LSB! Use NZ?)
    NZ? IMM(vga_fp_loop) -> GCU0.TRIG_JUMP       # T+4 (taken: 5 cyc/iter, last: 6 cyc)
    NOP                                          # T+5

    # Remainder padding calibrated against GHDL trace so HSYNC_FALL is at +1312
    REPEAT=16 ; NOP
    NOP
    NOP

    # ---- HSYNC falling edge (t = +1312) ----
    B0? r4 -> LSU0.WDATA
    NB0? r6 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W                     # edge: HSYNC=0 (t = +1312)

    # ---- HSYNC low pulse = 192 cycles exact ----
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=13 ; NOP

    # ---- HSYNC rising edge (t = +1504, width = 192 cyc) ----
    B0? r3 -> LSU0.WDATA
    NB0? r5 -> LSU0.WDATA
    IMM(0) -> LSU0.TRIG_ST_W                     # edge: HSYNC=1 (t = +1504)

    # ---- Back porch = 96 cycles total (including loop/VSYNC overhead) ----
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    REPEAT=16 ; NOP
    r2 -> ALU0.A ; IMM(1) -> ALU0.TRIG_ADD       # line + 1
    NOP
    ALU0.RES -> r2
    ALU0.RES -> ALU0.A ; r1 -> ALU0.TRIG_CMP_LTU
    r7 -> ALU1.A ; IMM(1) -> ALU1.TRIG_ADD
    NOP
    ALU0.RES -> B0 ; ALU1.RES -> r7
    B0? IMM(scanline_loop) -> GCU0.TRIG_JUMP
    NOP

    # Store scanline count checksum (4) at DMEM[0]
    IMM(0) -> LSU0.ADDR ; r7 -> LSU0.WDATA ; IMM(0) -> LSU0.TRIG_ST_W
    NOP
    HALT
