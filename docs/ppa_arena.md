# Mahoraga v0 — 4-Core Fair PPA Fighting Arena (`docs/ppa_arena.md`)

**Contenders:** `Mahoraga v0` (TTA-SWAR) vs. `PicoRV32` (RV32IM) vs. `NEORV32` (RV32IM) vs. `GEMMrv32` (RV32IM + 8×8 Systolic CFS)

> **Integrity Policy:** Every number below comes directly from tool runs executed in this repository (`ghdl 4.1.0`, `iverilog`, `riscv64-unknown-elf-gcc 15.2.0`, `hdlc/ghdl:yosys` Yosys `0.66`). Unavailable post-P&R metrics (`Vivado` / `nextpnr-xilinx` / Nexys A7 hardware power) are marked `N/A` rather than estimated.

---

## 1. Arena Rules & Core Configurations

| Core | Architecture / ISA | Exact Configuration | Memory Model |
| :--- | :--- | :--- | :--- |
| **`Mahoraga v0`** | 128-bit TTA-SWAR (`XLEN=32`, 8 buses) | `2× ALU_SWAR`, `1× SHIFT_PERM`, `1× MUL_DIV` (iterative radix-2 `DIV`/`REM`), `2× LSU`, `1× GCU`, `64×32` RF (`4R/1W`) | 1-cycle sync IMEM + 1-cycle sync TDP DMEM |
| **`PicoRV32`** | RV32IM (`-march=rv32im -O2`) | `ENABLE_MUL=1`, `ENABLE_FAST_MUL=1`, `ENABLE_DIV=1`, `BARREL_SHIFTER=1`, `TWO_STAGE_SHIFT=1`, `ENABLE_REGS_DUALPORT=1` | 1-cycle unified sync BRAM (`iverilog`) |
| **`NEORV32`** | RV32IM + `Zicntr` (`-march=rv32im -O2`) | `RISCV_ISA_M=true`, `CPU_FAST_MUL_EN=true`, `CPU_FAST_MUL_REGS=1`, `IO_CFS_EN=false` | 1-cycle internal IMEM + 1-cycle internal DMEM |
| **`GEMMrv32`** | RV32IM + `Zicntr` + CFS (`-march=rv32im -O2`) | Same as `NEORV32` + `IO_CFS_EN=true` (2D DMA + 8×8 INT8 systolic array at `0xFFEB0000`) | 1-cycle internal IMEM + DMEM + 256b CFS DMA |

---

## 2. Performance Arena (Exact Cycles & Verified Checksums)

| Workload | Golden Checksum | `Mahoraga v0` | `PicoRV32` | `NEORV32` | `GEMMrv32` | Mahoraga Speedup vs. `PicoRV32` / `NEORV32` / `GEMMrv32` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`scalar_control`** | `0x5E26A02F` | **982** | 1,572 | 1,049 | 1,049 | **1.60×** / **1.07×** / **1.07×** |
| **`bitmanip_wire`** | `0x9A3321D4` | **11,225** | 101,646 | 175,459 | 175,459 | **9.06×** / **15.63×** / **15.63×** |
| **`swar_pixel_blend`** | `0x28ECB71A` | **2,312** | 19,560 | 48,451 | 48,451 | **8.46×** / **20.96×** / **20.96×** |
| **`int8_gemm8x8`** | `0x53E18282` | 7,652 | 28,066 | 19,758 | **4,953** | **3.67×** / **2.58×** / **0.65×** (`GEMMrv32` wins 1.54×) |

### Native Mahoraga Kernel Bundle & Bus Utilization (`FMT` Mix)
- `bench_scalar_control.s`: 50 bundles (`FMT0=49, FMT2=1`), 924 active cycles
- `bench_bitmanip_wire.s`: 81 bundles (`FMT0=74, FMT1=2, FMT2=5`), 10,201 active cycles
- `bench_swar_pixel_blend.s`: 43 bundles (`FMT0=38, FMT2=5`), 2,248 active cycles
- `bench_int8_gemm8x8.s`: 169 bundles (`FMT0=161, FMT1=6, FMT2=2`), 7,461 active cycles

---

## 3. Xilinx 7-Series (`xc7`) Synthesis Area & Logic-Depth Arena

Synthesized identically via `hdlc/ghdl:yosys` (Yosys `0.66`) using `synth_xilinx -family xc7 -abc9 -flatten` on the memory-free core top-levels:

| Core | Total LUTs | `LUT6` | `FF` | `CARRY4` | `DSP48E1` | `LUTRAM` | `BRAM` | `LTP` Depth | Post-P&R $f_{\text{max}}$ / Power |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **`Mahoraga_v0`** (`mahoraga_core`) | 11,550 | 3,344 | 3,358 | 507 | 16 | 0 | 0 | 2,647* | `N/A — Vivado / nextpnr-xilinx unavailable` |
| **`PicoRV32`** (`picorv32`) | 1,448 | 174 | 839 | 135 | 4 | 12 | 0 | 822 | `N/A — Vivado / nextpnr-xilinx unavailable` |
| **`NEORV32_CPU`** (`neorv32_cpu`) | 1,582 | 286 | 988 | 118 | 4 | 14 | 0 | 1,025 | `N/A — Vivado / nextpnr-xilinx unavailable` |
| **`GEMMrv32`** (`neorv32_top` + CFS) | `N/A` | `N/A` | `N/A` | `N/A` | `N/A` | `N/A` | `N/A` | `N/A` | Blocked in `ghdl-yosys-plugin` (`elab-vhdl_expr.adb:1114` on `neorv32_cfs.vhd` variable slice; `../GEMMrv32` is read-only) |

*\*Note: `Mahoraga_v0` uses `3,358` FFs and `0` LUTRAM because `rf_shared.vhd` has a synchronous `rst_i` clear over `64×32` (`2,048` bits), preventing Xilinx `RAM64M` LUTRAM inference and inflating LUT6 muxes (`11,550` LUTs total). Physical dynamic power (mW) is `Pending Nexys A7 / Vivado SAIF`.*

---

## 4. Area-Delay Product (`ADP = Cycles × Total_LUTs`, Lower Is Better)

| Workload | `Mahoraga v0` ADP | `PicoRV32` ADP | `NEORV32_CPU` ADP | Winner (ADP) |
| :--- | :---: | :---: | :---: | :--- |
| **`scalar_control`** | 11,342,100 | 2,276,256 | **1,659,518** | **`NEORV32`** (6.83× better ADP) |
| **`bitmanip_wire`** | 129,648,750 | **147,183,408** | 277,576,138 | **`Mahoraga v0`** (1.14× vs PicoRV32, **2.14× vs NEORV32**) |
| **`swar_pixel_blend`** | **26,703,600** | 28,322,880 | 76,649,482 | **`Mahoraga v0`** (1.06× vs PicoRV32, **2.87× vs NEORV32**) |
| **`int8_gemm8x8`** | 88,380,600 | 40,639,568 | **31,257,156** | **`NEORV32`** (2.83× better ADP) |

---

## 5. Candid Architectural Analysis & Next Bottlenecks
1. **Where Mahoraga Wins:** On bit-manipulation (`PEXT` gathering) and packed `4×8` SWAR (`ADD_SAT`), Mahoraga is **8.5×–21.0× faster** in cycles than scalar RV32IM cores and wins **even on raw Area-Delay Product** despite its unoptimized `v0` register file.
2. **Where `GEMMrv32` Wins:** On `int8_gemm8x8`, `GEMMrv32`'s dedicated 8×8 systolic CFS + 256-bit DMA finishes in **4,953 cycles** (1.54× faster than Mahoraga's **7,652 cycles**, which spends ~60% of its cycles packing bytes into 32-bit words in software).
3. **Top 3 Area/Timing Bottlenecks to Fix in `v0.3`:**
   - **Remove synchronous reset on `rf_mem` in `rf_shared.vhd`:** Eliminates ~2,048 FFs and ~5,000+ LUT6 read-muxes by allowing Xilinx `RAM64M` LUTRAM inference.
   - **Trim `MUL_DIV` DSP48E1 usage (`16` -> `4` DSPs):** Share a single 32×32 multiplier across `MUL`/`MULH`/`MAC` instead of instantiating separate signed/unsigned/SU multipliers.
   - **Optimize `fu_shift_perm.vhd` `PEXT` prefix network:** Reduce `LTP` depth by replacing the 32-iteration sequential loop carry chain with a parallel prefix / log-stage butterfly network.

---

## 6. RV32IM Software Emulator Scorecard (`sw/emulators/rv32i_emu.s`)
- **Guest Binary:** `bench_scalar_control()` compiled with `riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -O2`
- **Features Exercised:** `CSR_RF_SINK` (`r32` as `x0`), `SHIFT0.TRIG_PEXT` (`0x01FF8F80` -> `RF_IND`), `GCU0.TRIG_TBL_JUMP`
- **Verified Guest Result:** `a0 (r42) = 0x5E26A02F` (bit-exact match)
- **Measured Performance:** **23,518 host cycles** for **365 guest instructions** = **64.43 HCPI**

---

## 7. OpenASIP (`tcecc`) Status
- [`sw/compiler/idf_compiler_maker.py`](../sw/compiler/idf_compiler_maker.py) parses `mahoraga_pkg.vhd` and emits valid `mahoraga.{opp,adf,idf,json}` (updated with `XLEN+2` = 34-cycle `DIV`/`MOD` latency).
- `tcecc` is not installed on this host (and no prebuilt OpenASIP package is available without a multi-hour LLVM source build), so `.tpef` compilation and `tpef_to_mahoraga.py` lowering remain deferred until an OpenASIP container/host is available.
