# Performance, Utilization & FPGA Implementation Evaluation (`docs/benchmarks.md`)

**Evaluated Core:** `Mahoraga` (TTA-SWAR) alongside Reference Baselines: `PicoRV32` (RV32IM), `NEORV32` (RV32IM), and `GEMMrv32` (RV32IM + 8×8 Systolic CFS)

> **Integrity Policy:** Every cycle count, LUT/FF/LUTRAM/DSP count, $f_{\text{max}}$ (MHz), power figure, and hardware VIO measurement below comes directly from tool runs executed in this repository (`ghdl 4.1.0`, `iverilog`, `riscv64-unknown-elf-gcc 15.2.0`, **Vivado 2024.1 / 2024.2** targeting `xc7a100tcsg324-1`, and **Nexys A7-100T** hardware via JTAG VIO).
>
> **Note on `v0.5.1` Stall-Fix OOC Status:** The `v0.5.1` Vivado 2024.1 OOC numbers (`8,012` LUTs, `102.50 MHz`, `WNS = +0.120 ns`) and hardware captures in Section 10 were captured **prior** to the `v0.5.1` `stall_i` pipeline-gating and `gcu_redirect` overlap fix (`rtl/core/`). Remote Vivado OOC re-synthesis on `xc7a100tcsg324-1` is pending environment availability and will update Section 10 once executed.

---

## 1. Evaluation Methodology & Reference Baseline Configurations

| Core | Architecture / ISA | Exact Configuration |
| :--- | :--- | :--- |
| **`Mahoraga v0.4`** | 128-bit TTA-SWAR (`XLEN=32`, 8 buses) | `2× ALU_SWAR`, `1× SHIFT_PERM` (2-stage 3-cycle `PEXT`), `1× MUL_DIV` (shared 4-DSP multiplier + iterative radix-2 `DIV`/`REM`), `2× LSU`, `1× GCU`, `64×32` reset-free LUTRAM RF (`4R/1W`) |
| **`PicoRV32`** | RV32IM (`-march=rv32im -O2`) | `ENABLE_MUL=1`, `ENABLE_FAST_MUL=1`, `ENABLE_DIV=1`, `BARREL_SHIFTER=1`, `TWO_STAGE_SHIFT=1`, `ENABLE_REGS_DUALPORT=1` |
| **`NEORV32`** | RV32IM + `Zicntr` (`-march=rv32im -O2`) | `RISCV_ISA_M=true`, `CPU_FAST_MUL_EN=true`, `CPU_FAST_MUL_REGS=1`, `IO_CFS_EN=false` |
| **`GEMMrv32`** | RV32IM + `Zicntr` + CFS (`-march=rv32im -O2`) | Same as `NEORV32` + `IO_CFS_EN=true` (2D DMA + 8×8 INT8 systolic array at `0xFFEB0000`, `gemmrv_mult` tiling) |

---

## 2. MCU-Class Baseline Comparison (7 Families / 9 Workloads — Cycles & Wall-Clock µs @ Post-Route $f_{\text{max}}$)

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

## 7. 3-Tier Mahoraga Compiler Efficiency (`Mahoraga v0.5`, `tcecc` OpenASIP vs. Hand-Tuned `.s`)

Compiled locally via `tcecc 2.2-pre --little-endian` (`mahoraga-openasip:local`) -> `tpef_to_mahoraga.py` -> `mahoraga_asm.py`, with `ttasim` (`mahoraga_osal.cc` behavioral OSAL) and `mahoraga_sim.py` both achieving **9/9 bit-exact golden checksums** in both **Plain C (`-O3`)** and **C + Intrinsics (`-O3 -D__MAHORAGA__=1`)** on `Mahoraga v0.5` (`95.18 MHz` OOC):
- **`smoke_c.c` (`fib(10)` + `sum_array`):** **14 cycles** (`0.15 µs` @ 95.18 MHz), `0x9369B4BD` — **100% GHDL Lockstep PASS**.
- **`intrinsics_c.c` (`mhg_pext`, `mhg_swar_add8_sat`, `mhg_dot8`, `mhg_clz`, `mhg_rol`):** **48 cycles** (`0.50 µs` @ 95.18 MHz), `0x651B7FA4` (matches native `gcc`) — **100% GHDL Lockstep PASS**.
- **Per-Kernel Isolated `bench_suite.c` (`-DKERNEL_ID=0..8`, unfolded via `volatile uint32_t g_zero`):**

| Workload | Golden Checksum | `ttasim` Plain C (cyc) | Plain C Lowered (cyc / µs) | `ttasim` Intrinsics (cyc) | `C + Intrinsics` Lowered (cyc / µs) | Hand-Tuned `.s` (cyc / µs) | `v0.5` Bloat (Plain / Intr) | GHDL Lockstep (`v0.5`) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **`scalar_control`** | `0x5E26A02F` | 649 | **977** / 10.26 | 649 | **977** / 10.26 | **983** / 10.33 | **1.51×** / **1.51×** | **PASS (both)** |
| **`fast_math`** | `0xF87F43EC` | 3,212 | **4,576** / 48.08 | 3,212 | **4,576** / 48.08 | **5,441** / 57.17 | **1.42×** / **1.42×** | **PASS (both)** |
| **`bitmanip_wire`** | `0x9A3321D4` | 28,066 | **48,122** / 505.59 | 1,889 | **5,298** / 55.66 | **11,418** / 119.96 | **1.71×** / **2.80×** | **PASS (5,298 intr)** |
| **`swar_pixel_blend`** | `0x28ECB71A` | 3,862 | **11,626** / 122.15 | 918 | **1,383** / 14.53 | **2,504** / 26.31 | **3.01×** / **1.51×** | **PASS (both)** |
| **`swar_fir16`** | `0x3B8038A1` | 662 | **966** / 10.15 | 694 | **1,030** / 10.82 | **1,413** / 14.85 | **1.46×** / **1.48×** | **PASS (both)** |
| **`crypto_chacha`** | `0x9F8E8DF5` | 771 | **891** / 9.36 | 533 | **653** / 6.86 | **763** / 8.02 | **1.16×** / **1.23×** | **PASS (both)** |
| **`int8_gemm8x8`** | `0x53E18282` | 6,499 | **12,364** / 129.90 | 3,045 | **6,856** / 72.03 | **7,908** / 83.08 | **1.90×** / **2.25×** | **PASS (both)** |
| **`int8_gemm32x32`** | `0xFFC3F76F` | 323,131 | **587,692** / 6,174.53 | 101,949 | **229,264** / 2,408.74 | **208,548** / 2,191.09 | **1.82×** / **2.25×** | Sim (`mahoraga_sim`) |
| **`fp32_matmul8x8`** | `0x8FA985FD` | 78,963 | **134,435** / 1,412.43 | 71,994 | **129,463** / 1,360.19 | **102,642** / 1,078.40 | **1.70×** / **1.80×** | Sim (`mahoraga_sim`) |

- **`v0.4 -> v0.5` Compiler & Silicon Improvements:**
  - **Bundle Breakdown (`swar_pixel_blend` Plain C, 87 `.tpef` cycles):** **221** bundles (`18` `NOP`s, `2.54×` static bundle ratio) — zero `ALU1` guard bubbles (`B0`/`NB0`/`B1`/`NB1` native) and zero `r59` `.gt`/`.gtu` swap shadows (`CMP_GTS`/`CMP_GTU` native).
  - **Compiled-C Speedups (`v0.4 -> v0.5` cycles):** `scalar_control` **-36.1%** (`1,529 -> 977`), `swar_fir16` **-29.1%** (`1,363 -> 966`), `int8_gemm8x8` intr **-32.0%** (`10,081 -> 6,856`), `int8_gemm32x32` intr **-32.7%** (`340,441 -> 229,264`), `fp32_matmul8x8` intr **-35.7%** (`201,351 -> 129,463`).
  - **VHDL-to-ADF Sync (`idf_compiler_maker.py`):** All 13 top-level parameters are dynamically parsed from `rtl/core/mahoraga_pkg.vhd`, exposing both `ALU0`+`ALU1`, split `RF_A` (`r0..27`) + `RF_B` (`r32..51`), native `BOOL_RF`, and 3-cycle `MUL`/`MAC`/`DOT8`. `C + Intrinsics` now **beats** the hand-tuned `.s` baselines on **7/9** workloads (`scalar_control`, `fast_math`, `bitmanip_wire`, `swar_pixel_blend`, `swar_fir16`, `crypto_chacha`, `int8_gemm8x8`)!

---

## 8. Candid Takeaways
1. **Wall-Clock Reality at `85.22 MHz`:** `Mahoraga v0.4` now beats **all 3 RV32IM contenders in wall-clock µs** on **`bitmanip_wire` (`5.37×` vs. PicoRV32, `12.13×` vs. NEORV32)**, **`swar_pixel_blend` (`5.05×` vs. PicoRV32, `16.36×` vs. NEORV32)**, **`swar_fir16` (`1.19×–1.99×`)**, **`crypto_chacha` (`1.49×–3.83×`)**, and **`fp32_matmul8x8` (`1.33×–2.49×`)**, while `GEMMrv32`'s dedicated 8×8 systolic CFS retains the crown on dense `int8_gemm` (`2.91×` at `32×32`).
2. **Silicon Validation:** On real Nexys A7-100T silicon @ 50.00 MHz, `Mahoraga v0.4` passed 5/5 workloads (`992` to `101,052` cycles) with exact golden checksums and **0** timing violations (`WNS = +0.280 ns`).
3. **RV32IM Software Emulator (`sw/emulators/rv32i_emu.s`):** Runs GCC `-O2` `scalar_control` to exact `0x5E26A02F` in **23,944 host cycles** (**65.60 HCPI**).

---

## 9. Application-Class Reference Baselines (`Mahoraga v0.5` vs. `VexRiscv`, `CV32A6`, `NaxRiscv`)

To evaluate how `Mahoraga v0.5` (`7,794 LUTs`, `95.18 MHz`) compares against **32-bit (`XLEN=32`) Linux-capable RISC-V reference baselines**, we benchmarked it using the exact same `bench_suite.c` (`-O3`, `riscv64-unknown-elf-gcc 15.2.0`) in Verilator (`5.020`) and **Vivado 2024.1** OOC P&R on `xc7a100tcsg324-1`:

- **`VexRiscv` (`GenFull`):** 5-stage in-order `RV32IM` (`-march=rv32im -O3`), 4KB 1-way I$ + 4KB 1-way D$, SV32 MMU (4-entry ITLB + 6-entry DTLB), `DYNAMIC` BPU, HW `MUL/DIV`.
- **`CV32A6` (`fpga_linux_cv32a6`):** 6-stage in-order `RV32IMAC` (`-march=rv32imac -O3`), 16KB 4-way HPICache + 32KB 8-way HPDcache (backed by Xilinx `XPM_MEMORY` BRAMs via `tc_sram_xilinx.sv`; note behavioral 2D-packed `hpdcache` SRAM arrays overflowed Artix-7 at `191,058` LUTs / `480,570` FFs before XPM mapping), SV32 MMU (64-entry shared TLB), BHT/BTB.
- **`NaxRiscv` (`RV32IMA` OoO):** 2-wide superscalar Out-of-Order `RV32IMA` (`-march=rv32ima -O3`), 64-entry ROB, physical RF, LQ/SQ (`16/16`), I$/D$ + SV32 MMU.

### Table A — Silicon Footprint, $f_{\text{max}}$ & "Linux-Tax" (`xc7a100tcsg324-1`, Vivado 2024.1 OOC)

| Core | Vivado | Slice LUTs | Logic LUTs | LUTRAM / SRL | Slice FFs | `CARRY4` | BRAM (`36/18`) | `DSP48E1` | Achieved $f_{\text{max}}$ (WNS) | Total / Dynamic Power* | Linux-Tax (MMU + Cache Controller) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **`Mahoraga v0.5`** | 2024.1 | **7,794** | 7,706 | **88** / 0 | 1,520 | 548 | 0 | 4 | **95.18 MHz** (`+0.020 ns`) | 0.102 W / 0.018 W | **0 LUTs** (bare core; `u_rf` 413 LUTs / 88 LUTRAM; critical path `gen_alu[0]/f_any` 10.453 ns, 17 lvls) |
| *`Mahoraga v0.4` (prior)* | *2024.2* | *7,874* | *7,698* | *176 / 0* | *1,425* | *524* | *0* | *4* | *85.22 MHz (`+0.050 ns`)* | *0.096 W / 0.012 W* | *`u_rf` 982 LUTs / 176 LUTRAM; critical path `gen_mul` 11.682 ns* |
| **`VexRiscv` (`GenFull`)** | 2024.1 | **1,859** | 1,859 | 0 / 0 | 1,496 | 105 | 5.5 (`1/9`) | 4 | **115.64 MHz** (`+0.048 ns`) | 0.132 W / 0.048 W | **1,485 LUTs** (`IBus` 699 + `DBus` 786); core = 388 LUTs |
| **`CV32A6` (`fpga_linux_cv32a6`)** | 2024.1 | **18,878** | 18,732 | 146 / 0 | 9,461 | 829 | 40 (`40/0`) | 4 | **38.22 MHz** (`+0.501 ns`) | 0.119 W / 0.033 W | **5,026 LUTs** (`hpdcache` 3,741 + `hpicache` 1,213 + arb 71) + 4 BRAMs TLB |
| **`NaxRiscv` (`RV32IMA` OoO)** | 2024.1 | **13,002** | 9,779 | 3,198 / 25 | 7,995 | 392 | 24 (`7/34`) | 4 | **99.77 MHz** (`+0.217 ns`) | 0.390 W / 0.303 W | **2,424 LUTs** (`DataCache`) + 313 LUTs LQ/SQ + OoO rename/IQ/RF (`~4,005` LUTs) |

*\*Vectorless default-activity estimation (`report_power`). `Mahoraga v0.5` hierarchical breakdown: `u_shift` 2,086, `u_alu[1]` 1,306, `u_alu[0]` 1,283, `u_gcu` 1,235, `u_mul` 939 (419 FF, 4 DSP), `u_rf` 413 (88 LUTRAM, `-57.9%` LUTs / `-50%` LUTRAM vs. `v0.4`), `u_lsu[0]` 386, `u_lsu[1]` 164.*

### Table B — 9-Workload Cycles & Wall-Clock µs (`Cycles / Achieved_fmax`)

Rival cores ran both **Cold-Start (`pass=0`)** and **Warm-Cache (`pass=1`)** in Verilator with **9/9 exact golden checksums**; wall-clock µs below uses **Warm-Cache** cycles for cached rivals (with Cold-Start noted in parentheses) vs. Mahoraga's 1-cycle BRAM (`95.18 MHz`):

| Workload | `Mahoraga v0.5` Plain C (`-O3`) | `Mahoraga v0.5` C + Intr (`-O3`) | `Mahoraga v0.5` Hand `.s` | `VexRiscv` Warm (Cold) | `CV32A6` Warm (Cold) | `NaxRiscv` Warm (Cold) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`scalar_control`** | 977 / 10.26 µs | 977 / 10.26 µs | 983 / 10.33 µs | 413 (560) / 3.57 µs | 420 (540) / 10.99 µs | **244** (450) / **2.45 µs** |
| **`fast_math`** | 4,576 / 48.08 µs | 4,576 / 48.08 µs | 5,441 / 57.17 µs | 3,109 (3,231) / **26.89 µs** | 2,360 (2,452) / 61.75 µs | 2,820 (3,303) / 28.27 µs |
| **`bitmanip_wire`** | 48,122 / 505.59 µs | **5,298 / 55.66 µs** | 11,418 / 119.96 µs | 28,823 (29,049) / 249.25 µs | 30,816 (30,979) / 806.28 µs | 20,621 (22,981) / 206.69 µs |
| **`swar_pixel_blend`** | 11,626 / 122.15 µs | **1,383 / 14.53 µs** | 2,504 / 26.31 µs | 3,863 (4,047) / 33.41 µs | 3,362 (3,520) / 87.96 µs | 2,059 (2,995) / 20.64 µs |
| **`swar_fir16`** | 966 / 10.15 µs | 1,030 / 10.82 µs | 1,413 / 14.85 µs | 702 (798) / 6.07 µs | 614 (700) / 16.06 µs | **456** (516) / **4.57 µs** |
| **`crypto_chacha`** | 891 / 9.36 µs | 653 / 6.86 µs | 763 / 8.02 µs | 580 (679) / 5.02 µs | 489 (582) / 12.79 µs | **424** (502) / **4.25 µs** |
| **`int8_gemm8x8`** | 12,364 / 129.90 µs | 6,856 / 72.03 µs | 7,908 / 83.08 µs | 7,654 (8,192) / 66.19 µs | 6,696 (7,155) / 175.20 µs | **3,719** (4,441) / **37.28 µs** |
| **`int8_gemm32x32`** | 587,692 / 6,174.53 µs | 229,264 / 2,408.74 µs | 208,548 / 2,191.09 µs | 366,022 (366,430) / 3,165.19 µs | 299,206 (301,164) / 7,828.52 µs | **163,150** (163,964) / **1,635.26 µs** |
| **`fp32_matmul8x8`** | 134,435 / 1,412.43 µs | 129,463 / 1,360.19 µs | 102,642 / 1,078.40 µs | 71,936 (72,548) / 622.07 µs | 67,021 (67,564) / 1,753.56 µs | **39,820** (42,326) / **399.12 µs** |

### Table C — Area-Delay Product (`ADP = Wall-Clock µs × Total_LUTs`, Lower Is Better)

| Workload | `Mahoraga v0.5` Plain C | `Mahoraga v0.5` C + Intr | `Mahoraga v0.5` Hand `.s` | `VexRiscv` (`1,859` LUTs) | `CV32A6` (`18,878` LUTs) | `NaxRiscv` (`13,002` LUTs) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`scalar_control`** | 80,004 | 80,004 | 80,495 | **6,639** | 207,451 | 31,798 |
| **`fast_math`** | 374,715 | 374,715 | 445,547 | **49,980** | 1,165,675 | 367,502 |
| **`bitmanip_wire`** | 3,940,564 | **433,837** | 934,985 | 463,351 | 15,220,943 | 2,687,323 |
| **`swar_pixel_blend`** | 952,018 | 113,250 | 205,045 | **62,101** | 1,660,592 | 268,328 |
| **`swar_fir16`** | 79,103 | 84,344 | 115,706 | **11,285** | 303,273 | 59,426 |
| **`crypto_chacha`** | 72,961 | 53,472 | 62,480 | **9,324** | 241,532 | **55,256** |
| **`int8_gemm8x8`** | 1,012,450 | 561,417 | 647,562 | **123,044** | 3,307,354 | 484,659 |
| **`int8_gemm32x32`** | 48,124,306 | 18,773,730 | 17,077,360 | **5,884,079** | 147,786,784 | 21,261,665 |
| **`fp32_matmul8x8`** | 11,008,472 | 10,601,330 | 8,405,040 | **1,156,425** | 33,103,674 | 5,189,332 |

### Candid Engineering Verdict
- **Not a Linux-Class Scalar General-Purpose Contender Yet:** On scalar C (`-O3`), `VexRiscv GenFull` (**1,859 LUTs @ 115.64 MHz** including SV32 MMU + 4KB I$/D$) is **4.19× smaller** and **2.2×–2.9× faster** in wall-clock µs than `Mahoraga v0.5` (`7,794 LUTs @ 95.18 MHz`, bare core), winning ADP on 7/9 workloads; `NaxRiscv` (`13,002 LUTs @ 99.77 MHz` OoO) is fastest in wall-clock µs on 7/9 workloads.
- **Beats `CV32A6` on All 9 Workloads & Beats `NaxRiscv` OoO on Domain Primitives:** `Mahoraga v0.5` (`C + Intrinsics`) now beats **`CV32A6` (`18,878` LUTs @ 38.22 MHz)** in **both** wall-clock µs and ADP on **9/9 workloads**, beats **`NaxRiscv` OoO** in wall-clock latency on **`bitmanip_wire` (`3.71×` faster, #1 lowest ADP overall)** and **`swar_pixel_blend` (`1.42×` faster)**, beats **`VexRiscv`** on **`int8_gemm32x32` (`2,408.74 µs` vs. `3,165.19 µs`)**, and beats `NaxRiscv` ADP on `crypto_chacha`, `bitmanip_wire`, `swar_pixel_blend`, and `int8_gemm32x32`!
- **Path to `v1+` Linux-Class:** Closing the remaining gap requires: (1) adding SV32 MMU + I$/D$ (`~1.5k–5k` LUTs), (2) splitting `fu_alu_swar` saturation/flag reduction (`10.453 ns`, 17 levels) to reach `120+ MHz`, and (3) trimming `tpef_to_mahoraga.py` remaining `1.16×–3.01×` lowering expansion on loop-heavy code.

---

## 10. `Mahoraga v0.5.1` (`102.50 MHz` Pre-Stall-Fix OOC) — Protocol Adaptation & RV32I Emulation

Breaking the `gen_alu[0]/f_any` 17-level reduction path in `fu_alu_swar.vhd` pushed `Mahoraga v0.5.1` past the 100 MHz barrier on `xc7a100tcsg324-1` (**Vivado 2024.1 OOC**, captured **prior** to the `stall_i` + `gcu_redirect` hardening fix):
- **Achieved $f_{\text{max}}$:** **`102.50 MHz`** (`target = 101.25 MHz`, `WNS = +0.120 ns`) — critical path moved to `rep_act_reg_reg_rep/C -> u_rf/gen_write_b.rf_bank_b_reg_r1_0_31_0_5/RAMA_D1/I` (`9.415 ns`, **8 logic levels**).
- **Utilization & Power:** **8,012 Slice LUTs** (`7,924` logic, **88 LUTRAMs**), **1,554 Slice FFs**, **4 `DSP48E1`**, **0 BRAM**, **0.103 W** total (`0.019 W` dynamic, `0.084 W` static).
- **Hierarchical LUTs:** `u_shift` `2,105`, `u_alu[1]` `1,434`, `u_alu[0]` `1,324`, `u_gcu` `1,095`, `u_mul` `952`, `u_rf` `612` (`88` LUTRAM), `u_lsu[0]` `326`, `u_lsu[1]` `184`.

### 10.1 Bus & FU Utilization Heatmap (`mahoraga_sim.py --profile`)

| Workload (Native `.s`) | Cycles | `B0` | `B1` | `B2` | `B3` | `B4` | `B5` | `B6` | `B7` | Avg Bus/Cyc | `ALU0` / `ALU1` | `SHIFT` | `MUL` | `LSU0` / `LSU1` | `GCU` | `RFW0` / `RFW1` | `BOOL` | `RF_IND` Hits |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **`bench_scalar_control`** | 983 | 42.2% | 9.9% | 3.6% | 0.2% | 0.0% | 0.0% | 5.8% | 0.0% | 0.62/8 | 10.0% / 6.0% | 3.4% | 0.1% | 0.0% / 0.0% | 5.8% | 17.0% / 0.0% | 0.0% | 925 |
| **`bench_fast_math`** | 5,441 | 25.3% | 23.8% | 8.5% | 4.7% | 0.0% | 0.0% | 4.7% | 0.0% | 0.67/8 | 13.5% / 1.7% | 5.6% | 2.4% | 0.0% / 0.0% | 4.7% | 15.9% / 0.0% | 0.0% | 5,184 |
| **`bench_bitmanip_wire`** | 11,418 | 36.1% | 11.2% | 11.8% | 2.3% | 0.0% | 0.0% | 9.0% | 0.0% | 0.70/8 | 10.2% / 5.0% | 5.6% | 1.1% | 0.0% / 0.0% | 9.0% | 17.5% / 0.0% | 0.0% | 10,394 |
| **`bench_swar_pixel_blend`** | 2,504 | 36.1% | 7.7% | 12.8% | 15.3% | 0.0% | 0.0% | 2.5% | 0.0% | 0.74/8 | 12.8% / 5.1% | 2.6% | 7.7% | 0.0% / 0.0% | 2.5% | 15.6% / 0.0% | 0.0% | 2,440 |
| **`bench_swar_fir16`** | 1,413 | 32.0% | 13.6% | 15.9% | 22.6% | 0.0% | 0.0% | 2.2% | 0.0% | 0.86/8 | 13.6% / 6.8% | 2.3% | 11.3% | 0.0% / 0.0% | 2.2% | 16.1% / 0.0% | 0.0% | 1,381 |
| **`bench_crypto_chacha`** | 763 | 40.9% | 47.6% | 11.0% | 0.3% | 0.0% | 0.0% | 2.5% | 0.0% | 1.02/8 | 24.0% / 2.8% | 10.6% | 0.1% | 0.0% / 0.0% | 2.5% | 24.8% / 0.0% | 0.0% | 743 |
| **`bench_int8_gemm8x8`** | 7,908 | 35.5% | 11.9% | 9.1% | 8.1% | 0.5% | 2.0% | 2.4% | 0.2% | 0.70/8 | 15.9% / 0.8% | 4.2% | 4.0% | 0.4% / 1.8% | 2.4% | 13.4% / 0.0% | 0.0% | 7,717 |
| **`bench_int8_gemm32x32`** | 208,548 | 42.6% | 23.8% | 9.1% | 10.8% | 4.1% | 4.2% | 4.8% | 0.1% | 0.99/8 | 13.6% / 8.5% | 2.6% | 5.4% | 4.1% / 4.1% | 4.8% | 18.2% / 0.0% | 0.0% | 198,565 |
| **`bench_fp32_matmul8x8`** | 102,642 | 37.4% | 39.5% | 10.2% | 3.1% | 1.0% | 0.5% | 4.0% | 0.0% | 0.96/8 | 19.8% / 4.3% | 8.6% | 1.6% | 0.5% / 0.5% | 4.0% | 21.1% / 0.0% | 0.0% | 98,560 |
| **`adapt_proto_can_codec`** | 122,729 | 44.8% | 37.6% | 14.0% | 0.0% | 0.0% | 0.0% | 3.3% | 0.1% | 1.00/8 | 15.0% / 10.1% | 7.8% | 0.0% | 0.0% / 0.0% | 3.3% | 17.3% / 0.9% | 9.0% | 0 |
| **`adapt_proto_manchester_hdlc`** | 33,375 | 55.2% | 46.4% | 22.0% | 2.0% | 0.9% | 0.2% | 3.4% | 1.6% | 1.32/8 | 18.6% / 17.8% | 8.5% | 0.1% | 0.6% / 0.1% | 3.4% | 23.4% / 0.1% | 13.1% | 0 |
| **`adapt_proto_quad_wire_uart_spi`** | 3,696 | 39.7% | 54.5% | 41.6% | 3.5% | 6.5% | 6.9% | 0.8% | 0.5% | **1.54/8** | 14.7% / 16.0% | **25.1%** | 1.7% | 3.9% / 3.5% | 0.8% | 22.1% / 0.7% | 0.9% | 0 |
| **`adapt_rv32i_emu`** | 62,881 | 33.9% | 29.6% | 18.3% | 0.4% | 4.3% | 0.1% | 19.9% | 6.5% | 1.13/8 | 11.6% / 5.8% | 12.4% | 0.0% | 3.6% / 0.0% | **19.9%** | 3.8% / **19.1%** | 0.0% | **3,473** |

- **`0%` Unused ("Dead") Opcodes Across All 13 Native Kernels:** `SHUFFLE`, `ZIP`, `UNZIP`, `FIRST_MATCH`, `BSWAP`, `POPCNT`, `BINS`, `ROR`, `MIN`, `MAX`, `SUB_SAT`, `SELECT_MASK`, `CSR_RD`/`CSR_WR` (outside setup), and `REPEAT` (used only in `bench_fast_math`, `1,024` iterations). `LSU1` (`BUS5`) and `BUS7` sit near `0%` on register-resident kernels (`0.0%–6.9%`). (Note: `RF_IND` Hits above reflect the fixed `sim/golden/mahoraga_sim.py` indirect-flag counter; `RF_IND=0` on `bench_scalar_control` and `3,473` on `adapt_rv32i_emu`.)

### 10.2 Protocol Adaptation & RV32I Emulation (`adapt_suite.c -O3` vs. Native `.s`)

All 7 evaluated configurations hit exact golden checksums (`0x1D23AD72`, `0xDEA6A4D1`, `0x4C99E9B5`, `0xFB03B709`; `guest_insns = 1,835`). Compiled-C Mahoraga runs via `tcecc -> tpef_to_mahoraga.py` (`a0_plain`/`a1_plain`/`a2_plain`/`a2_intr` GHDL lockstep PASS; `a1_intr` and `a3_plain` halted with mismatched checksums and are excluded from performance claims).

| Core (LUTs / $f_{\text{max}}$) | `proto_can_codec` (cyc / µs / ADP) | `proto_manchester_hdlc` (cyc / µs / ADP) | `proto_quad_wire_uart_spi` (cyc / µs / ADP) | `emu_rv32i_guest` (cyc / µs / ADP) | `CPI_emu` |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **`Mahoraga v0.5.1` Native `.s`** (`8,012` / `102.50 MHz`) | 122,729 / 1,197.36 / 9.59M | 33,375 / 325.61 / 2.61M | **3,696** / **36.06** / 0.29M | 62,881 / 613.47 / 4.91M | 34.27 |
| **`Mahoraga v0.6` Cached `.s`** (`8,297` / `54.17 MHz`, `G_ALU_LATENCY=1`) | — | — | — | **29,746** / **549.12** / **4.56M** | **16.21** |
| **`Mahoraga v0.5.1` Plain C `-O3`** | **89,589** / 874.04 / 7.00M | 59,259 / 578.14 / 4.63M | 14,976 / 146.11 / 1.17M | *halted `0xBCA35535`* | — |
| **`Mahoraga v0.5.1` C + Intr `-O3`** | **89,589** / 874.04 / 7.00M | *halted `0xB6778D3B`* | 11,792 / 115.04 / 0.92M | — | — |
| **`PicoRV32`** (`1,402` / `142.90 MHz`) | 172,456 / 1,206.83 / **1.69M** | 98,459 / 689.01 / **0.97M** | 17,507 / 122.51 / **0.17M** | 375,342 / 2,626.61 / **3.68M** | 204.55 |
| **`NEORV32`** (`1,515` / `109.17 MHz`) | 209,369 / 1,917.83 / 2.91M | 127,175 / 1,164.93 / 1.76M | 23,436 / 214.67 / 0.33M | 453,243 / 4,151.72 / 6.29M | 247.00 |
| **`GEMMrv32`** (`1,670` / `114.12 MHz`) | 209,369 / 1,834.64 / 3.06M | 127,175 / 1,114.40 / 1.86M | 23,436 / 205.36 / 0.34M | 453,243 / 3,971.63 / 6.63M | 247.00 |
| **`VexRiscv GenFull`** (`1,859` / `115.64 MHz`, warm/cold) | 50,344 (51,288) / 435.35 / **0.81M** | 29,660 (30,307) / 256.49 / **0.48M** | 4,489 (5,013) / 38.82 / **0.07M** | 125,256 (125,869) / 1,083.15 / **2.01M** | 68.26 |
| **`CV32A6`** (`18,878` / `38.22 MHz`, warm/cold) | 44,468 (45,278) / 1,163.47 / 21.96M | 26,989 (27,602) / 706.15 / 13.33M | 4,384 (4,911) / 114.70 / 2.17M | 106,269 (106,881) / 2,780.46 / 52.49M | 57.91 |
| **`NaxRiscv OoO`** (`13,002` / `99.77 MHz`, warm/cold) | **31,133** (35,545) / **312.05** / 4.06M | **19,065** (21,430) / **191.09** / 2.48M | **2,358** (2,598) / **23.63** / 0.31M | 67,081 (68,861) / 672.36 / 8.74M | 36.56 |

- **Emulation Highlight:** Using `PEXT` bitfield extraction, `RF_INDIRECT_EN` (mapping guest `x0..x31` directly onto hardware `RF_A[0..31]`), and `GCU.TBL_JUMP` for both opcode and `funct3` dispatch, `Mahoraga v0.5.1` (`adapt_rv32i_emu.s`) achieves **`CPI_emu = 34.27`** (`62,881` cyc / `613.47 µs` @ `102.50 MHz`). Upgrading to the direct-threaded **decoded-block cache** (`sw/benchmarks/adapt_rv32ima_cached.s`, `G_ALU_LATENCY=1`, `LSU0+LSU1` parallel slot prefetch, RV32IMA+Zicsr hooks) cuts host cycles **`2.11×`** to **`29,746` cyc (`CPI_emu = 16.21`, `dmem[0] = 0xFB03B709`)** — **`549.12 µs` / `4.56M` ADP** @ `54.17 MHz` (`tierC` OOC), passing 100% GHDL (`--std=08 -frelaxed`) lockstep and `G_STALL_STRESS=true` (`62,635` cyc, `25,521 VAL=1` bundles identical) — **beating `NaxRiscv OoO` (`36.56` / `672.36 µs` / `8.74M` ADP), `CV32A6` (`57.91`), `VexRiscv` (`68.26`), `PicoRV32` (`204.55`), `NEORV32` (`247.00`), and `GEMMrv32` (`247.00`).**

### 10.3 Live Nexys A7-100T Adaptation Silicon Verification (`xc7a100tcsg324-1` @ **50.00 MHz**, **12/12 PASS**)

Built with the two-process TDP BRAM `mem_dmem_tdp.vhd` (`u_dmem` = `2 RAMB36`, `0` LUTs) and `u_imem` (`Block RAM`), plus fixed `neorv32_crt0.S` (`sp = 0x80003FF0`): `mahoraga_v051_adapt` (`WNS = +4.387 ns`), `picorv32_adapt` (`WNS = +5.561 ns`), `neorv32_adapt` (`WNS = +8.027 ns`).

| Workload (`wsel`) | Golden Checksum | `Mahoraga v0.5.1` (cyc / µs / Status) | `PicoRV32` (cyc / µs / Status) | `NEORV32` (cyc / µs / Status) |
| :--- | :---: | :---: | :---: | :---: |
| `0`: **`proto_can_codec`** | `0x1D23AD72` | **122,742** / 2,454.84 (**PASS, 1:1 sim**) | 172,530 / 3,450.60 (**PASS**) | 209,487 / 4,189.74 (**PASS**) |
| `1`: **`proto_manchester_hdlc`** | `0xDEA6A4D1` | **33,388** / 667.76 (**PASS, 1:1 sim**) | 98,541 / 1,970.82 (**PASS**) | 127,298 / 2,545.96 (**PASS**) |
| `2`: **`proto_quad_wire_uart_spi`** | `0x4C99E9B5` | **3,709** / 74.18 (**PASS, 1:1 sim**) | 17,597 / 351.94 (**PASS**) | 23,564 / 471.28 (**PASS**) |
| `3`: **`emu_rv32i_guest`** | `0xFB03B709` | **62,893** / 1,257.86 (**PASS, 1:1 sim**) | 375,425 / 7,508.50 (**PASS**) | 453,360 / 9,067.20 (**PASS**) |

---

## 11. Real-Time Determinism & Bus-Stall Stress Verification

### 11.1 Random `IMEM`/`DMEM` Backpressure Stall Stress (`make test-stalls`)

`sim/tb/tb_mahoraga.vhd` includes an optional generic `G_STALL_STRESS : boolean := false` (seeded via `G_STALL_SEED`) that injects pseudo-random `imem_rsp.ready = '0'` and `dmem_rsp.ready = '0'` wait states, including simultaneous stalls during `REPEAT`, `PEXT`, `MUL`, and `JUMP`.

After adding `stall_i` pipeline gating across `fu_alu_swar.vhd`, `fu_shift_perm.vhd`, `fu_mul_div.vhd`, `fu_lsu.vhd`, and `fu_gcu.vhd` (freezing `flags_reg`, `b0`/`b1`, `op_a_reg`, `redir_pend_reg`, and `tbl_jump_pend` while stalled):

| Test | Zero-Stall Cycles | Stall-Stress Seed `0xACE1` | Stall-Stress Seed `0x55AA` | Final Checksum / `VAL=1` Match |
| :--- | :---: | :---: | :---: | :---: |
| **`test_smoke.s`** | 56 | PASS | PASS | Exact match |
| **`test_hardening.s`** | 254 | PASS | PASS | Exact match |
| **`adapt_rv32i_emu.s`** | 62,881 | 114,251 cyc (`0xFB03B709`) | 114,317 cyc (`0xFB03B709`) | **53,761 / 53,761** `VAL=1` bundles identical |

### 11.2 Real-Time Zero-Jitter Timing Emulation (`make test-realtime`)

Verified in GHDL (`--std=08 -frelaxed`) with `tools/check_realtime.py` inspecting exact `MEMWE0=1` cycle timestamps:

- **`sw/benchmarks/rt_vga_timing.s`** (`640×480 @ 60 Hz` at 50 MHz, 2 cycles/pixel): **4 scanlines**, `6,412` total cycles, `period = 1,600` cycles (`32.00 µs`), `HSYNC = 192` cycles (`3.84 µs`), **jitter = 0 cycles**.
- **`sw/benchmarks/rt_ws2812b.s`** (`800 kHz` WS2812B at 100 MHz, `10 ns`/cycle, parallel `LANE=4X` `ADD_SAT` color math): **48 bits (2 LEDs)**, `6,041` total cycles, `T0H = 40` cycles (`400 ns`), `T1H = 80` cycles (`800 ns`), `period = 125` cycles (`1,250 ns`), **jitter = 0 cycles / 0 ns**.

### 11.3 Engineering Trade-Offs & Known Limitations

- **Wide 128-bit instruction fetch:** Uncompressed 128-bit bundles simplify decode and eliminate hardware dependency-check logic, at the cost of higher instruction-memory bandwidth and code size compared to compressed RISC-V ISAs.
- **Software-defined control flow & lowering:** `tpef_to_mahoraga.py` currently has known lowering mismatches on `a1_intr` (`proto_manchester_hdlc`) and `a3_plain` (`emu_rv32i_guest`) in `adapt_suite.c`. Both are excluded from benchmark claims until the delay-slot relocation pass is reworked.
- **Post-stall-fix OOC metrics pending:** Vivado 2024.1 OOC synthesis/P&R has not yet been re-run after the `v0.5.1` `stall_i` and `gcu_redirect` fixes; Section 10 OOC figures reflect pre-stall-fix RTL.
- **Single-context `v0.5.1`:** No hardware MMU, atomic memory operations, or precise exception commit stage yet (`v1+` roadmap).

---

## 12. Multi-Tier Parameterized Scaling vs. Reference Baselines

Generated end-to-end via `sw/compiler/mahoraga_cc.py` (`--archfile` + direct CLI flags, zero hardcoded profiles, `-O3 --unroll-threshold=600`) through `tcecc 2.2-pre` → `tpef_to_mahoraga.py` (with hazard-safe `Pass B` bundle compactor and live/hoisted constant reuse) → `mahoraga_asm.py` → `mahoraga_sim.py --profile --archfile`, with GHDL (`--std=08 -frelaxed`) lockstep verified on `k0`, `k1`, `k4`, and `k5` for Tier B and Tier C (`16/16` GHDL lockstep PASS; Tier A `4/4` PASS from initial sweep).

- **Tier A (`4B/1ALU/1LSU/0MUL`, `--no-div --no-rf-ind`):** `--buscount 4 --alucount 1 --lsucount 1 --shiftcount 1 --mulcount 0 --no-div --no-rf-ind --xlen 32`
- **Tier B (`4B/1ALU/1LSU/1MUL`, `--div --no-rf-ind`):** `--buscount 4 --alucount 1 --lsucount 1 --shiftcount 1 --mulcount 1 --div --no-rf-ind --xlen 32`
- **Tier C (`8B/2ALU/2LSU/1MUL`, `--div --rf-ind`):** `--buscount 8 --alucount 2 --lsucount 2 --shiftcount 1 --mulcount 1 --div --rf-ind --xlen 32`

### 12.1 Compute Cycles (`k0..k8`) & Geometric-Mean Cycle Ratio

| Benchmark | `PicoRV32` | `NEORV32` | `VexRiscv` (Warm) | `CV32A6` (Warm) | `NaxRiscv` (Warm) | Tier A Plain (`4B/0MUL`) | Tier B Plain (`4B/1MUL`) | Tier B Intr (`4B/1MUL`) | Tier C Plain (`8B/1MUL`) | Tier C Intr (`8B/1MUL`) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **`k0` `scalar_control`** | 1,572 | 1,049 | 413 | 420 | 244 | 1,381 (`1.16/4`, GHDL PASS) | **973** (`1.21/4`, GHDL PASS) | **973** (`1.21/4`, GHDL PASS) | 978 (`1.15/8`, GHDL PASS) | 978 (`1.15/8`, GHDL PASS) |
| **`k1` `fast_math`** | 7,747 | 6,049 | 3,109 | 2,360 | 2,820 | 33,917 (`1.31/4`, GHDL PASS) | 4,941 (`1.24/4`, GHDL PASS) | 4,941 (`1.24/4`, GHDL PASS) | **4,270** (`1.30/8`, GHDL PASS) | **4,270** (`1.30/8`, GHDL PASS) |
| **`k2` `bitmanip_wire`** | 101,646 | 175,459 | 28,823 | 30,816 | 20,621 | 96,627 (`1.22/4`) | 4,853 (`1.76/4`) | **4,787** (`1.64/4`) | 6,003 (`1.56/8`) | 5,107 (`1.65/8`) |
| **`k3` `swar_pixel_blend`** | 19,560 | 48,451 | 3,863 | 3,362 | 2,059 | 43,901 (`1.43/4`) | 8,294 (`1.86/4`) | **1,258** (`1.50/4`) | 11,114 (`1.61/8`) | 1,447 (`1.30/8`) |
| **`k4` `swar_fir16`** | 2,504 | 3,194 | 702 | 614 | 456 | 27,744 (`1.31/4`, GHDL PASS) | 1,066 (`1.29/4`, GHDL PASS) | **997** (`1.28/4`, GHDL PASS) | 998 (`1.22/8`, GHDL PASS) | 998 (`1.28/8`, GHDL PASS) |
| **`k5` `crypto_chacha`** | 1,902 | 3,742 | 580 | 489 | 424 | 1,599 (`1.33/4`, GHDL PASS) | 911 (`1.41/4`, GHDL PASS) | **593** (`1.39/4`, GHDL PASS) | 891 (`1.42/8`, GHDL PASS) | 633 (`1.30/8`, GHDL PASS) |
| **`k6` `int8_gemm8x8`** | 28,622 | 20,044 | 7,654 | 6,696 | 3,719 | *timeout (>500k)* | *FAIL* | *FAIL* | 11,585 (`1.47/8`) | **6,205** (`1.53/8`) |
| **`k7` `int8_gemm32x32`** | 1,407,470 | 979,300 | 366,022 | 299,206 | 163,150 | *timeout (>1.5M)* | *FAIL* | *FAIL* | 550,792 (`1.42/8`) | **200,557** (`1.50/8`) |
| **`k8` `fp32_matmul8x8`** | 225,277 | 322,638 | 71,936 | 67,021 | 39,820 | *timeout (>500k)* | 119,301 (`1.31/4`) | **117,879** (`1.32/4`) | 122,051 (`1.30/8`) | 125,934 (`1.31/8`) |
| **Geomean vs. `NEORV32`** | — | 1.00× | — | — | — | 0.65× (6/9) | 3.69× (7/9) | **5.20×** (7/9) | 3.02× (9/9) | **4.79×** (9/9) |
| **Geomean vs. `PicoRV32`** | 1.00× | — | — | — | — | 0.49× (6/9) | 2.74× (7/9) | **3.86×** (7/9) | 2.60× (9/9) | **4.12×** (9/9) |
| **Geomean vs. `VexRiscv`** | — | — | 1.00× | — | — | 0.14× (6/9) | 0.79× (7/9) | **1.11×** (7/9) | 0.73× (9/9) | **1.16×** (9/9) |
| **Geomean vs. `CV32A6`** | — | — | — | 1.00× | — | 0.12× (6/9) | 0.71× (7/9) | **1.00×** (7/9) | 0.65× (9/9) | **1.03×** (9/9) |
| **Geomean vs. `NaxRiscv`** | — | — | — | — | 1.00× | 0.09× (6/9) | 0.52× (7/9) | **0.73×** (7/9) | 0.45× (9/9) | **0.71×** (9/9) |
| **Mean `Avg Bus/Cyc`** | — | — | — | — | — | `1.29/4` (`32.3%`) | `1.44/4` (`36.0%`) | `1.37/4` (`34.2%`) | `1.38/8` (`17.3%`) | `1.37/8` (`17.1%`) |

### 12.2 Artix-7 (`xc7a100tcsg324-1`) PPA & Area-Delay Product Summary

| Core | Slice LUTs | Slice FFs | `DSP48E1` | BRAM | Achieved $f_{\text{max}}$ (WNS) | Power (Tot / Dyn) | Notes |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **`PicoRV32`** | 1,402 | 778 | 4 | 0 | 142.90 MHz (`+0.050 ns`) | 0.118 W / 0.034 W | Vivado 2024.2 OOC |
| **`NEORV32_CPU`** | 1,515 | 894 | 4 | 1 | 109.17 MHz (`+0.050 ns`) | 0.121 W / 0.037 W | Vivado 2024.2 OOC |
| **`GEMMrv32`** | 1,670 | 1,193 | 4 | 1 | 114.12 MHz (`+0.050 ns`) | 0.109 W / 0.025 W | Vivado 2024.2 OOC (`IO_CFS_EN=true`) |
| **`VexRiscv GenFull`** | 1,859 | 1,496 | 4 | 5.5 | 115.64 MHz | — | Vivado 2024.1 OOC (incl. SV32 + 4KB I$/D$) |
| **`CV32A6`** | 18,878 | 9,461 | 4 | 40 | 38.22 MHz | — | Vivado 2024.1 OOC (incl. SV32 + 16/32KB I$/D$) |
| **`NaxRiscv OoO`** | 13,002 | 7,995 | 4 | 24 | 99.77 MHz | — | Vivado 2024.1 OOC (incl. SV32 + I$/D$ + OoO) |
| **`Mahoraga` Tier A (`4B/1ALU/1LSU/0MUL`, `Lat=1`)** | **4,450** | 495 | **0** | 0 | **65.17 MHz** (`+0.041 ns`) | 0.090 W / 0.006 W | Vivado 2024.1 OOC (`PRIV=false, MMU=false`) |
| **`Mahoraga` Tier B (`4B/1ALU/1LSU/1MUL`, `Lat=1`)** | **5,304** | 915 | 4 | 0 | **65.24 MHz** (`+0.056 ns`) | 0.092 W / 0.009 W | Vivado 2024.1 OOC (`PRIV=false, MMU=false`) |
| **`Mahoraga` Tier B Linux (`Lat=1`, `PRIV+MMU`)* | *5,308* | *954* | 4 | 0 | *63.02 MHz (`+0.294 ns`)* | *0.091 W / 0.007 W* | *Pre-`BUS0` fix (`BUS6` trimmed)* |
| **`Mahoraga` Tier B Linux (`Lat=2`, `PRIV+MMU`)** | **6,423** | **2,500** | 4 | 0 | **65.61 MHz** (`+0.143 ns`) | 0.092 W / 0.008 W | Vivado 2024.1 OOC (`TLB=16`, **`mmu_sv32` live: `593` LUT / `950` FF**) |
| **`Mahoraga` Tier C (`8B/2ALU/2LSU/1MUL`, `Lat=1`)** | **8,297** | 1,511 | 4 | 0 | **54.17 MHz** (`+0.473 ns`) | 0.096 W / 0.012 W | Vivado 2024.1 OOC (`PRIV=false, MMU=false`) |
| **`Mahoraga` Tier C Linux (`Lat=1`, `PRIV+MMU`)** | **10,651** | 3,021 | 4 | 0 | **44.95 MHz** (`-2.248 ns`) | 0.100 W / 0.016 W | Vivado 2024.1 OOC (`TLB=16`, full Sv32 active) |
| *`Mahoraga v0.5.1` Tier C (`Lat=2`, pre-stall-fix)* | *8,012* | *1,554* | *4* | *0* | *102.50 MHz (`+0.120 ns`)* | *—* | *Vivado 2024.1 OOC (pre-`v0.6` baseline)* |

> *\*`NUM_BUSES=4` originally omitted `BUS6` (`GCU0.TRIG_SYS` / CSR write path). Mapping `GCU0.TRIG_CSR_RD`/`CSR_WR`/`SYS` onto `BUS0` codes `27..29` when `NUM_BUSES < 7` keeps `mmu_sv32` live on 4-bus cores (`tierB_linux_lat2`: `6,423` LUTs / `2,500` FFs / **`65.61 MHz`**, `gen_mmu.u_mmu = 593 LUT / 950 FF`, critical path `tlb_reg[3]/vpn[4]/C → sepc_reg[22]/CE` @ `14.750 ns`).*
>
> *Geomean cycle ratios are computed strictly over passing workloads for each tier (`6/9` Tier A, `7/9` Tier B, `9/9` Tier C); `baseline_cycles / mahoraga_cycles > 1.00×` indicates fewer cycles on Mahoraga.*

### 12.3 Live FPGA Silicon Bring-Up (Digilent Nexys A7-100T, `xc7a100tcsg324-1` @ **50.00 MHz**)

Built directly from the vendor-independent wrapper `rtl/soc/mahoraga_nexys_a7.vhd` + `constraints/nexys_a7_100t.xdc` (behavioral divide-by-2 `100 MHz → 50 MHz`, `IMEM_ADDR_W=10`, `DMEM_ADDR_W=12`, 16 status LEDs, `115200-8N1` UART TX streaming `SUM=XXXXXXXX CYC=YYYYYYYY` on halt) and programmed over JTAG via Vivado 2024.1 Hardware Manager:

| Silicon Run | Configuration | Slice LUTs (Logic / LUTRAM) | FFs | BRAM | Timing WNS @ 50 MHz | Live UART Capture | GHDL Lockstep Match |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- | :---: |
| **`test_mmu_sv32`** | `8B`, `Lat=2`, `PRIV=true`, `MMU=true`, `TLB=16` | **8,847** (`8,759` / `88`) | 2,834 | 6 | **`+0.351 ns`** | `SUM=B0070005 CYC=000000C6` | **PASS (`198 / 198` cyc, 1:1)** |
| **`adapt_rv32ima_cached`** | `8B`, `Lat=1`, `PRIV=false`, `MMU=false` | **7,974** (`7,886` / `88`) | 1,535 | 7 | **`+0.210 ns`** | `SUM=FB03B709 CYC=00007432` | **PASS (`29,746 / 29,746` cyc, `16.21 HCPI`, 1:1)** |

---

## 13. `Mahoraga v0.6` 2-Tier Sv32 MMU Timing, Full Sv32 Linux Boot & Linux-Class Comparison

### 13.1 2-Tier L0/L1 `mmu_sv32.vhd` OOC Timing Recovery (Vivado 2024.1, `xc7a100tcsg324-1`)

Splitting `rtl/core/mmu_sv32.vhd` into 1-entry registered L0 micro-TLBs (`last_itlb_reg` / `last_dtlb_reg`), an isolated 1-cycle L1 CAM state (`PTW_LOOKUP`), and strictly registered permission faults (`PTW_FAULT`) eliminated the 16-entry `tlb_reg` CAM → `fu_gcu` critical path (`14.750 ns`, 17 levels):

| Configuration | Prior `mmu_sv32` (LUT / FF / $f_{\text{max}}$) | New 2-Tier `mmu_sv32` (LUT / FF / DSP / BRAM / Power) | New $f_{\text{max}}$ (WNS) | New Critical Path |
| :--- | :---: | :---: | :---: | :--- |
| **`tierB_linux_lat2`** (`4B/1ALU/1LSU/1MUL`, `Lat=2`, `PRIV+MMU`, `TLB=16`) | `6,423` / `2,500` / `65.61 MHz` | **`6,561`** / `2,571` / `4` / `0` / `0.093 W` (`u_mmu`: `829` / `1,022`) | **`78.42 MHz`** (`+0.444 ns` @ `75.78 MHz`, **`+19.5%`**) | `pc_fetch_reg[29]/C → last_itlb_reg → mmu_stall_o → scause_reg[12]/CE` (`12.463 ns`, 14 lvls) |
| **`tierC_linux_lat2`** (`8B/2ALU/2LSU/1MUL`, `Lat=2`, `PRIV+MMU`, `TLB=16`) | *N/A (`tierC_linux` `Lat=1`: `44.95 MHz`)* | **`9,648`** / `3,240` / `4` / `0` / `0.097 W` (`u_mmu`: `911` / `1,112`) | **`75.80 MHz`** (`+0.003 ns` @ `75.78 MHz`) | `gen_lsu0.u_lsu0/base_reg[4]/C → LSU0 adder → last_dtlb_reg → mmu_stall_o → stval_reg[5]/CE` (`12.904 ns`, 21 lvls) |

*Note: Verified 1:1 in GHDL lockstep by `make test-priv` (4/4 PASS) and `make test-mmu` (4/4 PASS, 210 cycles identical, including `G_STALL_STRESS=true`). Reclaiming `95–105 MHz` requires registering `LSU0`'s effective address or adding a registered L0 lookup stage in `v0.7` to break `base_reg`/`pc_fetch_reg → mmu_stall_o → scause/stval/CE`.*

### 13.2 Full Linux Boots (`mahoraga_fast_sim`, `--linux-soc`, 64 MiB External RAM)

| Guest Kernel | Emulator (`IMEM` / `DMEM`) | Contract Gate (3-Way Lockstep) | Boot Result | Host Cycles | Guest Insns | Avg HCPI | UART Bytes | Host Sim Runtime |
| :--- | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **Linux 6.5.12 (`rv32nommu`)** | `sw/linux/rv32ima_linux_emu.s` (`949` bundles, 256-slot cache, `16 KiB` BRAM) | `make test-linux-soc`: `16,008` cyc (`MAHORAGA_LINUX_OK`) | BusyBox `~ #` (`--mtime-div 64`, 0 oopses) | `3.50B` | `60,406,388` | **`57.94`** | `3,392` | `104.59 s` @ `33.47 Mcyc/s` |
| **Linux 5.0.0 (`CONFIG_MMU=y`, Sv32)** | `sw/linux/rv32ima_sv32_emu.s` (`1,764` bundles, 64+64 TLB, 2,048-slot cache, `64 KiB` BRAM, built-in SBI) | `make test-linux-sv32`: `59,587` cyc (`MAHORAGA_SV32_OK`) | BusyBox `/ #` (`--mtime-div 512`, `devtmpfs`, `IPv6`, 0 oopses) | **`5,807,545,972`** | **`59,366,283`** | **`97.83`** | **`4,803`** | `182.94 s` @ `31.75 Mcyc/s` |

*Exact Sv32 stop state at `"/ # "`: `priv=1`, `satp=0x80083B9E` (userspace process page table active), `sepc=0x001648D8` (U-mode BusyBox `/bin/sh` VA), `scause=0x00000008` (U-mode `ECALL` `write()`), `sie=0x00000222`.*

### 13.3 Head-to-Head vs. 32-Bit Linux-Class RISC-V Cores (`xc7a100tcsg324-1`, Vivado 2024.1 OOC)

| Core | Slice LUTs | Slice FFs | `DSP48E1` | BRAM (`36/18`) | Achieved $f_{\text{max}}$ | Linux Capability | Sv32 Boot Time / Guest MIPS Note |
| :--- | :---: | :---: | :---: | :---: | :---: | :--- | :--- |
| **`VexRiscv GenFull`** | **1,859** | 1,496 | 4 | 5.5 (`1/9`) | **115.64 MHz** | Native Sv32 + 4KB I$/D$ | Native RV32IM execution |
| **`NaxRiscv OoO`** | 13,002 | 7,995 | 4 | 24 (`7/34`) | 99.77 MHz | Native Sv32 + I$/D$ + OoO | Native 2-wide OoO RV32IMA execution |
| **`CV32A6`** | 18,878 | 9,461 | 4 | 40 (`40/0`) | 38.22 MHz | Native Sv32 + 16/32KB I$/D$ | Native RV32IMAC execution |
| **`Mahoraga tierB_linux_lat2`** (`4B`, `Lat=2`) | 6,561 | 2,571 | 4 | 0* | **78.42 MHz** | HW Sv32 (`TLB=16`) + Priv | Core only; `rv32ima_sv32_emu.s` uses `8B` |
| **`Mahoraga tierC_linux_lat2`** (`8B`, `Lat=2`) | 9,648 | 3,240 | 4 | 0* | **75.80 MHz** | HW Sv32 (`TLB=16`) + Priv | Core only (`Lat=1` `tierC` = `54.17 MHz`: `107.21 s` / `0.554 MIPS` for 5.81B-cyc Sv32 boot) |

*\*Core-only OOC figure excludes SoC `IMEM`/`DMEM` BRAMs (`mahoraga_linux_soc` uses external `RAMB36` for emulator code + cache/TLB). Notice the architectural tradeoff: `Mahoraga` achieves **full `CONFIG_MMU=y` Sv32 Linux boot via software-defined emulation** with zero hardcoded RISC-V decode logic (`~0.55 MIPS` @ `54.17 MHz` `Lat=1`, `97.83 HCPI` in Sv32 mode vs. `16.21 HCPI` on cached `adapt_rv32ima_cached`), whereas native RISC-V silicon (`VexRiscv GenFull` @ `1,859` LUTs / `115.64 MHz`) remains an order of magnitude smaller and faster for general-purpose scalar Linux.*

### 13.4 Phase 1 — Native RV Linux Boot Harness Audit (`v0.7` Prep)

Each reference baseline's existing Verilator harness (under gitignored `build/arena_refs/sim_*`) was audited for booting the exact same `build/linux_sv32/vmlinux.bin` (`0x80400000`, `CONFIG_MMU=y` RV32IMA Sv32 Linux 5.0.0) + OpenSBI payload:

| Core | Existing Harness | ISA / Privilege in Generated RTL | Native Linux Boot Measurement (`0x80400000 → / #`) | Exact Status / Reason |
| :--- | :--- | :--- | :---: | :--- |
| **`Mahoraga v0.6`** (`rv32nommu` emu) | `mahoraga_fast_sim` (`--linux-soc`) | Software RV32IMA+Zicsr (`M/U`), 64 MiB RAM + CLINT + 8250 UART | **PASS:** `3.50B` cyc / `60.41M` insns (**`57.94 HCPI`**) | Booted Linux 6.5.12 to `~ #` (`104.59 s` host sim @ `33.47 Mcyc/s`) |
| **`Mahoraga v0.6`** (`Sv32` emu) | `mahoraga_fast_sim` (`--linux-soc`) | Software RV32IMA+Zicsr (`M/S/U` + Sv32 + SBI), 64 MiB RAM + CLINT + 8250 UART | **PASS:** `5.81B` cyc / `59.37M` insns (**`97.83 HCPI`**) | Booted Linux 5.0.0 to `/ #` (`182.94 s` host sim @ `31.75 Mcyc/s`; `107.21 s` @ `54.17 MHz`) |
| **`VexRiscv GenFull`** | `sim_vexriscv/tb_vexriscv.cpp` (256 KiB bare-metal RAM) | `MmuPlugin` (`satp`), **M-mode only** (`CsrPluginConfig.small`, no `sstatus`/`stvec`/`sret`, no `RV32A` atomics) | *N/A — harness/config lacks S-mode & `RV32A`* | Cannot boot `rv32ima` Sv32 Linux without regenerating Scala config with `CsrPluginConfig.linuxMinimal` + `Atomic` + UART/CLINT |
| **`CV32A6`** | `sim_cva6/tb_cva6.cpp` (256 KiB AXI4 RAM) | `RV32IMAC` + Sv32 (`cva6_wrap.sv`) | *N/A — harness lacks UART/CLINT/64 MiB RAM & prebuilt binary* | `Vcva6_wrap__ALL.a` not present locally; existing TB has no UART/CLINT or OpenSBI loader |
| **`NaxRiscv OoO`** | `sim_naxriscv/tb_naxriscv.cpp` (256 KiB RAM; standalone `tb_naxriscv_linux.cpp` probed w/ `VNaxRiscv__ALL.a` at `0.37 Mcyc/s`) | Full `RV32IMA` + `PrivilegedPlugin` + `Lsu2Plugin` atomics + `peripheralBus` | *Blocked (3-attempt cap; `uart_tx=0` after 5M cyc)* | Fetches OpenSBI from `0x80000000..0x80000740`, but generated `VNaxRiscv` peripheral bus did not emit MMIO/UART or reach `0x80400000` (needs SoC-configured NaxRiscv MMIO map) |

*Note: Remote build host was unreachable during this pass (`SSH banner exchange timeout`); all checks above ran strictly against local `build/arena_refs/` artifacts with zero fabricated CPI or boot-time numbers.*

---

## 14. `v0.7`–`v0.9` Scalable IP PPA Sweep (Vivado 2024.1 OOC, `xc7a100tcsg324-1`, `G_ALU_LATENCY=2`)

### 14.1 5-Tier Out-of-Context Synthesis & P&R Results

Synthesized directly from repository RTL (`8709fc5`) with binary-search `FMAX_FINAL` timing closure on `xc7a100tcsg324-1` (`G_ALU_LATENCY=2`, `G_CACHE_EN=false`):

| Tier | Configuration | Slice LUTs (Logic / LUTRAM) | Slice FFs | `DSP48E1` | BRAM | Achieved $f_{\max}$ (WNS) | Power (Tot / Dyn) | Top Critical Path / Notes |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **`tierA_pico_b64`** | `XLEN=32`, `4B/1ALU/1LSU/0MUL`, `64b`, all optional off | **4,526** (`4,438` / `88`) | **788** | **0** | 0 | **102.99 MHz** (`+0.182 ns` @ `101.09 MHz`) | 0.098 W / 0.014 W | Zero OS/MMU/BP/SMT overhead proven |
| **`tierC_linux_lat2`** | `XLEN=32`, `8B/2ALU/2LSU/1MUL`, `128b`, `PRIV+MMU(Sv32)` | **9,591** (`9,503` / `88`) | 3,214 | 4 | 0 | **76.32 MHz** (`+0.314 ns` @ `74.53 MHz`) | 0.097 W / 0.013 W | `eff_addr_reg` + L0 perm pre-decode removed `mmu_sv32` from crit path (`u_rf/ind_vec_reg → satp_reg/CE`) |
| **`tierB_linux_lat2_b64`** | `XLEN=32`, `4B/1ALU/1LSU/1MUL`, `64b`, `PRIV+MMU(Sv32)+ATOMIC+BP` | **7,613** (`7,341` / **`272`**) | **3,069** | 4 | 0 | **66.76 MHz** (`+0.045 ns` @ `66.56 MHz`) | 0.093 W / 0.009 W | LUTRAM BTB (`u_gcu`: `2,103` LUT / `184` LUTRAM / `951` FF; down from `10,032` LUT / `7,284` FF @ `64.30 MHz`) |
| **`tierB_linux64_sv39`** | `XLEN=64`, `4B/1ALU/1LSU/1MUL`, `64b`, `PRIV+MMU(Sv39)+ATOMIC+BP` | **16,819** (`16,295` / **`524`**) | **5,617** | 16 | 0 | **61.42 MHz** (`+0.044 ns` @ `61.25 MHz`) | 0.100 W / 0.017 W | LUTRAM BTB (`u_mmu39`: `1,524` LUT / `1,870` FF; `u_gcu`: `3,773` LUT / `348` LUTRAM / `1,784` FF; down from `20,921` LUT / `13,937` FF @ `56.08 MHz`) |
| **`tierC_smt`** | `XLEN=32`, `8B/2ALU/2LSU/1MUL`, `128b`, `PRIV+MMU(Sv32)+ATOMIC+BP+SMT` | **10,582** (`10,310` / **`272`**) | **3,842** | 4 | 0 | **69.53 MHz** (`+0.064 ns` @ `69.22 MHz`) | **0.096 W / 0.012 W** | Live `IFETCH1` (`imem1_*`): **`u_smt` = `260` LUT / `316` FF** (`u_gcu1`: `236`/`312`, `u_mul_arb`: `4`/`1`, `u_shf_arb`: `13`/`1`, FSM: `8`/`2`) |

> **Key Takeaways:**
> - **`eff_addr_reg` + L0 perm pre-decode vs. `d9d0627` (`tierC_linux_lat2`):** LUTs dropped `9,648 → 9,591` (**-57**), FFs dropped `3,240 → 3,214` (**-26**), `u_mmu` dropped `911 → 904` LUTs, and achieved $f_{\max}$ improved `75.80 → 76.32 MHz` with `mmu_sv32` completely off the critical path.
> - **LUTRAM `BTB` split (`fu_gcu.vhd`):** Splitting `btb_valid_reg` (64 FFs, reset/`FENCE.I`-cleared) from reset-free `btb_tag_ram`/`btb_tgt_ram`/`btb_ctr_ram` saved **`-2,419` LUTs / `-4,215` FFs (`+2.46 MHz`)** on `tierB_linux_lat2_b64`, **`-4,102` LUTs / `-8,320` FFs (`+5.34 MHz`)** on `tierB_linux64_sv39`, and **`-2,260` LUTs / `-4,174` FFs (`+4.51 MHz`)** on `tierC_smt`.
> - **Live `IFETCH1` Split/Merge SMT (`v0.9.2`):** Driving `imem1_addr_o`/`imem1_req_o`/`imem1_rdata_i` directly from `GCU1` keeps the full dual-hart control plane live in core-only OOC (**`+430` LUTs / `+311` FFs**, **`-0.26 MHz`** vs. trimmed `v0.9.1`). Verified end-to-end by `make test-smt` (4/4 PASS including `tb_smt_dual_stream`).

### 14.2 Live Nexys A7-100T Silicon Verification (`v0.9`, `50.00 MHz`)

Built from `rtl/soc/mahoraga_nexys_a7.vhd` (`IMEM_ADDR_W=10`, `DMEM_ADDR_W=12`, `G_ALU_LATENCY=2`, `G_PRIV_EN=true`, `G_ATOMIC_EN=true`) and programmed over JTAG via Vivado 2024.1 Hardware Manager:

| Silicon Run | Configuration | Slice LUTs (Logic / LUTRAM) | FFs | BRAM | DSP | Timing WNS @ 50 MHz | Live UART Capture (`115200-8N1`) | GHDL Lockstep Match |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :--- | :---: |
| **`test_atomic.s`** | `8B`, `Lat=2`, `PRIV=true`, `ATOMIC=true` | **7,505** (`7,417` / `88`) | 1,839 | 5.5 | 0 | **`+2.439 ns`** | `SUM=00000007 CYC=0000004B` | **PASS (`75 / 75` cyc, 1:1)** |
| **`mahoraga_linux_soc`** (`rv32ima_linux_emu.s`) | `8B`, `Lat=1`, CLINT + 8250 UART + 2 KiB ext RAM | **8,295** (`8,195` / `100`) | 1,699 | 7.5 | 4 | **`+0.284 ns`** | **`MAHORAGA_LINUX_OK`** | **PASS (`16,008 / 16,008` cyc, 3-way)** |
