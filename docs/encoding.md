# Mahoraga v0 — 128-Bit Instruction Bundle Encoding (`docs/encoding.md`)

## 1. Overview
`Mahoraga v0` uses an uncompressed, fixed **128-bit** (`[127:0]`) VLIW/TTA instruction bundle.
All fields are **table-driven** across:
- RTL: [`rtl/core/mahoraga_pkg.vhd`](../rtl/core/mahoraga_pkg.vhd)
- Assembler: [`tools/asm/mahoraga_asm.py`](../tools/asm/mahoraga_asm.py)
- Golden Simulator: [`sim/golden/mahoraga_sim.py`](../sim/golden/mahoraga_sim.py)

---

## 2. Top-Level 128-Bit Bundle Layout

| Bits | Width | Field | Description |
| :--- | :---: | :--- | :--- |
| `[127:126]` | 2 | `FMT` | Bundle format selector (`00` = 6-Move + 21b IMM, `01` = 8-Move Full Bus, `10` = 5-Move + 32b IMM, `11` = Reserved) |
| `[125:124]` | 2 | `LANE` | Global SWAR partition: `00`=`1×32`, `01`=`2×16`, `10`=`4×8`, `11`=`8×4` (when `SWAR_NIBBLE_EN=true`) |
| `[123:120]` | 4 | `REPEAT` | Hardware loop count minus 1 (`0` = 1 execution, `15` = 16 executions) |
| `[119]` | 1 | `HALT` | `1` = halt core cleanly after this bundle retires |
| `[118:117]` | 2 | `RESV` | Reserved (`00`) |
| `[116:84]` | 33 | `RF_IDX` | Decoupled 4R/2W Split-Bank RF index & indirect-mode group (`RF_A` + `RF_B`) |
| `[83:0]` | 84 | `PAYLOAD` | Format-dependent move slots and immediate field |

### 2.1 Split-Bank RF-Index Field Group (`[116:84]`, 33 bits) & Packed `RF_IND`
The 64-entry RF is split into two independent `32×XLEN` `2R/1W` LUTRAM banks:
- **`RF_A` (`r0..r31`):** `RFR0`, `RFR1`, `RFW0` — supports `RF_INDIRECT_EN` (`IND=1` adds `port_offset[4:0]` mod 32).
- **`RF_B` (`r32..r63`):** `RFR2`, `RFR3`, `RFW1` — direct-only (`IDX[4:0] + 32`), saving indirect mux/adder logic.

Writing to `RF_IND` latches a **packed 15-bit `RF_A` per-port offset vector**:
- `rf_ind[4:0]`   -> `RFW0` offset
- `rf_ind[9:5]`   -> `RFR0` offset
- `rf_ind[14:10]` -> `RFR1` offset

| Bits | Port | Bank | Subfields |
| :--- | :--- | :---: | :--- |
| `[116:111]` | `RFR0` | `RF_A` | `[116]`=`IND`, `[115:111]`=`IDX[4:0]` |
| `[110:105]` | `RFR1` | `RF_A` | `[110]`=`IND`, `[109:105]`=`IDX[4:0]` |
| `[104:100]` | `RFR2` | `RF_B` | `[104:100]`=`IDX[4:0]` (`r32..r63`) |
| `[99:95]` | `RFR3` | `RF_B` | `[99:95]`=`IDX[4:0]` (`r32..r63`) |
| `[94:89]` | `RFW0` | `RF_A` | `[94]`=`IND`, `[93:89]`=`IDX[4:0]` |
| `[88:84]` | `RFW1` | `RF_B` | `[88:84]`=`IDX[4:0]` (`r32..r63`) |

---

## 3. Payload Formats (`[83:0]`, 84 bits)

### 3.1 `FMT = 00`: 6-Move Compute + 21-Bit Immediate
Exercises `BUS0, BUS1, BUS2, BUS3, BUS4, BUS6` simultaneously with a 21-bit signed immediate (`IMM[20:0]`):
- `[83:73]` (11b): `BUS0` move slot (`GUARD[3] + SRC[3] + DST[5]`)
- `[72:62]` (11b): `BUS1` move slot (`GUARD[3] + SRC[3] + DST[5]`)
- `[61:51]` (11b): `BUS2` move slot (`GUARD[3] + SRC[3] + DST[5]`)
- `[50:41]` (10b): `BUS3` move slot (`GUARD[3] + SRC[3] + DST[4]`)
- `[40:31]` (10b): `BUS4` move slot (`GUARD[3] + SRC[3] + DST[4]`)
- `[30:21]` (10b): `BUS6` move slot (`GUARD[3] + SRC[3] + DST[4]`)
- `[20:0]` (21b): `IMM[20:0]` (sign-extended to `XLEN`)

### 3.2 `FMT = 01`: 8-Move Full-Bus Bundle
Exercises all 8 transport buses (`BUS0..BUS7`) simultaneously (`IMM` decoded via a 4-entry LUT in `[1:0]`):
- `[83:73]` (11b): `BUS0` move slot (`G[3]+S[3]+D[5]`)
- `[72:62]` (11b): `BUS1` move slot (`G[3]+S[3]+D[5]`)
- `[61:51]` (11b): `BUS2` move slot (`G[3]+S[3]+D[5]`)
- `[50:41]` (10b): `BUS3` move slot (`G[3]+S[3]+D[4]`)
- `[40:31]` (10b): `BUS4` move slot (`G[3]+S[3]+D[4]`)
- `[30:21]` (10b): `BUS5` move slot (`G[3]+S[3]+D[4]`)
- `[20:11]` (10b): `BUS6` move slot (`G[3]+S[3]+D[4]`)
- `[10:2]` (9b): `BUS7` move slot (`G[3]+S[3]+D[3]`)
- `[1:0]` (2b): `IMM_LUT`: `"00"->0`, `"01"->1`, `"10"->4`, `"11"->-1` (all `'1'`s across `XLEN`)

### 3.3 `FMT = 10`: 5-Move + 32-Bit Immediate
Exercises `BUS0, BUS1, BUS4, BUS5, BUS6` with a full 32-bit immediate (`IMM[31:0]`):
- `[83:73]` (11b): `BUS0` move slot
- `[72:62]` (11b): `BUS1` move slot
- `[61:52]` (10b): `BUS4` move slot
- `[51:42]` (10b): `BUS6` move slot
- `[41:32]` (10b): `BUS5` move slot (`LSU1` / `RFW0`)
- `[31:0]` (32b): `IMM[31:0]` (sign-extended if `XLEN=64`)

### 3.4 128-Bit Bit-Budget Trade-Off Note
Fitting 8 move slots + 3-bit guards + 4R/1W 64-entry RF indices (with indirect flags) + per-FU opcodes + wide immediates into 128 bits creates a natural 128-bit budget tension (`9 + 35 + 82 = 126` bits before `IMM`). Rather than shrinking the RF or reducing guard expressiveness, `v0` uses the 2-bit `FMT` header to multiplex `IMM` width (`21b` in 6-bus mode, `2b` in full 8-bus mode, `32b` in 4-bus mode). The assembler automatically selects the narrowest matching `FMT`.

---

## 4. Per-Move Guard Encoding (3 bits)

| Code | Mnemonic | Condition |
| :---: | :--- | :--- |
| `000` | `ALWAYS` | Unconditional (default) |
| `001` | `Z` | `flag_z = 1` |
| `010` | `NZ` | `flag_z = 0` |
| `011` | `B0` | `BOOL_RF[0] = 1` |
| `100` | `NB0` | `BOOL_RF[0] = 0` |
| `101` | `ANY` | `flag_any = 1` (any SWAR lane match) |
| `110` | `NB1` | `BOOL_RF[1] = 0` |
| `111` | `B1` | `BOOL_RF[1] = 1` |

---

## 5. Per-Bus Local Socket Maps

### 5.1 Source Sockets (`SRC`, 3 bits per bus)
`0 = NONE` (move is a NOP), `1 = IMM` on every bus. Slots `2..7`:

| Bus | `2` | `3` | `4` | `5` | `6` | `7` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `BUS0` | `RFR0` | `RFR1` | `ALU0.RES` | `ALU1.RES` | `LSU0.RDATA` | `GCU0.CSR` |
| `BUS1` | `RFR1` | `RFR2` | `ALU0.RES` | `SHIFT0.RES` | `LSU1.RDATA` | `GCU0.PC` |
| `BUS2` | `RFR2` | `RFR3` | `ALU1.RES` | `SHIFT0.RES` | `MUL0.RES` | `B0` |
| `BUS3` | `RFR0` | `RFR3` | `ALU0.RES` | `MUL0.RES` | `LSU1.RDATA` | `GCU0.CSR` |
| `BUS4` | `RFR0` | `RFR1` | `ALU0.RES` | `ALU1.RES` | `SHIFT0.RES` | `LSU0.RDATA` |
| `BUS5` | `RFR2` | `RFR3` | `ALU0.RES` | `ALU1.RES` | `MUL0.RES` | `LSU1.RDATA` |
| `BUS6` | `RFR0` | `RFR2` | `ALU0.RES` | `SHIFT0.RES` | `LSU0.RDATA` | `B1` |
| `BUS7` | `RFR1` | `RFR3` | `ALU1.RES` | `MUL0.RES` | `LSU1.RDATA` | `GCU0.CSR` |

### 5.2 Destination Sockets (`DST`, per-bus width)
- **`BUS0` (`DST[4:0]`, 5b):** `0=NONE`, `1=RFW0`, `2=RF_IND`, `3=ALU0.A`, `4=ALU0.M`, `5..18=ALU0.TRIG_<OP>` (`ADD, SUB, ADD_SAT, SUB_SAT, MIN, MAX, AND, OR, XOR, NOT, CMP_EQ, CMP_LTU, CMP_LTS, SELECT_MASK`), `19=ALU1.A`, `20=LSU0.ADDR`, `21=GCU0.A`, `22=RFW1`, `23=B0`, `24=B1`, `25=ALU0.TRIG_CMP_GTU`, `26=ALU0.TRIG_CMP_GTS`.
- **`BUS1` (`DST[4:0]`, 5b):** `0=NONE`, `1=RFW0`, `2=RF_IND`, `3=ALU1.A`, `4=ALU1.M`, `5..18=ALU1.TRIG_<OP>`, `19=ALU0.A`, `20=SHIFT0.A`, `21=LSU1.ADDR`, `22=RFW1`, `23=B0`, `24=B1`, `25=ALU1.TRIG_CMP_GTU`, `26=ALU1.TRIG_CMP_GTS`.
- **`BUS2` (`DST[4:0]`, 5b):** `0=NONE`, `1=RFW0`, `2=RF_IND`, `3=SHIFT0.A`, `4=SHIFT0.C`, `5..19=SHIFT0.TRIG_<OP>` (`SLL, SRL, SRA, ROL, ROR, BEXT, BINS, PEXT, BSWAP, SHUFFLE, ZIP, UNZIP, POPCNT, CLZ, FIRST_MATCH`), `20=ALU0.A`, `21=ALU1.A`, `22=RFW1`, `23=B0`, `24=B1`.
- **`BUS3` (`DST[3:0]`, 4b):** `0=NONE`, `1=RFW0`, `2=RF_IND`, `3=MUL0.A`, `4..13=MUL0.TRIG_<OP>` (`MUL, MULH, MULHU, MULHSU, MAC, DOT, DIV, DIVU, REM, REMU`), `14=RFW1`.
- **`BUS4` (`DST[3:0]`, 4b):** `0=NONE`, `1=RFW0`, `2=LSU0.ADDR`, `3=LSU0.WDATA`, `4..13=LSU0.TRIG_<OP>` (`LD_B, LD_BU, LD_H, LD_HU, LD_W, ST_B, ST_H, ST_W, LD_D, ST_D`), `14=RFW1`.
- **`BUS5` (`DST[3:0]`, 4b):** `0=NONE`, `1=RFW0`, `2=LSU1.ADDR`, `3=LSU1.WDATA`, `4..13=LSU1.TRIG_<OP>` (`LD_B, LD_BU, LD_H, LD_HU, LD_W, ST_B, ST_H, ST_W, LD_D, ST_D`), `14=RFW1`.
- **`BUS6` (`DST[3:0]`, 4b):** `0=NONE`, `1=RFW0`, `2=RF_IND`, `3=GCU0.A`, `4=GCU0.TRIG_JUMP`, `5=GCU0.TRIG_CALL`, `6=GCU0.TRIG_TBL_BASE`, `7=GCU0.TRIG_TBL_JUMP`, `8=GCU0.TRIG_CSR_RD`, `9=GCU0.TRIG_CSR_WR`, `10=RFW1`, `11=B0`, `12=B1`.
- **`BUS7` (`DST[2:0]`, 3b):** `0=NONE`, `1=RFW0`, `2=RF_IND`, `3=ALU0.A`, `4=ALU1.A`, `5=SHIFT0.A`, `6=MUL0.A`, `7=RFW1`.

---

## 6. Functional Unit Operand & Trigger-Port Contracts

| FU | Port | Role | Ops Using Port |
| :--- | :--- | :--- | :--- |
| **`ALU_SWAR`** | `A` | Primary operand `a` | All 2-input & 3-input ops (`NOT` ignores `A`) |
| | `M` | 3rd operand `mask` (`(a & m) \| (b & ~m)`) | `SELECT_MASK` |
| | `TRIG_<OP>` | Operand `b` + triggers ALU compute | All 16 ops (`ADD..SELECT_MASK, CMP_GTU, CMP_GTS`) |
| **`SHIFT_PERM`** | `A` | Primary data word | All 15 ops |
| | `C` | 3rd operand (insert value) | `BINS` (`a[off+:wid] = c[0+:wid]`) |
| | `TRIG_<OP>` | Shift amount / `BEXT`/`BINS` `[11:6]=width,[5:0]=off` / `PEXT` mask (3-cycle 2-stage chunked) / `SHUFFLE` sel / `ZIP`/`UNZIP` second vector | All 15 ops |
| **`MUL_DIV`** | `A` | Multiplicand / dividend | All 10 ops (`MUL..REMU`) |
| | `TRIG_<OP>` | Multiplier / divisor + trigger (`MUL/MULH/MAC/DOT`: 3-cycle 2-stage pipelined; iterative `DIV/REM`: `XLEN+2` cycles, 2-cycle on `0` / `INT_MIN/-1`) | All 10 ops |
| **`LSU`** | `ADDR` | Base address | All `LD_*` and `ST_*` |
| | `WDATA` | Store data | `ST_B`, `ST_H`, `ST_W`, `ST_D` |
| | `TRIG_<OP>` | Signed/unsigned byte offset (`eff = ADDR + offset`) + trigger | All `LD_*` and `ST_*` |
| **`GCU`** | `A` | `TBL_BASE` stride (`A[3:0]`) or `CSR_WR` write data | `TBL_BASE`, `CSR_WR` |
| | `TRIG_<OP>` | Target PC (`JUMP`/`CALL`), base (`TBL_BASE`), index (`TBL_JUMP`), CSR addr (`CSR_RD`/`CSR_WR`) | All 6 ops |

---

## 7. Control & Status Registers (CSRs)

| Addr | Name | Access | Bit Layout |
| :---: | :--- | :---: | :--- |
| `0x00` | `CSR_STATUS` | R/W | `[0]`=sticky `LSU_WCOLL` (write `0` to clear), `[1]`=`HALTED`, `[2]`=sticky `MEM_ERR` |
| `0x01` | `CSR_FLAGS` | R | `[0]=Z`, `[1]=C`, `[2]=ANY`, `[3]=ALL`, `[4]=EVENT`, `[5]=B0`, `[6]=B1` |
| `0x02` | `CSR_LINK` | R | Return address (`PC + 16`) from last `GCU0.TRIG_CALL` |
| `0x03` | `CSR_RF_SINK` | R/W | `[6]=EN` (reset `0`), `[5:0]=IDX` (reset `0`); drops writes & returns `0` on reads to `IDX` when `EN=1` |
| `0x10` | `CSR_MFEAT0` | R | `[31:24]=XLEN`, `[23:16]=NUM_BUSES`, `[15:12]=N_ALU_SWAR`, `[11:8]=N_LSU`, `[7:4]=N_SHIFT_PERM`, `[3:0]=N_MUL_DIV` |
| `0x11` | `CSR_MFEAT1` | R | `[0]=RF_INDIRECT_EN`, `[1]=FU_DIV_EN`, `[2]=SWAR_NIBBLE_EN`, `[15:8]=RF_NUM_REGS`, `[23:16]=N_GCU` |
| `0x4A` | `MARCH_CFG0` | R (M/S; bare-metal) | Topology discovery: `XLEN`, `NUM_BUSES`, `G_BUNDLE_W`, `G_ALU_LATENCY`, `RF_DEPTH`, `HAS_RF_IND`, `HAS_BOOL_RF` (see [arch_discovery.md](arch_discovery.md)) |
| `0x4B` | `MARCH_CFG1` | R (M/S; bare-metal) | Topology discovery: `N_ALU`, `N_LSU`, `N_MUL`, `HAS_DIV`, `N_SHIFT`, `SWAR_LANES`, `N_FPU`, `HAS_PEXT` |
| `0x4C` | `MARCH_CFG2` | R (M/S; bare-metal) | Topology discovery: `MMU_MODE`, `TLB_ENTRIES`, `ICACHE_KB`, `DCACHE_KB`, `HAS_PRIV`, `HAS_ATOMICS`, `HAS_BP`, `HAS_SMT` |
| `0x4D` | `MARCH_CFG3` | R (M/S; bare-metal) | Topology discovery: `ARCH_REV` (`0x0070`), `HART_ID` |

---

## Compact 64-Bit Bundle Format (`G_BUNDLE_W = 64`, `NUM_BUSES <= 4`)

Enabled via generic `G_BUNDLE_W => 64` (requires `NUM_BUSES <= 4`; elaboration `assert` enforces this constraint). Halves instruction memory width and PC stride (`PC_INC = 8` bytes).

### Header & Direct RF Index Group (`[63:40]`)

| Bits | Width | Field | Description |
| :---: | :---: | :--- | :--- |
| `[63:62]` | 2 | `FMT` | `00` = 2-bus + `IMM19`, `01` = 4-bus compact, `10` = 1-bus unguarded + `IMM32`, `11` = reserved |
| `[61:60]` | 2 | `LANE` | SWAR lane mode (`00`=1×, `01`=2×, `10`=4×, `11`=8×) |
| `[59:56]` | 4 | `REPEAT` | Hardware loop count (`0..15`) |
| `[55]` | 1 | `HALT` | Halt core after bundle commits |
| `[54:50]` | 5 | `RFR0` | Direct read index (`r0..r31`) |
| `[49:45]` | 5 | `RFR1` | Direct read index (`r0..r31`) |
| `[44:40]` | 5 | `RFW0` | Direct write index (`r0..r31`) |

### Payload Formats (`[39:0]`)

- **`FMT = 00` (2-Bus + `IMM19`):**
  - `BUS0 [39:29]` (`G3[39:37]`, `S3[36:34]`, `D5[33:29]`) — full 32 destinations incl. `GCU0.TRIG_CSR_RD/WR/SYS` (`27..29`)
  - `BUS1 [28:19]` (`G2[28:27]`, `S3[26:24]`, `D5[23:19]`)
  - `IMM19 [18:0]` — sign-extended to `XLEN`
- **`FMT = 01` (4-Bus Compact, `IMM = 0`):**
  - `BUS0 [39:30]`, `BUS1 [29:20]`, `BUS2 [19:10]`, `BUS3 [9:0]` — each `G2 + S3 + D5`
  - 2-bit guard `G2`: `00`=`ALWAYS`, `01`=`B0`, `10`=`NB0`, `11`=`B1`
- **`FMT = 10` (1-Bus Unguarded + `IMM32`):**
  - `BUS0 [39:32]` (`S3[39:37]`, `D5[36:32]`, `guard = ALWAYS`)
  - `IMM32 [31:0]` — sign-extended to `XLEN`

### 4-Bus Remapped Destination Slots (`NUM_BUSES < 5`)

When `NUM_BUSES < 5`, ports normally hosted on `BUS4..7` are mapped into unused `D5` slots on `BUS0..3` (zero effect on `NUM_BUSES >= 5` / 128-bit encoding):

| Bus | Code | Destination |
| :---: | :---: | :--- |
| `BUS0` | `27..29` | `GCU0.TRIG_CSR_RD`, `GCU0.TRIG_CSR_WR`, `GCU0.TRIG_SYS` (`NUM_BUSES < 7`) |
| `BUS0` | `30..31` | `GCU0.TRIG_JUMP`, `GCU0.TRIG_CALL` |
| `BUS1` | `27` | `LSU0.WDATA` |
| `BUS1` | `28..29` | `GCU0.TRIG_TBL_BASE`, `GCU0.TRIG_TBL_JUMP` |
| `BUS3` | `15..24` | `LSU0.TRIG_LD_B`, `LD_BU`, `LD_H`, `LD_HU`, `LD_W`, `ST_B`, `ST_H`, `ST_W`, `LD_D`, `ST_D` |
