<p align="center">
  <img src="docs/figures/MahoragaBanner.png" alt="Mahoraga TTA-SWAR Processor Banner" width="680">
</p>

# The Mahoraga TTA-SWAR Processor

[![Architecture Spec](https://img.shields.io/badge/Architecture%20Spec-Markdown-ffbd00?longCache=true&style=flat&colorA=273274)](docs/mahoraga_spec.md)
[![128-bit Encoding](https://img.shields.io/badge/128--bit%20Encoding-Markdown-ffbd00?longCache=true&style=flat&colorA=273274)](docs/encoding.md)
[![Benchmarks & PPA](https://img.shields.io/badge/Benchmarks%20%26%20PPA-Markdown-ffbd00?longCache=true&style=flat&colorA=273274)](docs/benchmarks.md)
[![Compiler Guide](https://img.shields.io/badge/Compiler%20Guide-Markdown-ffbd00?longCache=true&style=flat&colorA=273274)](sw/compiler/README.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg?longCache=true&style=flat)](LICENSE)
\
[![CI](https://github.com/The-Silis-Foundation/mahoraga128/actions/workflows/ci.yml/badge.svg)](https://github.com/The-Silis-Foundation/mahoraga128/actions/workflows/ci.yml)
![VHDL-2008](https://img.shields.io/badge/HDL-VHDL--2008-2ea44f?longCache=true&style=flat-square)
![Vendor Independent](https://img.shields.io/badge/Portability-Vendor--Independent-2ea44f?longCache=true&style=flat-square)
![TTA-SWAR](https://img.shields.io/badge/Architecture-TTA--SWAR-2ea44f?longCache=true&style=flat-square)

**Mahoraga** is a customizable, platform-independent **Transport Triggered Architecture (TTA)** processor with native **SWAR (SIMD Within A Register)** support, written in **100% vendor-independent VHDL-2008**. Rather than hardcoding foreign-ISA decoders in hardware, Mahoraga exposes coarse-grained functional units (`ALU_SWAR`, `SHIFT_PERM`, `MUL_DIV`, `LSU`, `GCU`) over a parameterized flat transport-bus fabric, enabling high-ILP signal processing, deterministic bit-banged timing, and software-defined guest ISA emulation from a single self-contained core.

```mermaid
%%{init: {'flowchart': {'curve': 'stepAfter'}}}%%
flowchart TB
    IMEM["External IMEM\n(imem_req / imem_rsp)"]
    IF["Bundle Fetch & Decode\n(128-bit TTA-SWAR)"]
    BUS["Flat Transport Bus Fabric\n(Parameterized N Buses)"]

    IMEM <--> IF --> BUS

    subgraph FUs["Registered Functional Units & Split-Bank RF"]
        direction TB
        RF["Split RF_A / RF_B\n(2x32xXLEN, 4R/2W) + BOOL_RF"]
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

- [x] **100% vendor-independent VHDL-2008:** zero Xilinx, Altera/Intel, Gowin, or ASIC vendor primitives, macros, or board wrappers inside the repository
- [x] **Strictly memory-free core boundary:** clean `imem_req_t`/`imem_rsp_t` and `dmem_req_arr_t`/`dmem_rsp_arr_t` records with `ready`/`err` backpressure stalls
- [x] **Parameterized transport fabric:** configurable `XLEN`, `NUM_BUSES`, FU multiplicities, and `bus_mask_t` socket pruning with strictly registered FU boundaries
- [x] **Native SWAR & bit-manipulation:** global `LANE` (`1×32`, `2×16`, `4×8`) partitioning, saturating arithmetic, 2-stage `PEXT`, `BEXT`/`BINS`, `ZIP`/`UNZIP`, `CLZ`, `POPCNT`, `DOT`
- [x] **Software-adaptable register indexing:** runtime packed 5-bit `RF_IND` indirect indexing on `RF_A`, `CSR_RF_SINK` zero-register suppression, and `GCU.TBL_JUMP` dispatch
- [x] **Cycle-exact verification:** GHDL (`--std=08`) vs. Python golden simulator lockstep (`test_smoke.s` 56 cyc, `test_hardening.s` 254 cyc, 6/6 generic sweep incl. `XLEN=64`), random `IMEM`/`DMEM` stall stress, and 0-cycle-jitter real-time timing tests
- [x] **Open-source compiler & tooling:** table-driven assembler, golden simulator with `--profile` utilization heatmap, and OpenASIP (`tcecc`) bridge

### Ecosystem

- :white_check_mark: **GHDL (`--std=08`) Lockstep & Stress Tests:** `make test`, `make test-generics`, `make test-stalls`, and `make test-realtime` verify cycle-exact execution, backpressure stall safety, and deterministic edge timing.
- :gear: **Assembler, Simulator & Diff Tools:** [mahoraga_asm.py](tools/asm/mahoraga_asm.py), [mahoraga_sim.py](sim/golden/mahoraga_sim.py), [trace_diff.py](tools/trace_diff.py), and [check_realtime.py](tools/check_realtime.py).
- :wrench: **OpenASIP (`tcecc`) Compiler Bridge:** [idf_compiler_maker.py](sw/compiler/idf_compiler_maker.py) parses [mahoraga_pkg.vhd](rtl/core/mahoraga_pkg.vhd) to emit `.adf`/`.opp`/`.idf`, paired with [mahoraga_intrinsics.h](sw/compiler/mahoraga_intrinsics.h) and [openasip.Dockerfile](tools/docker/openasip.Dockerfile).
- :bar_chart: **Benchmarks & Implementation Evaluation:** complete workload tables, reference baseline comparisons, FPGA utilization, and hardware validation notes are documented in [docs/benchmarks.md](docs/benchmarks.md).
- :recycle: **Software Guest Emulation:** [rv32i_emu.s](sw/emulators/rv32i_emu.s) and [adapt_rv32i_emu.s](sw/benchmarks/adapt_rv32i_emu.s) execute guest RV32I binaries in pure software without any hardware foreign-ISA decoder.
- :label: **Release History:** documented in [CHANGELOG.md](CHANGELOG.md).

---

## Features

**Core & Parameterized Transport Fabric ([mahoraga_core.vhd](rtl/core/mahoraga_core.vhd), [mahoraga_pkg.vhd](rtl/core/mahoraga_pkg.vhd))**
- **Parameterized Generics:** `XLEN` (`32` default, verified to `64`), `NUM_BUSES` (`8` default, scalable to `10`/`12`), `INST_WIDTH = 128`, and per-socket `bus_mask_t` bitmasks so unused FUs or pruned bus links generate zero hardware via `if ... generate`
- **FU Multiplicity & Feature Enables:** `N_ALU_SWAR`, `N_SHIFT_PERM`, `N_MUL_DIV`, `N_LSU`, `N_GCU`, `FU_DIV_EN`, `RF_INDIRECT_EN`, plus compile-time hooks (`SWAR_NIBBLE_EN`, `FU_AMO_EN`, `FU_MMU_EN`, `FU_FPU_F_EN`, `FU_FPU_D_EN`, `FU_TIMED_IO_EN`)
- **128-Bit Bundle Formats:** `FMT=00` (6-bus + 21b IMM), `FMT=01` (all buses + 4-entry constant LUT `{0, 1, 4, -1}`), `FMT=10` (5-bus incl. `LSU1` + 32b IMM)
- **Control Flow & Predication:** 3-bit per-move guards (`ALWAYS`, `Z`, `NZ`, `B0`, `NB0`, `ANY`, `NB1`, `B1`) backed by a 2-entry `BOOL_RF` and hardware `REPEAT` loops (1–16 iterations)

**Coarse-Grained Functional Units** *(default configuration: `N_ALU_SWAR=2`, `N_SHIFT_PERM=1`, `N_MUL_DIV=1`, `N_LSU=2`, `N_GCU=1`)*
- **`ALU_SWAR`** ([fu_alu_swar.vhd](rtl/core/fu_alu_swar.vhd), `N_ALU_SWAR`): `ADD`, `SUB`, `ADD_SAT`, `SUB_SAT`, `MIN`, `MAX`, `AND`, `OR`, `XOR`, `NOT`, `CMP_EQ`, `CMP_LTU`, `CMP_LTS`, `CMP_GTU`, `CMP_GTS`, `SELECT_MASK` across `1×32`, `2×16`, or `4×8` lanes
- **`SHIFT_PERM`** ([fu_shift_perm.vhd](rtl/core/fu_shift_perm.vhd), `N_SHIFT_PERM`): partitioned barrel shifts/rotates (`SLL`, `SRL`, `SRA`, `ROL`, `ROR`), `BEXT`, `BINS`, 2-stage pipelined mask-driven `PEXT`, `BSWAP`, `SHUFFLE`, `ZIP`, `UNZIP`, `POPCNT`, `CLZ`, `FIRST_MATCH`
- **`MUL_DIV`** ([fu_mul_div.vhd](rtl/core/fu_mul_div.vhd), `N_MUL_DIV`, `FU_DIV_EN`): 2-stage pipelined 4-DSP `(XLEN+1)×(XLEN+1)` multiplier (`MUL`, `MULH`, `MULHU`, `MULHSU`, `MAC`, `DOT`, 3-cycle latency / 1 op/cycle) + non-trapping iterative radix-2 `DIV`/`DIVU`/`REM`/`REMU`
- **`LSU`** ([fu_lsu.vhd](rtl/core/fu_lsu.vhd), `N_LSU`): `LD_B/BU/H/HU/W` and `ST_B/H/W` (`LD_D`/`ST_D` at `XLEN=64`) with deterministic `LSU0` write priority and sticky `CSR_STATUS.LSU_WCOLL`
- **`GCU`** ([fu_gcu.vhd](rtl/core/fu_gcu.vhd), `N_GCU`): PC, `JUMP`, `CALL`, `TBL_BASE`/`TBL_JUMP`, `REPEAT`, `CSR_STATUS`, `CSR_FLAGS`, `CSR_RF_SINK`, and read-only `MFEAT` discovery CSRs

**Split-Bank Register File ([rf_shared.vhd](rtl/core/rf_shared.vhd))**
- Dual independent `32×XLEN` `2R/1W` banks (`RF_A` `r0..31` with `RF_INDIRECT_EN`, `RFW0`; `RF_B` `r32..63` direct-only, `RFW1` → total `4R/2W`), inferred as distributed LUTRAM on FPGA targets
- Optional `RF_INDIRECT_EN` packed 5-bit-per-port `RF_IND` indirect addressing (`RFW0`, `RFR0..1` on `RF_A`) and configurable `CSR_RF_SINK` zero-register suppression

**Memory Subsystem (`rtl/mem/`, `rtl/soc/`)**
- [mahoraga_top_min.vhd](rtl/soc/mahoraga_top_min.vhd) provides `INT_IMEM_EN` and `INT_DMEM_EN` toggles for vendor-agnostic memory templates ([mem_imem.vhd](rtl/mem/mem_imem.vhd), [mem_dmem_tdp.vhd](rtl/mem/mem_dmem_tdp.vhd)) or external bus attachment.

---

## Implementation Summary (`Mahoraga v0.5.1`)

Standalone out-of-context synthesis and place-and-route results for `mahoraga_core` (`XLEN=32`, `NUM_BUSES=8`, default FU configuration) on `xc7a100tcsg324-1` (**Vivado 2024.1 OOC**):

| Metric | Value | Notes |
| :--- | :---: | :--- |
| **Slice LUTs** | **8,012** | `7,924` logic + `88` distributed LUTRAM |
| **Slice FFs** | **1,554** | Split `RF_A`/`RF_B` uses LUTRAM, not FFs |
| **`DSP48E1`** | **4** | Shared `(XLEN+1)×(XLEN+1)` pipelined multiplier |
| **Block RAM** | **0** | Memory-free core boundary (`rtl/core/`) |
| **Achieved $f_{\text{max}}$** | **102.50 MHz** | `WNS = +0.120 ns` (`target = 101.25 MHz`) |
| **Power (est.)** | **0.103 W** | `0.019 W` dynamic, `0.084 W` static (vectorless) |

> *Note: The OOC figures above were captured prior to the `v0.5.1` `stall_i` pipeline-gating and `gcu_redirect` overlap fix in `rtl/core/`. For complete benchmark workloads, real-time determinism tests, stall-stress results, and reference baseline evaluations, see [docs/benchmarks.md](docs/benchmarks.md).*

---

## Getting Started

### Documentation
- [Architecture Specification](docs/mahoraga_spec.md) — TTA-SWAR execution model, FUs, RF, and `v1+` exception hooks
- [128-Bit Bundle Encoding & Socket Map](docs/encoding.md) — bitfields, `FMT=00/01/10`, per-bus socket tables, trigger contracts
- [Benchmarks & Implementation Evaluation](docs/benchmarks.md) — workload tables, reference baselines, stall-stress & real-time tests, FPGA utilization
- [OpenASIP Compiler Bridge](sw/compiler/README.md) — `.adf`/`.opp`/`.idf` generation, `tcecc` flow, and `.tpef` lowering
- [Changelog](CHANGELOG.md) — release history and architectural milestones

### File List
- [rtl/file_list.txt](rtl/file_list.txt) / [rtl/file_list.f](rtl/file_list.f) — explicit VHDL-2008 compilation order (core, memory templates, minimal SoC top)

### Quickstart
```bash
make test           # Assemble & run test_smoke.s + test_hardening.s in GHDL vs Golden Sim
make test-generics  # Elaborate all 6 generic configurations (including XLEN=64)
make test-stalls    # Random IMEM/DMEM backpressure stall-stress verification
make test-realtime  # 0-cycle-jitter VGA 640x480@60Hz & WS2812B 800kHz timing checks
make eval-sim       # Run cycle-accurate baseline evaluation suite
make eval-synth     # Run Xilinx 7-series Yosys synthesis evaluation
make compiler-gen   # Parse mahoraga_pkg.vhd -> emit OpenASIP .adf/.opp/.idf/.json
make compiler-check # Validate XML & invoke tcecc if installed
make bench-host     # Compile & run sw/benchmarks/bench_suite.c natively on host
make clean          # Remove build artifacts
```

### Roadmap
- **`v0.5.1` (Current):** Single-context TTA-SWAR core (native `BOOL_RF`, split `RF_A`/`RF_B` `4R/2W` LUTRAM, 2-stage `PEXT`, 2-stage 4-DSP multiplier, iterative radix-2 divider, `stall_i` backpressure safety, TDP BRAM templates), 128-bit bundles, GHDL lockstep, OpenASIP bridge, and real-time timing tests.
- **`v1`:** 1-cycle commit/squash stage + CSR context window (`0x40..0x5F`) for precise `LSU`/MMU page faults & compressed bundles.
- **`v2–v3`:** Hardware MMU (`FU_MMU_EN`), `FU_AMO_EN`, and Linux/Buildroot bring-up (`sw/os/`).

---

## Contributing

Contributions are welcome! Please review [CONTRIBUTING.md](CONTRIBUTING.md) and our [Code of Conduct](CODE_OF_CONDUCT.md) before opening a pull request. Licensed under the **Apache License 2.0** ([LICENSE](LICENSE)).

<a href="https://github.com/The-Silis-Foundation/mahoraga128/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=The-Silis-Foundation/mahoraga128" />
</a>
