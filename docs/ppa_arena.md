# Mahoraga v0.4 — 7-Workload PPA Fighting Arena & Nexys A7-100T Silicon Signoff (`docs/ppa_arena.md`)

**Contenders:** `Mahoraga v0.4` (TTA-SWAR) vs. `PicoRV32` (RV32IM) vs. `NEORV32` (RV32IM) vs. `GEMMrv32` (RV32IM + 8×8 Systolic CFS)

> **Integrity Policy:** Every cycle count, LUT/FF/LUTRAM/DSP count, $f_{\text{max}}$ (MHz), power figure, and silicon VIO measurement below comes directly from tool runs executed in this session (`ghdl 4.1.0`, `iverilog`, `riscv64-unknown-elf-gcc 15.2.0`, **Vivado 2024.2** targeting `xc7a100tcsg324-1`, and real **Nexys A7-100T** hardware via JTAG VIO).

---

## 1. Arena Rules & Core Configurations

| Core | Architecture / ISA | Exact Configuration |
| :--- | :--- | :--- |
| **`Mahoraga v0.4`** | 128-bit TTA-SWAR (`XLEN=32`, 8 buses) | `2× ALU_SWAR`, `1× SHIFT_PERM` (2-stage 3-cycle `PEXT`), `1× MUL_DIV` (shared 4-DSP multiplier + iterative radix-2 `DIV`/`REM`), `2× LSU`, `1× GCU`, `64×32` reset-free LUTRAM RF (`4R/1W`) |
| **`PicoRV32`** | RV32IM (`-march=rv32im -O2`) | `ENABLE_MUL=1`, `ENABLE_FAST_MUL=1`, `ENABLE_DIV=1`, `BARREL_SHIFTER=1`, `TWO_STAGE_SHIFT=1`, `ENABLE_REGS_DUALPORT=1` |
| **`NEORV32`** | RV32IM + `Zicntr` (`-march=rv32im -O2`) | `RISCV_ISA_M=true`, `CPU_FAST_MUL_EN=true`, `CPU_FAST_MUL_REGS=1`, `IO_CFS_EN=false` |
| **`GEMMrv32`** | RV32IM + `Zicntr` + CFS (`-march=rv32im -O2`) | Same as `NEORV32` + `IO_CFS_EN=true` (2D DMA + 8×8 INT8 systolic array at `0xFFEB0000`, `gemmrv_mult` tiling) |

---

## 2. Performance Arena (7 Families / 9 Workloads — Cycles & Wall-Clock µs @ Post-Route $f_{\text{max}}$)

Wall-clock time (µs) uses each core's Vivado 2024.2 post-route achieved $f_{\text{max}}$: `Mahoraga v0.4` = **85.22 MHz**, `PicoRV32` = **142.90 MHz**, `NEORV32` = **109.17 MHz**, `GEMMrv32` = **114.12 MHz**.

| Workload | Checksum | `Mahoraga v0.4` (cyc / µs) | `PicoRV32` (cyc / µs) | `NEORV32` (cyc / µs) | `GEMMrv32` (cyc / µs) | Cycle Speedup (`Pico` / `NEORV32` / `GEMM`) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`scalar_control`** | `0x5E26A02F` | **982** / 11.52 | 1,572 / 11.00 | 1,049 / 9.61 | 1,049 / **9.19** | **1.60×** / **1.07×** / **1.07×** |
| **`fast_math`** | `0xF87F43EC` | **5,345** / 62.72 | 7,747 / 54.21 | 6,049 / 55.41 | 6,049 / **53.01** | **1.45×** / **1.13×** / **1.13×** |
| **`bitmanip_wire`** | `0x9A3321D4` | **11,289** / **132.47** | 101,646 / 711.31 | 175,459 / 1,607.21 | 175,459 / 1,537.50 | **9.00×** / **15.54×** / **15.54×** |
| **`swar_pixel_blend`** | `0x28ECB71A` | **2,312** / **27.13** | 19,560 / 136.88 | 48,451 / 443.81 | 48,451 / 424.56 | **8.46×** / **20.96×** / **20.96×** |
| **`swar_fir16`** | `0x3B8038A1` | **1,253** / **14.70** | 2,504 / 17.52 | 3,194 / 29.26 | 3,194 / 27.99 | **2.00×** / **2.55×** / **2.55×** |
| **`crypto_chacha`** | `0x9F8E8DF5` | **762** / **8.94** | 1,902 / 13.31 | 3,742 / 34.28 | 3,742 / 32.79 | **2.50×** / **4.91×** / **4.91×** |
| **`int8_gemm8x8`** | `0x53E18282` | 7,652 / 89.79 | 28,622 / 200.29 | 20,044 / 183.60 | **5,498** / **48.18** | 3.74× / 2.62× / **0.72×** (`GEMMrv32` wins) |
| **`int8_gemm32x32`** | `0xFFC3F76F` | 205,476 / 2,411.12 | 1,407,470 / 9,849.34 | 979,300 / 8,970.41 | **94,601** / **828.96** | 6.85× / 4.77× / **0.46×** (`GEMMrv32` wins) |
| **`fp32_matmul8x8`** | `0x8FA985FD` | **101,042** / **1,185.66** | 225,277 / 1,576.47 | 322,638 / 2,955.37 | 322,638 / 2,827.18 | **2.23×** / **3.19×** / **3.19×** |

---

## 3. Real Nexys A7-100T Silicon JTAG VIO Capture (`xc7a100tcsg324-1` @ **50.00 MHz**)

All 4 cores were synthesized, placed, routed, and programmed onto real **Nexys A7-100T** silicon using a shared **50.00 MHz** hardware clock (`100 MHz` board oscillator `E3` divided by 2) and a Vivado **JTAG VIO** controller (`vio_0` driving `rst_n`, `start`, and `wsel[2:0]`, and capturing `done`, `cycle_cnt`, and `checksum_out`):

| Workload (`wsel`) | Golden Checksum | `Mahoraga v0.4` (cyc / µs) | `PicoRV32` (cyc / µs) | `NEORV32` (cyc / µs) | `GEMMrv32` (cyc / µs) |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `0`: **`scalar_control`** | `0x5E26A02F` | **992** / **19.84** (PASS) | 1,639 / 32.78 (PASS) | 2,673 / 53.46 (PASS) | 2,673 / 53.46 (PASS) |
| `1`: **`bitmanip_wire`** | `0x9A3321D4` | **11,299** / **225.98** (PASS) | 101,731 / 2,034.62 (PASS) | 177,103 / 3,542.06 (PASS) | 177,103 / 3,542.06 (PASS) |
| `2`: **`swar_pixel_blend`** | `0x28ECB71A` | **2,322** / **46.44** (PASS) | 19,653 / 393.06 (PASS) | 50,099 / 1,001.98 (PASS) | 50,099 / 1,001.98 (PASS) |
| `3`: **`int8_gemm8x8`** | `0x53E18282` | 7,662 / 153.24 (PASS) | 28,175 / 563.50 (PASS) | 21,411 / 428.22 (PASS) | **6,622** / **132.44** (PASS) |
| `4`: **`fp32_matmul8x8`** | `0x8FA985FD` | **101,052** / **2,021.04** (PASS) | 225,703 / 4,514.06 (PASS) | `DONE=0` (timeout)* | `DONE=0` (timeout)* |

*\*`Mahoraga v0.4` and `PicoRV32` passed 5/5 workloads on silicon. `NEORV32` and `GEMMrv32` passed 4/4 core workloads (`wsel=0..3`), while `wsel=4` (`fp32_matmul8x8`) timed out (`DONE=0` after >212M cycles) inside the `neorv32_top` hardware wrapper.*

---

## 4. Vivado 2024.2 Post-P&R Utilization, $f_{\text{max}}$ & Power (`xc7a100tcsg324-1`, OOC)

| Core | Slice LUTs | Logic LUTs | LUTRAM | Slice FFs | `CARRY4` | BRAM | `DSP48E1` | Achieved $f_{\text{max}}$ (WNS) | Total / Dynamic Power* |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **`Mahoraga v0.4`** (`mahoraga_core`) | **7,874** | 7,698 | **176** | **1,425** | 524 | 0 | **4** | **85.22 MHz** (`+0.050 ns` @ 11.784 ns) | 0.096 W / 0.012 W |
| *`Mahoraga v0.3` (baseline)* | *9,225* | *9,049* | *176* | *1,382* | *632* | *0* | *13* | *29.36 MHz (`+0.050 ns` @ 34.110 ns)* | *0.090 W / 0.006 W* |
| **`PicoRV32`** (`picorv32`) | **1,402** | 1,358 | 44 | **778** | 127 | 0 | 4 | **142.90 MHz** (`+0.050 ns` @ 7.048 ns) | 0.118 W / 0.034 W |
| **`NEORV32_CPU`** (`neorv32_cpu`) | 1,515 | 1,491 | 24 | 894 | 106 | 1 | 4 | **109.17 MHz** (`+0.050 ns` @ 9.210 ns) | 0.121 W / 0.037 W |
| **`GEMMrv32`** (`neorv32_top` + CFS) | 1,670 | 1,646 | 24 | 1,193 | 141 | 1 | 4 | **114.12 MHz** (`+0.050 ns` @ 8.813 ns) | 0.109 W / 0.025 W |

*\*Power is Vivado post-route vectorless default-activity estimation (Confidence Level: Medium).*

---

## 5. `Mahoraga v0.3 -> v0.4` Optimization Delta & Hierarchical Audit

Pipelining `PEXT` in `fu_shift_perm.vhd` into a 2-stage chunked 8-bit prefix-butterfly (3-cycle latency) and consolidating `MUL`/`MULH`/`MULHU`/`MULHSU`/`MAC` onto a single shared `(XLEN+1)×(XLEN+1)` multiplier in `fu_mul_div.vhd` delivered:
- **Achieved $f_{\text{max}}$:** `29.36 MHz` → **`85.22 MHz`** (**`2.90×` faster**)
- **Slice LUTs:** `9,225` → **`7,874`** (**`-14.6%`**, `-1,351` LUTs)
- **`DSP48E1`s:** `13` → **`4`** (**`-69.2%`**)
- **Critical Path:** Moved from `fu_shift_perm` (`34.040 ns`, 37 logic levels) to `gen_mul.u_mul` (`11.682 ns`, 17 logic levels)

| Instance | Module | `v0.3` LUTs / DSPs | `v0.4` LUTs / LUTRAM / FFs / DSPs |
| :--- | :--- | :---: | :---: |
| **`mahoraga_core`** | `(top)` | 9,225 / 13 | **7,874** / **176** / **1,425** / **4** |
| `gen_shift.u_shift` | `fu_shift_perm` | 2,961 / 0 | **2,076** (`-29.9%`) / 0 / 199 / 0 |
| `gen_alu[1].u_alu` | `fu_alu_swar` | 1,473 / 0 | 1,212 / 0 / 143 / 0 |
| `gen_alu[0].u_alu` | `fu_alu_swar` | 1,147 / 0 | 1,130 / 0 / 140 / 0 |
| `gen_mul.u_mul` | `fu_mul_div` | 1,100 / 13 | 994 / 0 / 317 / **4** (`-69.2%`) |
| `u_rf` | `rf_shared` | 1,035 / 0 | 982 / **176** / 25 / 0 |
| `gen_gcu.u_gcu` | `fu_gcu` | 977 / 0 | 973 / 0 / 191 / 0 |
| `gen_lsu[0].u_lsu` | `fu_lsu` | 304 / 0 | 277 / 0 / 140 / 0 |
| `gen_lsu[1].u_lsu` | `fu_lsu` | 249 / 0 | 245 / 0 / 140 / 0 |

---

## 6. Area-Delay Product (`ADP = Wall-Clock µs × Total_LUTs`, Lower Is Better)

| Workload | `Mahoraga v0.4` ADP | `PicoRV32` ADP | `NEORV32_CPU` ADP | `GEMMrv32` ADP |
| :--- | :---: | :---: | :---: | :---: |
| **`scalar_control`** | 90,733 | 15,422 | **14,559** | 15,347 |
| **`fast_math`** | 493,857 | **76,002** | 83,946 | 88,527 |
| **`bitmanip_wire`** | 1,043,060 | **997,257** | 2,434,923 | 2,567,625 |
| **`swar_pixel_blend`** | 213,620 | **191,906** | 672,372 | 709,015 |
| **`swar_fir16`** | 115,772 | **24,563** | 44,329 | 46,743 |
| **`crypto_chacha`** | 70,406 | **18,661** | 51,934 | 54,759 |
| **`int8_gemm8x8`** | 707,015 | 280,807 | 278,154 | **80,461** |
| **`int8_gemm32x32`** | 18,985,192 | 13,808,775 | 13,590,171 | **1,384,363** |
| **`fp32_matmul8x8`** | 9,335,892 | **2,210,211** | 4,477,386 | 4,721,391 |

---

## 7. 3-Tier Mahoraga Compiler Efficiency (`tcecc` OpenASIP vs. Hand-Tuned `.s`)

Compiled locally via `tcecc 2.2-pre` (`mahoraga-openasip:local`) -> `tpef_to_mahoraga.py` -> `mahoraga_asm.py`, and verified in GHDL (`--std=08`) vs. `mahoraga_sim.py` lockstep:
- **`smoke_c.c` (`fib(10)` + `sum_array`):** **13 cycles** (`0.15 µs` @ 85.22 MHz), `0x9369B4BD` — **100% GHDL Lockstep PASS**.
- **`intrinsics_c.c` (`mhg_pext`, `mhg_swar_add8_sat`, `mhg_dot8`, `mhg_clz`, `mhg_rol`):** **48 cycles** (`0.56 µs` @ 85.22 MHz), `0x651B7FA4` (matches native `gcc`) — **100% GHDL Lockstep PASS**.
- **`bench_suite.c` (60,000-cycle GHDL Lockstep PASS on `bench_plain`):**

| Workload | Golden Checksum | Plain C (`-O3`, cyc / µs) | `C + Intrinsics` (`-O3`, cyc / µs) | Hand-Tuned `.s` (cyc / µs) | Plain C / Hand-Tuned |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **`fast_math`** | `0xF87F43EC` | **PASS** (819* / 9.61) | **PASS** (842* / 9.88) | 5,345 / 62.72 | *Clang `-O3` folded* |
| **`swar_pixel_blend`** | `0x28ECB71A` | **PASS** (49,555 / 581.50) | Lowering fail (`0x0B3C6C0B`) | **2,312** / **27.13** | **21.43×** |
| **`swar_fir16`** | `0x3B8038A1` | **PASS** (50,381* / 591.19) | **PASS** (2,005* / 23.53) | 1,253 / 14.70 | *Clang `-O3` folded* |
| **`crypto_chacha`** | `0x9F8E8DF5` | **PASS** (50,379* / 591.16) | **PASS** (2,003* / 23.49) | 762 / 8.94 | *Clang `-O3` folded* |
| **`scalar_control`** | `0x5E26A02F` | Lowering fail (`0xFDE473B1`) | Lowering fail (`0x7A17E534`) | **982** / **11.52** | — |
| **`bitmanip_wire`** | `0x9A3321D4` | Lowering fail (`0xE6D6C57E`) | Lowering fail (`0x28E9DCBA`) | **11,289** / **132.47** | — |
| **`int8_gemm8x8`** | `0x53E18282` | Timeout (>1.5M cyc) | Timeout (>3.0M cyc) | **7,652** / **89.79** | — |
| **`int8_gemm32x32`** | `0xFFC3F76F` | Timeout (>1.5M cyc) | Timeout (>3.0M cyc) | **205,476** / **2,411.12** | — |
| **`fp32_matmul8x8`** | `0x8FA985FD` | Timeout (>1.5M cyc) | Timeout (>3.0M cyc) | **101,042** / **1,185.66** | — |

*\*Cumulative cycle timestamp in monolithic `bench_suite.c`; Clang `-O3` constant-folded these deterministic kernels at compile time. Remaining workloads hit a `BOOL_RF` multi-cycle split/guard-hazard limitation in `tpef_to_mahoraga.py` when `tcecc` schedules complex unrolled conditional branches.*

---

## 8. Candid Takeaways
1. **Wall-Clock Reality at `85.22 MHz`:** `Mahoraga v0.4` now beats **all 3 RV32IM contenders in wall-clock µs** on **`bitmanip_wire` (`5.37×` vs. PicoRV32, `12.13×` vs. NEORV32)**, **`swar_pixel_blend` (`5.05×` vs. PicoRV32, `16.36×` vs. NEORV32)**, **`swar_fir16` (`1.19×–1.99×`)**, **`crypto_chacha` (`1.49×–3.83×`)**, and **`fp32_matmul8x8` (`1.33×–2.49×`)**, while `GEMMrv32`'s dedicated 8×8 systolic CFS retains the crown on dense `int8_gemm` (`2.91×` at `32×32`).
2. **Silicon Validation:** On real Nexys A7-100T silicon @ 50.00 MHz, `Mahoraga v0.4` passed 5/5 workloads (`992` to `101,052` cycles) with exact golden checksums and **0** timing violations (`WNS = +0.280 ns`).
3. **RV32IM Software Emulator (`sw/emulators/rv32i_emu.s`):** Runs GCC `-O2` `scalar_control` to exact `0x5E26A02F` in **23,944 host cycles** (**65.60 HCPI**).
