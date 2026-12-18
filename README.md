<p align="center">
  <img src="docs/figures/MahoragaBanner.png" alt="Mahoraga TTA-SWAR Processor Banner" width="680">
</p>

# The Mahoraga TTA-SWAR Processor

[![Architecture Spec](https://img.shields.io/badge/Architecture%20Spec-Markdown-ffbd00?longCache=true&style=flat&colorA=273274)](docs/mahoraga_spec.md)
[![128-bit Encoding](https://img.shields.io/badge/128--bit%20Encoding-Markdown-ffbd00?longCache=true&style=flat&colorA=273274)](docs/encoding.md)
[![PPA Arena](https://img.shields.io/badge/PPA%20Arena-Markdown-ffbd00?longCache=true&style=flat&colorA=273274)](docs/ppa_arena.md)
[![Compiler Guide](https://img.shields.io/badge/Compiler%20Guide-Markdown-ffbd00?longCache=true&style=flat&colorA=273274)](sw/compiler/README.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg?longCache=true&style=flat)](LICENSE)
\
![VHDL-2008](https://img.shields.io/badge/HDL-VHDL--2008-2ea44f?longCache=true&style=flat-square)
![Vendor Independent](https://img.shields.io/badge/Portability-Vendor--Independent-2ea44f?longCache=true&style=flat-square)
![TTA-SWAR](https://img.shields.io/badge/Architecture-TTA--SWAR-2ea44f?longCache=true&style=flat-square)
![OpenASIP](https://img.shields.io/badge/Compiler-OpenASIP%20%2B%20GHDL-2ea44f?longCache=true&style=flat-square)

**Mahoraga** is a flat, coarse-grained, reprogrammable **Transport Triggered Architecture (TTA)** processor with native **SWAR (SIMD Within A Register)** capabilities, written in **100% vendor-independent VHDL-2008**. Rather than hardcoding foreign-ISA decoders in hardware, Mahoraga exposes fundamental primitive functional units (`ALU_SWAR`, `SHIFT_PERM`, `MUL_DIV`, `LSU`, `GCU`) over an 8-bus home-bus transport fabric—enabling high-ILP signal/bit-manipulation kernels and software-emulated guest ISAs (`RV32I`, `6502`, etc.) from a single clean IP core.

```mermaid
%%{init: {'flowchart': {'curve': 'stepAfter'}}}%%
flowchart TB
    IMEM["External IMEM\n(imem_req / imem_rsp)"]
    IF["Bundle Fetch & Decode\n(128-bit TTA-SWAR)"]
    BUS["Flat Transport Bus Fabric\n(Parameterized N Buses)"]

    IMEM <--> IF --> BUS

    subgraph FUs["Registered Functional Units & Shared RF"]
        direction TB
        RF["Shared RF\n(64xXLEN, 4R/1W)"]
        ALU["ALU_SWAR\n(Scalar & SWAR)"]
        SHF["SHIFT_PERM\n(PEXT, BEXT, CLZ)"]
        MUL["MUL_DIV\n(MUL, MAC, DIV)"]
        LSU["LSU\n(Load / Store)"]
        GCU["GCU & CSRs\n(PC, REPEAT, JUMP)"]
    end

    BUS <--> RF
    BUS <--> ALU
    BUS <--> SHF
    BUS <--> MUL
    BUS <--> LSU
    BUS <--> GCU

    DMEM["External DMEM\n(dmem_req / dmem_rsp)"]
    LSU <--> DMEM
```

### Key Highlights

- [x] **100% vendor-independent VHDL-2008:** zero Xilinx/Altera/Gowin/ASIC primitives, macros, or board wrappers inside the core
- [x] **Strictly memory-free core boundary:** clean `imem_req_t`/`imem_rsp_t` and `dmem_req_arr_t`/`dmem_rsp_arr_t` records with `ready`/`err` stalls
- [x] **8-bus flat TTA datapath:** strictly registered FU boundaries (zero combinational bus-to-bus paths) with `bus_mask_t` socket pruning
- [x] **Native SWAR & bit-manipulation:** global `LANE` (`1×32`, `2×16`, `4×8`) partitioning, saturating arithmetic, 2-stage `PEXT`, `BEXT`/`BINS`, `ZIP`/`UNZIP`, `CLZ`, `POPCNT`, `DOT`
- [x] **Software-adaptable guest ISAs:** runtime packed 5-bit `RF_IND` indirect register indexing, `CSR_RF_SINK` zero-sink, and `GCU.TBL_JUMP` threaded dispatch
- [x] **Cycle-exact verification:** GHDL (`--std=08`) vs. Python golden simulator lockstep (`test_smoke.s` 55 cyc, `test_hardening.s` 254 cyc, 6/6 generic sweep incl. `XLEN=64`, plus `18/18` OpenASIP compiled-C benchmarks & `13/18` GHDL lockstep)
- [x] **Silicon-proven:** synthesized, placed, routed, and verified on real **Digilent Nexys A7-100T** (`xc7a100tcsg324-1`) hardware via Vivado JTAG VIO

### Ecosystem

- :white_check_mark: **GHDL (`--std=08`) + Python Lockstep:** `make test` verifies cycle-by-cycle equality on PC, retired moves, RF writes, flags, and TDP DMEM writes.
- :gear: **Table-Driven Assembler & Golden Sim:** [mahoraga_asm.py](tools/asm/mahoraga_asm.py) + [mahoraga_sim.py](sim/golden/mahoraga_sim.py) + [trace_diff.py](tools/trace_diff.py).
- :wrench: **OpenASIP (`tcecc`) Compiler Bridge:** [idf_compiler_maker.py](sw/compiler/idf_compiler_maker.py) parses [mahoraga_pkg.vhd](rtl/core/mahoraga_pkg.vhd) to emit `.adf`/`.opp`/`.idf`, paired with [mahoraga_intrinsics.h](sw/compiler/mahoraga_intrinsics.h) and [openasip.Dockerfile](tools/docker/openasip.Dockerfile).
- :crossed_swords: **4-Core PPA Fighting Arena:** head-to-head cycle, Vivado 2024.2 post-P&R, and Nexys A7-100T silicon comparison against **PicoRV32**, **NEORV32**, and **GEMMrv32** in [docs/ppa_arena.md](docs/ppa_arena.md).
- :recycle: **Software Guest Emulators:** [rv32i_emu.s](sw/emulators/rv32i_emu.s) executes real GCC `-O2` RV32I binaries on Mahoraga without any hardware RISC-V decoder.
- :label: **Release History:** documented in [CHANGELOG.md](CHANGELOG.md).

---

## Features

**Core & Parameterized Transport Fabric (`rtl/core/mahoraga_core.vhd`, `rtl/core/mahoraga_pkg.vhd`)**
- **Parameterized Generics:** `XLEN` (`32` default, verified to `64`), `NUM_BUSES` (`8` default, scalable to `10`/`12`), `INST_WIDTH = 128`, and per-socket `bus_mask_t` bitmasks so unused FUs or pruned bus links generate zero hardware via `if ... generate`
- **FU Multiplicity & Feature Enables:** `N_ALU_SWAR`, `N_SHIFT_PERM`, `N_MUL_DIV`, `N_LSU`, `N_GCU`, `FU_DIV_EN`, `RF_INDIRECT_EN`, plus compile-time hooks (`SWAR_NIBBLE_EN`, `FU_AMO_EN`, `FU_MMU_EN`, `FU_FPU_F_EN`, `FU_FPU_D_EN`, `FU_TIMED_IO_EN`)
- **128-Bit Bundle Formats:** `FMT=00` (6-bus + 21b IMM), `FMT=01` (all buses + 4-entry constant LUT `{0, 1, 4, -1}`), `FMT=10` (5-bus incl. `LSU1` + 32b IMM)
- **Control Flow:** 3-bit per-move guards (`ALWAYS`, `Z`, `NZ`, `B0`, `NB0`, `ANY`, `NB1`, `B1`) backed by a 2-entry `BOOL_RF` and hardware `REPEAT` loops (1–16 iterations)

**Coarse-Grained Functional Units** *(v0.5 default: `N_ALU_SWAR=2`, `N_SHIFT_PERM=1`, `N_MUL_DIV=1`, `N_LSU=2`, `N_GCU=1`)*
- **`ALU_SWAR`** ([fu_alu_swar.vhd](rtl/core/fu_alu_swar.vhd), `N_ALU_SWAR`): `ADD`, `SUB`, `ADD_SAT`, `SUB_SAT`, `MIN`, `MAX`, `AND`, `OR`, `XOR`, `NOT`, `CMP_EQ`, `CMP_LTU`, `CMP_LTS`, `CMP_GTU`, `CMP_GTS`, `SELECT_MASK` across `1×32`, `2×16`, or `4×8` lanes
- **`SHIFT_PERM`** ([fu_shift_perm.vhd](rtl/core/fu_shift_perm.vhd), `N_SHIFT_PERM`): partitioned barrel shifts/rotates (`SLL`, `SRL`, `SRA`, `ROL`, `ROR`), `BEXT`, `BINS`, 2-stage pipelined mask-driven `PEXT`, `BSWAP`, `SHUFFLE`, `ZIP`, `UNZIP`, `POPCNT`, `CLZ`, `FIRST_MATCH`
- **`MUL_DIV`** ([fu_mul_div.vhd](rtl/core/fu_mul_div.vhd), `N_MUL_DIV`, `FU_DIV_EN`): 2-stage pipelined 4-DSP `(XLEN+1)×(XLEN+1)` multiplier (`MUL`, `MULH`, `MULHU`, `MULHSU`, `MAC`, `DOT`, 3-cycle latency / 1 op/cycle) + non-trapping iterative radix-2 `DIV`/`DIVU`/`REM`/`REMU`
- **`LSU`** ([fu_lsu.vhd](rtl/core/fu_lsu.vhd), `N_LSU`): `LD_B/BU/H/HU/W` and `ST_B/H/W` (`LD_D`/`ST_D` at `XLEN=64`) with deterministic `LSU0` write priority and sticky `CSR_STATUS.LSU_WCOLL`
- **`GCU`** ([fu_gcu.vhd](rtl/core/fu_gcu.vhd), `N_GCU`): PC, `JUMP`, `CALL`, `TBL_BASE`/`TBL_JUMP`, `REPEAT`, `CSR_STATUS`, `CSR_FLAGS`, `CSR_RF_SINK`, and read-only `MFEAT` discovery CSRs

**Split-Bank Register File (`rtl/core/rf_shared.vhd`)**
- Dual independent `32×XLEN` `2R/1W` LUTRAM banks (`RF_A` `r0..31` with `RF_INDIRECT_EN`, `RFW0`; `RF_B` `r32..63` direct-only, `RFW1` -> total `4R/2W`), inferred as **distributed LUTRAM** (`88` LUTRAMs, `15` FFs, `413` total LUTs on `xc7a100t`)
- Optional `RF_INDIRECT_EN` packed 5-bit-per-port `RF_IND` indirect addressing (`RFW0`, `RFR0..1` on `RF_A`) and configurable `CSR_RF_SINK` zero-register suppression

**Memory Subsystem (`rtl/mem/`, `rtl/soc/`)**
- [mahoraga_top_min.vhd](rtl/soc/mahoraga_top_min.vhd) exposes `INT_IMEM_EN` and `INT_DMEM_EN` toggles for internal BRAM templates ([mem_imem.vhd](rtl/mem/mem_imem.vhd), [mem_dmem_tdp.vhd](rtl/mem/mem_dmem_tdp.vhd)) or raw external bus attachment

---

## Size and Performance

Verified across **9 compute + 4 adaptation workloads** in GHDL lockstep simulation (`Mahoraga v0.5.1`), **Vivado 2024.1** OOC P&R (`xc7a100tcsg324-1`), and real **Nexys A7-100T** silicon (JTAG VIO @ **50.00 MHz**):

- **Vivado 2024.1 Post-P&R (`Mahoraga v0.5.1` `mahoraga_core`):** **8,012 Slice LUTs** (`7,924` logic + **`88` LUTRAMs**), **1,554 FFs**, **4 `DSP48E1`**, **`102.50 MHz`** (`WNS = +0.120 ns`, **`3.49×`** over `v0.3`'s `29.36 MHz`), `0.103 W` total (`0.019 W` dynamic).
- **Divine General Adaptation Arena (Nexys A7-100T @ 50.00 MHz, 12/12 Silicon PASS):** `proto_can_codec` = **122,742 cyc** (`0x1D23AD72`), `proto_manchester_hdlc` = **33,388 cyc** (`0xDEA6A4D1`), `proto_quad_wire_uart_spi` = **3,709 cyc** (`0x4C99E9B5`, **4.74×** vs. `PicoRV32` / **6.35×** vs. `NEORV32` on silicon, and **36.06 µs** @ `102.50 MHz` beating `VexRiscv`), and `emu_rv32i_guest` = **62,893 cyc** (`0xFB03B709`, **`CPI_emu = 34.27`**, **613.47 µs** @ `102.50 MHz` — beating **`NaxRiscv OoO`** `36.56` / `672.36 µs`, `CV32A6` `57.91`, `VexRiscv` `68.26`, `PicoRV32` `204.55`, and `NEORV32` `247.00` in `CPI_emu`, wall-clock µs, and ADP!).
- **OpenASIP `tcecc` Compiled-C (`v0.5`, 18/18 PASS):** `C + Intrinsics` achieves `bitmanip_wire` = **5,298 cyc** (`55.66 µs`, **3.71×** faster than `NaxRiscv` OoO), `swar_pixel_blend` = **1,383 cyc** (`14.53 µs`, **1.42×** faster than `NaxRiscv` OoO), `crypto_chacha` = **653 cyc** (`6.86 µs`), and beats **`CV32A6`** in both wall-clock µs and ADP on **9/9 workloads**.
- **Nexys A7-100T Silicon (`v0.4` @ 50.00 MHz, 5/5 PASS):** `scalar_control` = **992 cyc** (`19.84 µs`), `bitmanip_wire` = **11,299 cyc** (`225.98 µs`), `swar_pixel_blend` = **2,322 cyc** (`46.44 µs`), `int8_gemm8x8` = **7,662 cyc** (`153.24 µs`), `fp32_matmul8x8` = **101,052 cyc** (`2,021.04 µs`).
- **Cycle Speedup vs. Scalar RV32IM (`PicoRV32` / `NEORV32`):** **1.07×–1.60×** (`scalar_control`), **9.00×–15.54×** (`bitmanip_wire`), **8.46×–20.96×** (`swar_pixel_blend`), **2.50×–4.91×** (`crypto_chacha`), **2.23×–3.19×** (`fp32_matmul8x8` bit-bang IEEE-754). On `int8_gemm32x32`, Mahoraga beats `NEORV32`/`PicoRV32` by **4.77×–6.85×**, while `GEMMrv32`'s dedicated 8×8 systolic CFS wins by **2.17×**.
- **RV32IM Software Emulator ([rv32i_emu.s](sw/emulators/rv32i_emu.s)):** Runs GCC `-O2` `scalar_control` to exact `0x5E26A02F` in **23,944 host cycles** (**65.60 HCPI**).
- **OpenASIP (`tcecc 2.2-pre`) C Compiler Bridge:** **9/9 workloads PASS** bit-exact in both Plain C (`-O3`) and `C + Intrinsics` (`-O3 -D__MAHORAGA__=1`), plus `smoke_c.c` (14 cyc, `0x9369B4BD`) and `intrinsics_c.c` (49 cyc, `0x651B7FA4`) — with `C + Intrinsics` beating hand-tuned `.s` on `crypto_chacha` (**719** vs. 762 cyc), `swar_pixel_blend` (**1,713** vs. 2,312 cyc), and `bitmanip_wire` (**4,858** vs. 11,289 cyc), and `mhg_dot8` cutting `int8_gemm32x32` by **2.50×** (`851k -> 340k` cyc). See [sw/compiler/README.md](sw/compiler/README.md) and [docs/ppa_arena.md](docs/ppa_arena.md).
- **Big-Core Linux-Class Arena (`VexRiscv` / `CV32A6` / `NaxRiscv`, Vivado 2024.1 OOC):** `VexRiscv` (`1,859` LUTs, `115.64 MHz`) dominates general-purpose scalar ADP and `NaxRiscv` OoO (`13,002` LUTs, `99.77 MHz`) leads wall-clock µs on 7/9 workloads, while `Mahoraga v0.4` (`C + Intrinsics`) **beats all 3 Linux-class cores** in wall-clock latency on `bitmanip_wire` (`57.01 µs`, **3.63×** vs. `NaxRiscv`, #1 ADP overall) and `swar_pixel_blend` (`20.10 µs`), and beats `CV32A6` (`18,878` LUTs, `38.22 MHz`) in ADP on **9/9 workloads**.

See [docs/ppa_arena.md](docs/ppa_arena.md) for the complete MCU + Linux-class tables, hierarchical LUT breakdown, and Area-Delay Product analysis.

---

## Getting Started

### Documentation
- [Architecture Specification](docs/mahoraga_spec.md) — TTA-SWAR execution model, FUs, RF, and `v1+` exception hooks
- [128-Bit Bundle Encoding & Socket Map](docs/encoding.md) — bitfields, `FMT=00/01/10`, per-bus socket tables, trigger contracts
- [PPA Fighting Arena Report](docs/ppa_arena.md) — 9-workload benchmark suite, Vivado 2024.2 P&R, and Nexys A7-100T silicon results
- [OpenASIP Compiler Bridge](sw/compiler/README.md) — `.adf`/`.opp`/`.idf` generation, `tcecc` flow, and `.tpef` lowering

### Quickstart
```bash
make test           # Assemble & run test_smoke.s + test_hardening.s in GHDL vs Golden Sim
make test-generics  # Elaborate all 6 generic configurations (including XLEN=64)
make arena-sim      # Run 4-core cycle-accurate performance arena
make arena-synth    # Run 4-core Xilinx 7-series Yosys synthesis arena
make compiler-gen   # Parse mahoraga_pkg.vhd -> emit OpenASIP .adf/.opp/.idf/.json
make compiler-check # Validate XML & invoke tcecc if installed
make bench-host     # Compile & run sw/benchmarks/bench_suite.c natively on host
make clean          # Remove build artifacts
```

### Roadmap
- **`v0` (Current):** Single-context TTA-SWAR core (`v0.5.1` @ `102.50 MHz`: native `BOOL_RF`, split `RF_A`/`RF_B` `4R/2W` LUTRAM, 2-stage `PEXT`, 2-stage 4-DSP multiplier, iterative radix-2 divider, TDP BRAM templates), 128-bit uncompressed bundles, GHDL lockstep, OpenASIP bridge, Nexys A7-100T silicon signoff.
- **`v1`:** 1-cycle commit/squash stage + CSR context window (`0x40..0x5F`) for precise `LSU`/MMU page faults & compressed bundles.
- **`v2–v3`:** Hardware MMU (`FU_MMU_EN`), `FU_AMO_EN`, and Linux/Buildroot bring-up (`sw/os/`).

---

## Contributing

Contributions are welcome! Please see [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request. Licensed under the **Apache License 2.0** ([LICENSE](LICENSE)).

<a href="https://github.com/The-Silis-Foundation/mahoraga128/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=The-Silis-Foundation/mahoraga128" />
</a>
