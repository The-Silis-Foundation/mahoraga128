<p align="center">
  <img src="docs/figures/MahoragaBanner.png" alt="Mahoraga128 TTA-SWAR Processor Banner" width="680">
</p>

# The Mahoraga128 Scalable TTA-SWAR Processor

[![LLVM / Clang-24](https://img.shields.io/badge/Compiler-llvm--mahoraga128-0969da?style=flat-square&logo=llvm)](https://github.com/The-Silis-Foundation/llvm-mahoraga128)
[![Linux 7.4 Kernel](https://img.shields.io/badge/Linux-7.4.0--rc7--mahoraga64-238636?style=flat-square&logo=linux)](https://github.com/The-Silis-Foundation/mahoraga128-linux)
[![OpenASIP Bare-Metal](https://img.shields.io/badge/Bare--Metal-mahoraga128--openasip-8957e5?style=flat-square&logo=github)](https://github.com/The-Silis-Foundation/mahoraga128-openasip)
[![psABI Spec](https://img.shields.io/badge/psABI-Spec-ffbd00?style=flat-square&colorA=273274)](docs/abi_mahoraga64.md)
[![128 MiB Budget](https://img.shields.io/badge/128%20MiB%20Budget-Docs-ffbd00?style=flat-square&colorA=273274)](docs/memory_budget_128mb.md)
[![Lane ABI](https://img.shields.io/badge/Lane%20ABI-Spec-ffbd00?style=flat-square&colorA=273274)](docs/abi_mahoraga_lane.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg?style=flat-square)](LICENSE)
\
[![CI](https://github.com/The-Silis-Foundation/mahoraga128/actions/workflows/ci.yml/badge.svg)](https://github.com/The-Silis-Foundation/mahoraga128/actions/workflows/ci.yml)
![ISA](https://img.shields.io/badge/ISA-Mahoraga64%20TTA--SWAR-2ea44f?style=flat-square)
![ELF](https://img.shields.io/badge/ELF-EM__MAHORAGA%20(0x4D48)-d29922?style=flat-square)
![MMU](https://img.shields.io/badge/MMU-Sv39%20%2F%20Sv32-238636?style=flat-square)
![OS](https://img.shields.io/badge/OS-Linux%207.4.0--rc7%20%2B%20musl%201.2.5%20%2B%20BusyBox%201.36.1-d29922?style=flat-square)
![Lockstep](https://img.shields.io/badge/Lockstep-GHDL%201%3A1%20Verified-2ea043?style=flat-square)

**Mahoraga128** is a customizable, **100% vendor-independent VHDL-2008 Transport Triggered Architecture (TTA)** processor family with native **SWAR (SIMD Within A Register)** support. Rather than hardcoding fixed RISC decoders, Mahoraga exposes coarse-grained functional units (`ALU_SWAR`, `SHIFT_PERM`, `MUL_DIV`, `LSU`, `GCU`) over a parameterized flat transport-bus fabric—scaling from a **4.5k-LUT deterministic MCU** (`XLEN=32`, 4-bus, 64-bit bundles) up to a **64-bit `Sv39` Linux-capable CPU** compiled with a native **LLVM/Clang-24** backend and running **static `musl-1.2.5` + `BusyBox 1.36.1`** on **Linux `7.4.0-rc7`**.

```mermaid
%%{init: {'flowchart': {'curve': 'stepAfter'}}}%%
flowchart TB
    IMEM["External IMEM\n(imem_req / imem_rsp)"]
    IF["Bundle Fetch & Decode\n(64-bit / 128-bit TTA-SWAR)"]
    BUS["Flat Transport Bus Fabric\n(NUM_BUSES = 4 | 8)"]

    IMEM <--> IF --> BUS

    subgraph FUs["Registered Functional Units & Split-Bank RF"]
        direction TB
        RF["Split RF_A / RF_B\n(2x32xXLEN, 4R/2W) + BOOL_RF"]
        ALU["ALU_SWAR\n(Scalar & SWAR)"]
        SHF["SHIFT_PERM\n(PEXT, BEXT, CLZ)"]
        MUL["MUL_DIV\n(MUL, MAC, DIV)"]
        LSU["LSU\n(LD/ST, LR/SC)"]
        GCU["GCU & CSRs\n(PC, REPEAT, Traps, MARCH_CFG)"]
        MMU["MMU (Optional)\n(Sv32 / Sv39 + L0/L1 TLB)"]
    end

    BUS <--> RF
    BUS <--> ALU
    BUS <--> SHF
    BUS <--> MUL
    BUS <--> LSU
    BUS <--> GCU
    LSU <--> MMU

    DMEM["External DMEM\n(dmem_req / dmem_rsp)"]
    MMU <--> DMEM
```

---

## Index

- [Key Highlights](#key-highlights)
- [Ecosystem](#ecosystem)
- [Features](#features)
  - [CPU Core & Transport Fabric](#cpu-core--transport-fabric)
  - [Memories, Caches & MMU](#memories-caches--mmu)
  - [Timers, Interrupts & I/O](#timers-interrupts--io)
  - [Software & Verification](#software--verification)
- [Area Usage, Maximal Frequency & Footprint](#area-usage-maximal-frequency--footprint)
  - [Vivado 2024.1 OOC Synthesis & P&R (`xc7a100tcsg324-1`)](#vivado-20241-ooc-synthesis--pr-xc7a100tcsg324-1)
  - [Live Nexys A7-100T Silicon Verification (`50.00 MHz`)](#live-nexys-a7-100t-silicon-verification-5000-mhz)
  - [Linux 7.4 + BusyBox 1.36.1 Memory Footprint](#linux-74--busybox-1361-memory-footprint)
- [Dependencies & Getting Started](#dependencies--getting-started)
  - [Host Dependencies](#host-dependencies)
  - [Regression & 1:1 GHDL Lockstep Verification](#regression--11-ghdl-lockstep-verification)
  - [Running Native Linux 7.4.0-rc7 + BusyBox 1.36.1](#running-native-linux-740-rc7--busybox-1361)
  - [Building the Toolchains & OS from Source](#building-the-toolchains--os-from-source)
- [CPU Parametrization & VHDL Instantiation](#cpu-parametrization--vhdl-instantiation)
  - [Top-Level Generics (`mahoraga_core`)](#top-level-generics-mahoraga_core)
  - [SoC Wrapper Generics (`mahoraga_linux_soc`)](#soc-wrapper-generics-mahoraga_linux_soc)
  - [VHDL-2008 Instantiation Example](#vhdl-2008-instantiation-example)
  - [Clock & Reset Architecture](#clock--reset-architecture)
- [Mahoraga128 Architecture & Functional Unit Reference](#mahoraga128-architecture--functional-unit-reference)
  - [TTA Execution Model & Bundle Encoding](#tta-execution-model--bundle-encoding)
  - [SoC Address Map (`mahoraga_linux_soc`)](#soc-address-map-mahoraga_linux_soc)
  - [Global Control Unit (`GCU`)](#global-control-unit-gcu)
  - [Register Files (`RF_A`, `RF_B`, `BOOL_RF`)](#register-files-rf_a-rf_b-bool_rf)
  - [`ALU_SWAR`](#alu_swar)
  - [`SHIFT_PERM`](#shift_perm)
  - [`MUL_DIV`](#mul_div)
  - [`LSU`](#lsu)
  - [MMU (`Sv32` / `Sv39`)](#mmu-sv32--sv39)
  - [CSR Unit & `MARCH_CFG0..3`](#csr-unit--march_cfg03)
  - [Split/Merge SMT (`G_SMT_EN`)](#splitmerge-smt-g_smt_en)
  - [SoC Peripherals (`CLINT`, `PLIC`, `UART 16550A`, `SYSCON`)](#soc-peripherals-clint-plic-uart-16550a-syscon)
- [Extending the Processor](#extending-the-processor)
  - [How to Add a Custom Functional Unit (FU)](#how-to-add-a-custom-functional-unit-fu)
  - [How to Add a New CSR](#how-to-add-a-new-csr)
- [Documentation Index](#documentation-index)
- [Roadmap](#roadmap)
- [Contributing & License](#contributing--license)

---

## Key Highlights

- [x] **100% vendor-independent VHDL-2008:** zero Xilinx, Altera/Intel, Gowin, or ASIC primitives inside `mahoraga128`
- [x] **Strictly memory-free core boundary:** clean `imem_req_t`/`imem_rsp_t` and `dmem_req_arr_t`/`dmem_rsp_arr_t` records with `ready`/`err` backpressure stalls
- [x] **Zero-overhead generic gating:** `G_PRIV_EN`, `G_MMU_EN`, `G_CACHE_EN`, `G_ATOMIC_EN`, `G_BP_EN`, and `G_SMT_EN` all default to `false` (0 extra LUTs on compact builds)
- [x] **Native LLVM/Clang-24 & LLD backend:** `mahoraga64-unknown-linux-musl` (`EM_MAHORAGA 0x4D48`), compiling upstream Linux `7.4.0-rc7`, `musl-1.2.5`, and `BusyBox 1.36.1`
- [x] **Real `Sv39` Linux `7.4.0-rc7` + interactive `BusyBox 1.36.1` `ash`:** full `ls`, `ps`, `free`, pipes, `/proc/cpuinfo`, `/proc/self/maps`, clean `poweroff`/`reboot`
- [x] **Bare-metal OpenASIP / TCE co-design flow:** standalone parameterized ADF/OPP/IDF generator and OSAL plugin in `mahoraga128-openasip`
- [x] **1:1 GHDL ↔ Fast-Sim lockstep verification:** `make test-fast64` verifies `XLEN=64`, `G_BUNDLE_W=64` cycle-for-cycle (70/70 valid bundles)

---

## Ecosystem

| Repository | Role | Branch | Status |
| :--- | :--- | :--- | :--- |
| **[`mahoraga128`](https://github.com/The-Silis-Foundation/mahoraga128)** | Vendor-independent VHDL-2008 RTL, fast C simulator, assembler, GHDL lockstep tests, `musl` overlay, specs | `main` | Active (`make test-fast64` 1:1 PASS) |
| **[`llvm-mahoraga128`](https://github.com/The-Silis-Foundation/llvm-mahoraga128)** | Native LLVM/Clang-24 + LLD backend (`mahoraga64-unknown-linux-musl`, `EM_MAHORAGA 0x4D48`) | `mahoraga/main` | Active (5/5 FileCheck tests PASS) |
| **[`mahoraga128-linux`](https://github.com/The-Silis-Foundation/mahoraga128-linux)** | Native `arch/mahoraga` Linux `7.4.0-rc7` kernel (`CONFIG_MMU=y`, `Sv39`, `serial8250`, full syscalls) | `mahoraga/main` | Active (8-command `BusyBox` gate PASS) |
| **[`mahoraga128-openasip`](https://github.com/The-Silis-Foundation/mahoraga128-openasip)** | Bare-metal OpenASIP / TCE compiler bridge, ADF/OPP/IDF generator, and OSAL definitions | `main` | Active (early TTA co-design & bare-metal) |

---

## Features

### CPU Core & Transport Fabric
- **Scalable Datapath:** `XLEN` (`32` default, verified at `64`), `NUM_BUSES` (`8` default, `4` for compact/64-bit Linux builds), `G_BUNDLE_W` (`128` or `64`), `G_ALU_LATENCY` (`1` or `2`).
- **Dual-Bank Register File (`rf_shared.vhd`):** Split `RF_A` (`r0..31`, `2R/1W`, optional `RF_INDIRECT_EN`, `RFW0`) + `RF_B` (`r32..63`, `2R/1W`, `RFW1`) → total `4R/2W` LUTRAM + 2-entry `BOOL_RF` predicate registers.
- **Control & Predication:** 3-bit per-move guards (`ALWAYS`, `Z`, `NZ`, `B0`, `NB0`, `ANY`, `NB1`, `B1`), hardware `REPEAT` loops (1–16 iterations), optional BTB branch prediction (`G_BP_EN`, `G_BTB_ENTRIES=64`).
- **Privilege & Traps (`G_PRIV_EN`):** M/S/U privilege rings (`11`/`01`/`00`), trap delegation (`medeleg`/`mideleg`), supervisor CSRs (`sstatus`, `stvec`, `sepc`, `scause`, `stval`, `sscratch`, `satp`).
- **Split/Merge SMT (`G_SMT_EN`):** Live `IFETCH1` second instruction-fetch port (`imem1_*`), `u_smt` arbiter/controller (`smt_ctrl.vhd`, `smt_arbiter.vhd`), controlled via `CSR_SMT_MODE` (`0x4E`).

### Memories, Caches & MMU
- **MMU (`G_MMU_EN`):** Hardware 3-level page-table walker (`mmu_sv32.vhd` for `XLEN=32`, `mmu_sv39.vhd` for `XLEN=64`), `G_TLB_ENTRIES=16`, L0/L1 TLB with `eff_addr_reg` & L0 permission pre-decode, `SFENCE.VMA`.
- **Optional Caches (`G_CACHE_EN`):** Parameterized `cache_icache.vhd` (`G_ICACHE_KB=4`) and `cache_dcache.vhd` (`G_DCACHE_KB=4`).
- **Atomics (`G_ATOMIC_EN`):** Reservation-based `LR.W`/`SC.W` and `LR.D`/`SC.D`.
- **Memory Templates (`rtl/mem/`):** Vendor-independent `mem_imem.vhd` and byte-write TDP `mem_dmem_tdp.vhd`.

### Timers, Interrupts & I/O
- **CLINT (`rtl/soc/clint.vhd`):** 64-bit `mtime` (`0x1100_BFF8`) and `mtimecmp` (`0x1100_4000`) driving `irq_timer_i`.
- **PLIC (`rtl/soc/plic.vhd`):** External interrupt controller (`0x0C00_0000` in fast-sim Linux map) routing UART RX/TX IRQ 1.
- **8250 / 16550A UART (`rtl/soc/uart_8250.vhd`):** `THR`/`RBR`, `IER`, `IIR` (`RDA=0x04` outranking `THRI=0x02`), `LCR`, `MCR`, `LSR` at `0x1000_0000`.
- **SYSCON:** Write `0x5555` for clean poweroff/halt, `0x7777` for reboot (`0x1110_0000`).

### Software & Verification
- **Native LLVM/Clang-24 & LLD:** Full C/C++ compilation (`SelectionDAG`, inline asm, `va_arg`, `DYNAMIC_STACKALLOC`, callee-saved `s0..s11`, VLA epilogue fix).
- **Static Userspace Overlay (`sw/userspace/`):** Portable `musl-1.2.5` arch overlay + `BusyBox 1.36.1` (`ash` + coreutils) build script.
- **Fast C Simulator (`sim/fast/mahoraga64_fast_sim.c`):** Boots `vmlinux` with `Sv39`, CLINT, PLIC, 16550A UART, and `SYSCON`.
- **GHDL Lockstep Harness (`sim/tb/tb_mahoraga.vhd`):** Cycle-by-cycle verification, stall stress, real-time determinism, and generic sweep tests.

---

## Area Usage, Maximal Frequency & Footprint

### Vivado 2024.1 OOC Synthesis & P&R (`xc7a100tcsg324-1`)

All figures below are measured directly from repository RTL in **Vivado 2024.1 OOC** (`G_CACHE_EN=false`; see [docs/benchmarks.md](docs/benchmarks.md) for full critical-path breakdowns and reference baseline comparisons):

| Configuration / Tier | Generics | Slice LUTs (Logic / LUTRAM) | Slice FFs | `DSP48E1` | BRAM | Achieved $f_{\max}$ (WNS) | Power (Tot / Dyn) |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`tierA_pico_b64`** | `XLEN=32`, `4B/1ALU/1LSU/0MUL`, `64b`, `Lat=2`, optional off | **4,526** (`4,438` / `88`) | **788** | **0** | 0 | **102.99 MHz** (`+0.182 ns`) | 0.098 W / 0.014 W |
| **`Mahoraga v0.5.1`** | `XLEN=32`, `8B/2ALU/2LSU/1MUL`, `128b`, `Lat=2`, bare core | **8,012** (`7,924` / `88`) | **1,554** | 4 | 0 | **102.50 MHz** (`+0.120 ns`) | 0.103 W / 0.019 W |
| **`tierB_linux_lat2_b64`** | `XLEN=32`, `4B/1ALU/1LSU/1MUL`, `64b`, `Lat=2`, `PRIV+MMU(Sv32)+ATOMIC+BP` | **7,613** (`7,341` / `272`) | **3,069** | 4 | 0 | **66.76 MHz** (`+0.045 ns`) | 0.093 W / 0.009 W |
| **`tierC_linux_lat2`** | `XLEN=32`, `8B/2ALU/2LSU/1MUL`, `128b`, `Lat=2`, `PRIV+MMU(Sv32)` | **9,591** (`9,503` / `88`) | **3,214** | 4 | 0 | **76.32 MHz** (`+0.314 ns`) | 0.097 W / 0.013 W |
| **`tierC_smt`** | `XLEN=32`, `8B/2ALU/2LSU/1MUL`, `128b`, `Lat=2`, `PRIV+MMU(Sv32)+ATOMIC+BP+SMT` | **10,582** (`10,310` / `272`) | **3,842** | 4 | 0 | **69.53 MHz** (`+0.064 ns`) | 0.096 W / 0.012 W |
| **`tierB_linux64_sv39`** | `XLEN=64`, `4B/1ALU/1LSU/1MUL`, `64b`, `Lat=2`, `PRIV+MMU(Sv39)+ATOMIC+BP` | **16,819** (`16,295` / `524`) | **5,617** | 16 | 0 | **61.42 MHz** (`+0.044 ns`) | 0.100 W / 0.017 W |

*Note: `Mahoraga v0.5.1` OOC figure was captured prior to the `stall_i` pipeline-gating and `gcu_redirect` overlap fix. Native `mahoraga64` DDR2 Linux silicon timing/LUT figures for Nexys A7-100T and ZCU102 are `TBD`.*

### Live Nexys A7-100T Silicon Verification (`50.00 MHz`)

| Silicon Run | Configuration | LUTs (Logic / LUTRAM) | FFs | BRAM | DSP | WNS @ 50 MHz | Live UART Output | Lockstep |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :--- | :---: |
| **`test_atomic.s`** | `8B`, `Lat=2`, `PRIV+ATOMIC` | **7,505** (`7,417` / `88`) | 1,839 | 5.5 | 0 | **`+2.439 ns`** | `SUM=00000007 CYC=0000004B` | PASS (`75/75`) |
| **`mahoraga_linux_soc`** (`rv32ima_linux_emu.s`) | `8B`, `Lat=1`, CLINT + 8250 UART | **8,295** (`8,195` / `100`) | 1,699 | 7.5 | 4 | **`+0.284 ns`** | `MAHORAGA_LINUX_OK` | PASS (`16,008/16,008`) |

### Linux 7.4 + BusyBox 1.36.1 Memory Footprint

Measured from `llvm-size vmlinux` (`#82`) and live `free` on `64 MiB` simulated RAM (full analysis in [docs/memory_budget_128mb.md](docs/memory_budget_128mb.md)):

| Metric | Value | Notes |
| :--- | :---: | :--- |
| `vmlinux` `.text` / `.data` / `.bss` | `31,528,084` / `1,184,944` / `198,065` B | `dec = 32,911,093 B` (`31.39 MiB`); `34M` ELF on disk |
| Static `busybox` (`1.36.1` + `musl-1.2.5`) | `3.7 MiB` | Single static `EM_MAHORAGA` ELF64 |
| 128 MiB DDR2 usable RAM (current) | `~90–96 MiB` (est.) | Projected `~108–115 MiB` post-Option-A packetizer |

---

## Dependencies & Getting Started

### Host Dependencies
- **RTL Simulation:** `ghdl` (VHDL-2008, `-frelaxed`), `make`, `python3`
- **Fast Simulator:** `gcc` or `clang` (`-std=c11 -O3`)
- **Native Compiler & Kernel:** `cmake`, `ninja`, `clang`/`lld` (built from [`llvm-mahoraga128`](https://github.com/The-Silis-Foundation/llvm-mahoraga128))
- **Bare-Metal OpenASIP Flow (optional):** Docker or native OpenASIP/TCE (`tcecc`, `tcedisasm`, `ttasim`) via [`mahoraga128-openasip`](https://github.com/The-Silis-Foundation/mahoraga128-openasip)

### Regression & 1:1 GHDL Lockstep Verification

| Command | Verification Scope |
| :--- | :--- |
| `make test` | Lint + default 32-bit GHDL simulation & golden lockstep |
| `make test-fast64` | **`XLEN=64`, `G_BUNDLE_W=64` GHDL ↔ `mahoraga64_fast_sim` 1:1 lockstep (70/70 bundles)** |
| `make test-generics` | Elaboration/run sweep across core generics |
| `make test-priv` / `make test-mmu` / `make test-sv39` | Privilege rings, `Sv32`, and `Sv39` MMU tests |
| `make test-atomic-plic` / `make test-bp` / `make test-smt` | `LR`/`SC` atomics, BTB prediction, and Split/Merge SMT tests |
| `make test-stalls` / `make test-realtime` / `make test-verif` | Bus-stall stress, deterministic timing, and constrained-random verification |

### Running Native Linux `7.4.0-rc7` + `BusyBox 1.36.1`

```bash
make test-fast64   # Builds build/mahoraga64_fast_sim and verifies 1:1 GHDL lockstep
./build/mahoraga64_fast_sim /path/to/vmlinux --max-cycles 30000000000
```

<details>
<summary><b>Verified Live 8-Command BusyBox v1.36.1 Transcript (#82, poweroff -f + reboot -f)</b></summary>

```text
           (o)            ███╗   ███╗ █████╗ ██╗  ██╗ ██████╗ ██████╗  █████╗  ██████╗  █████╗  ██╗██████╗  █████╗   
      (o) .-'-. (o)       ████╗ ████║██╔══██╗██║  ██║██╔═══██╗██╔══██╗██╔══██╗██╔════╝ ██╔══██╗███║╚════██╗██╔══██╗  
        \/  |  \/         ██╔████╔██║███████║███████║██║   ██║██████╔╝███████║██║  ███╗███████║╚██║ █████╔╝╚█████╔╝  
    (o)--[ (O) ]--(o)     ██║╚██╔╝██║██╔══██║██╔══██║██║   ██║██╔══██╗██╔══██║██║   ██║██╔══██║ ██║██╔═══╝ ██╔══██╗  
        /\  |  /\         ██║ ╚═╝ ██║██║  ██║██║  ██║╚██████╔╝██║  ██║██║  ██║╚██████╔╝██║  ██║ ██║███████╗╚█████╔╝██╗
      (o) '-.-' (o)       ╚═╝     ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝ ╚═╝╚══════╝ ╚════╝ ╚═╝
           (o)            TTA // 128-bit Transport Triggered Architecture · The Silis Foundation



BusyBox v1.36.1 (2026-12-21 04:38:10 IST) built-in shell (ash)

# uname -a
Linux (none) 7.4.0-rc7-mahoraga64 #82 Mon Dec 21 14:10:27 IST 2026 mahoraga
# cat /proc/cpuinfo
processor	: 0
isa		: mahoraga64-tta-swar
mmu		: sv39
march_cfg0	: 00340841
march_cfg1	: 01043111
march_cfg2	: 03000042
march_cfg3	: 00000070
# ls -la /
drwxrwxrwt    9       200 .
drwxrwxrwt    9       200 ..
drwxr-xr-x    2       600 bin
drwxr-xr-x    2     10520 dev
drwxr-xr-x    2        60 etc
-rwxr-xr-x    1       137 init
dr-xr-xr-x   28         0 proc
drwxr-xr-x    2        60 sbin
dr-xr-xr-x   10         0 sys
drwxrwxrwt    2        40 tmp
# ps
  PID USER       VSZ STAT COMMAND
    1 0         3900 S    /bin/sh
    2 0            0 SW   [kthreadd]
    3 0            0 SW   [pool_workqueue_]
    4 0            0 IW<  [kworker/R-slub_]
    5 0            0 IW   [kworker/0:0-eve]
    6 0            0 IW   [kworker/0:1]
    7 0            0 IW<  [kworker/0:0H]
    8 0            0 IW   [kworker/u4:0-tt]
    9 0            0 IW<  [kworker/R-mm_pe]
   10 0            0 SW   [ksoftirqd/0]
   11 0            0 IW<  [kworker/R-vmap_]
   12 0            0 IW<  [kworker/R-vmap_]
   13 0            0 SW   [kdevtmpfs]
   14 0            0 SW   [oom_reaper]
   15 0            0 IW<  [kworker/R-write]
   16 0            0 SW   [kcompactd0]
   17 0            0 IW   [kworker/u4:1]
   18 0            0 SW   [kswapd0]
   19 0            0 SW<  [pr/ttyS0]
   27 0         3908 R    {ps} /bin/sh
# echo "MAHORAGA64_BUSYBOX_PIPE_OK" | grep MAHORAGA64
MAHORAGA64_BUSYBOX_PIPE_OK
# free
              total        used        free      shared  buff/cache   available
Mem:          33160        2468       26664        3740        4028       25744
Swap:             0           0           0
# cat /proc/self/maps
00010000-00019000 r--p 00000000 00:03 11                                 /bin/busybox
00019000-003b6000 r-xp 00008000 00:03 11                                 /bin/busybox
003b6000-003b7000 rw-p 003a4000 00:03 11                                 /bin/busybox
003b7000-003b9000 rwxp 00000000 00:00 0 
3fffc51000-3fffc72000 rw-p 00000000 00:00 0                              [stack]
# poweroff -f
reboot: Power off not available: System halted instead
mahoraga: System halt
[mahoraga64_fast_sim] SYSCON poweroff requested (0x5555)
[mahoraga64_fast_sim] HALTED after 1415217585 cycles (halted=1, r10=0xffffffff91100000, pc=0xffffffff80101190, ra=0xffffffff80101178)
```

Separate `reboot -f` check:
```text
# reboot -f
reboot: Restarting system
mahoraga: System restart
[mahoraga64_fast_sim] SYSCON reboot requested (0x7777)
[mahoraga64_fast_sim] HALTED after 1296051675 cycles (halted=1, r10=0xffffffff91100000, pc=0xffffffff801010b0, ra=0xffffffff80101098)
```
</details>

### Building the Toolchains & OS from Source
1. **LLVM/Clang-24 & LLD:** See [`llvm-mahoraga128/README_MAHORAGA.md`](https://github.com/The-Silis-Foundation/llvm-mahoraga128/blob/mahoraga/main/README_MAHORAGA.md).
2. **`musl-1.2.5` + `BusyBox 1.36.1` `initramfs`:** Run [sw/userspace/build_userspace.sh](sw/userspace/build_userspace.sh) (see [sw/userspace/README.md](sw/userspace/README.md)).
3. **Linux `7.4.0-rc7-mahoraga64`:** See [`mahoraga128-linux/README_MAHORAGA.md`](https://github.com/The-Silis-Foundation/mahoraga128-linux/blob/mahoraga/main/README_MAHORAGA.md).
4. **Bare-Metal OpenASIP / TCE:** See [`mahoraga128-openasip/README.md`](https://github.com/The-Silis-Foundation/mahoraga128-openasip).

---

## CPU Parametrization & VHDL Instantiation

### Top-Level Generics (`mahoraga_core`)

Extracted verbatim from [rtl/core/mahoraga_core.vhd](rtl/core/mahoraga_core.vhd):

| Parameter | Type | Default | Description |
| :--- | :--- | :---: | :--- |
| `G_BUS_SRC_MASK` | `bus_mask_t` | `BUS_MASK_ALL` | Per-bus source enable mask (prunes unused source muxes) |
| `G_BUS_DST_MASK` | `bus_mask_t` | `BUS_MASK_ALL` | Per-bus destination enable mask |
| `G_FU_DIV_EN` | `boolean` | `FU_DIV_EN` (`true`) | Enables iterative radix-2 divider in `MUL_DIV` |
| `G_RF_INDIRECT_EN` | `boolean` | `RF_INDIRECT_EN` (`true`) | Enables packed `RF_IND` indirect addressing on `RF_A` |
| `G_SWAR_NIBBLE_EN` | `boolean` | `SWAR_NIBBLE_EN` (`false`) | Enables optional nibble-lane SWAR mode |
| `G_ALU_LATENCY` | `integer range 1 to 2` | `2` | Scalar ALU trigger-to-result pipeline depth (`1` or `2` cycles) |
| `G_BUNDLE_W` | `integer` | `128` | Instruction bundle width (`64` for compact 4-bus, `128` for 8-bus) |
| `G_PRIV_EN` | `boolean` | `false` | Enables M/S/U privilege rings, trap CSRs (`0x40..0x55`), and IRQs |
| `G_MMU_EN` | `boolean` | `false` | Enables `Sv32` (`XLEN=32`) or `Sv39` (`XLEN=64`) MMU (requires `G_PRIV_EN`) |
| `G_TLB_ENTRIES` | `integer` | `16` | Hardware TLB entry count |
| `G_CACHE_EN` | `boolean` | `false` | Enables optional I$/D$ controllers |
| `G_ICACHE_KB` / `G_DCACHE_KB` | `natural` | `4` / `4` | Optional I$/D$ sizes in KiB |
| `G_ATOMIC_EN` | `boolean` | `false` | Enables `LR`/`SC` reservation-based atomics |
| `G_BP_EN` | `boolean` | `false` | Enables BTB branch prediction |
| `G_BTB_ENTRIES` | `natural` | `64` | BTB entry count (split valid FFs + reset-free LUTRAM) |
| `G_SMT_EN` | `boolean` | `false` | Enables Split/Merge SMT (`u_smt`, live `imem1_*` `IFETCH1` port) |

Package-level constants in [rtl/core/mahoraga_pkg.vhd](rtl/core/mahoraga_pkg.vhd): `XLEN` (`32`), `NUM_BUSES` (`8`), `INST_WIDTH` (`128`), `RF_NUM_REGS` (`64`), `N_ALU_SWAR` (`2`), `N_LSU` (`2`), `N_SHIFT_PERM` (`1`), `N_MUL_DIV` (`1`), `N_GCU` (`1`).

### SoC Wrapper Generics (`mahoraga_linux_soc`)

Extracted verbatim from [rtl/soc/mahoraga_linux_soc.vhd](rtl/soc/mahoraga_linux_soc.vhd): `IMEM_ADDR_W` (`11`), `DMEM_ADDR_W` (`12`), `IMEM_INIT_FILE` (`""`), `DMEM_INIT_FILE` (`""`), `G_FU_DIV_EN`, `G_RF_INDIRECT_EN`, `G_SWAR_NIBBLE_EN`, `G_ALU_LATENCY` (`1`), `G_PRIV_EN` (`false`), `G_MMU_EN` (`false`), `G_TLB_ENTRIES` (`16`), `G_MTIME_DIV` (`1`).

### VHDL-2008 Instantiation Example

```vhdl
u_core : entity work.mahoraga_core
  generic map (
    -- Compact MCU profile: set G_BUNDLE_W => 64, G_PRIV_EN => false, G_MMU_EN => false
    -- Full 64-bit Linux profile (with XLEN=64, NUM_BUSES=4 in mahoraga_pkg):
    G_BUNDLE_W    => 64,
    G_ALU_LATENCY => 2,
    G_PRIV_EN     => true,
    G_MMU_EN      => true,
    G_TLB_ENTRIES => 16,
    G_ATOMIC_EN   => true,
    G_BP_EN       => true,
    G_SMT_EN      => false
  )
  port map (
    clk_i             => clk,
    rst_i             => rst,
    imem_req_o        => imem_req,
    imem_rsp_i        => imem_rsp,
    dmem_req_o        => dmem_req,
    dmem_rsp_i        => dmem_rsp,
    irq_timer_i       => irq_timer,
    irq_ext_i         => irq_ext,
    halted_o          => halted
  );
```

### Clock & Reset Architecture

```text
  clk_i ──► [ mahoraga_core (single synchronous clock domain) ]
  rst_i ──► synchronous active-high reset (resets GCU PC, valid FFs, priv=M, satp=0)
            (BTB tag/target/counter RAMs omit reset for FPGA LUTRAM inference)
```

---

## Mahoraga128 Architecture & Functional Unit Reference

### TTA Execution Model & Bundle Encoding

In a **Transport Triggered Architecture**, there is only one instruction primitive: **move data** (`[guard?] src -> dst`). Operations execute as a side effect of writing to a Functional Unit's **trigger port** (e.g., `t0 -> ALU0.TRIG_ADD`), and results are read from its output register (`ALU0.RES -> a0`).

- **128-bit bundles (`G_BUNDLE_W=128`, `NUM_BUSES=8`):** `FMT=00` (6-bus + 21b IMM), `FMT=01` (all 8 buses + 4-entry constant LUT `{0, 1, 4, -1}`), `FMT=10` (5-bus incl. `LSU1` + 32b IMM). Full bitfields in [docs/encoding.md](docs/encoding.md).
- **64-bit compact bundles (`G_BUNDLE_W=64`, `NUM_BUSES=4`):** Active low buses `BUS0..BUS3` with full port reachability (`LSU0.WDATA`, `GCU0.TRIG_SYS`, CSRs, `RF_A`/`RF_B`, `BOOL_RF`).

### SoC Address Map (`mahoraga_linux_soc`)

| Address Range | Peripheral / Region | Notes |
| :--- | :--- | :--- |
| `0x0000_0000` | Internal BRAM | Scratch / emulator decoded-block cache (`LSU1`) |
| `0x0C00_0000` | PLIC *(fast-sim Linux map)* | External IRQ pending/claim (IRQ 1 = `ttyS0`) |
| `0x1000_0000` | `uart_8250` | 16550A console (`THR`/`RBR`, `IER`, `IIR`, `LCR`, `MCR`, `LSR`) |
| `0x1100_0000` | `clint` | `mtime` (`0x1100_BFF8`), `mtimecmp` (`0x1100_4000`) |
| `0x1110_0000` | `syscon` | Write `0x5555` = poweroff/halt, `0x7777` = reboot |
| `0x8000_0000+` | External RAM (`ext_req_o`/`ext_rsp_i`) | Behavioral 64 MiB RAM or board DDR2 |

### Global Control Unit (`GCU`)
[rtl/core/fu_gcu.vhd](rtl/core/fu_gcu.vhd) — Manages PC, `JUMP`, `CALL`, `TBL_BASE`/`TBL_JUMP`, hardware `REPEAT` (1–16 cycles), `CSR_LINK` (`0x02`), trap entry/exit (`ECALL`, `MRET`, `SRET`), optional BTB (`G_BP_EN`), and CSR reads/writes.

### Register Files (`RF_A`, `RF_B`, `BOOL_RF`)
[rtl/core/rf_shared.vhd](rtl/core/rf_shared.vhd) — Dual `32×XLEN` `2R/1W` banks (`RF_A` `r0..31` with optional `RF_INDIRECT_EN` and `RFW0`; `RF_B` `r32..63` direct-only with `RFW1`) plus 2-entry `BOOL_RF` (`B0`/`B1`). Native `mahoraga64` psABI maps standard `x0..x31` roles onto `RF_A` (see [docs/abi_mahoraga64.md](docs/abi_mahoraga64.md)).

### `ALU_SWAR`
[rtl/core/fu_alu_swar.vhd](rtl/core/fu_alu_swar.vhd) — `ADD`, `SUB`, `ADD_SAT`, `SUB_SAT`, `MIN`, `MAX`, `AND`, `OR`, `XOR`, `NOT`, `CMP_EQ`, `CMP_LTU`, `CMP_LTS`, `CMP_GTU`, `CMP_GTS`, `SELECT_MASK` across `1×32`, `2×16`, or `4×8` lanes (and 64-bit scalar at `XLEN=64`). Latency selectable via `G_ALU_LATENCY` (`1` or `2`).

### `SHIFT_PERM`
[rtl/core/fu_shift_perm.vhd](rtl/core/fu_shift_perm.vhd) — Partitioned barrel shifts/rotates (`SLL`, `SRL`, `SRA`, `ROL`, `ROR`), `BEXT`, `BINS`, 2-stage pipelined `PEXT`, `BSWAP`, `SHUFFLE`, `ZIP`, `UNZIP`, `POPCNT`, `CLZ`, `FIRST_MATCH`.

### `MUL_DIV`
[rtl/core/fu_mul_div.vhd](rtl/core/fu_mul_div.vhd) — 2-stage pipelined `(XLEN+1)×(XLEN+1)` multiplier (`MUL`, `MULH`, `MULHU`, `MULHSU`, `MAC`, `DOT`; 3-cycle latency, 1 op/cycle) + optional non-trapping iterative radix-2 `DIV`/`DIVU`/`REM`/`REMU` (`G_FU_DIV_EN`).

### `LSU`
[rtl/core/fu_lsu.vhd](rtl/core/fu_lsu.vhd) — `LD_B/BU/H/HU/W` and `ST_B/H/W` (`LD_D`/`ST_D` at `XLEN=64`), deterministic `LSU0` write priority, sticky `CSR_STATUS.LSU_WCOLL`, and optional reservation-based `LR`/`SC` atomics (`G_ATOMIC_EN`).

### MMU (`Sv32` / `Sv39`)
[rtl/core/mmu_sv32.vhd](rtl/core/mmu_sv32.vhd), [rtl/core/mmu_sv39.vhd](rtl/core/mmu_sv39.vhd) — Hardware 3-level page-table walker with `G_TLB_ENTRIES` L0/L1 TLB, `eff_addr_reg` & L0 permission pre-decode, `satp` (`0x56`), and `SFENCE.VMA`. Specs: [docs/mmu_sv32.md](docs/mmu_sv32.md), [docs/priv_traps.md](docs/priv_traps.md).

### CSR Unit & `MARCH_CFG0..3`
Extracted verbatim from [rtl/core/mahoraga_pkg.vhd](rtl/core/mahoraga_pkg.vhd):

| Address | Constant | Access / Scope |
| :---: | :--- | :--- |
| `0x00`–`0x03` | `CSR_STATUS`, `CSR_FLAGS`, `CSR_LINK`, `CSR_RF_SINK` | Always present |
| `0x10`–`0x11` | `CSR_MFEAT0`, `CSR_MFEAT1` | Feature discovery (RO) |
| `0x40`–`0x49` | `mstatus`, `mtvec`, `mepc`, `mcause`, `mtval`, `mie`, `mip`, `mscratch`, `medeleg`, `mideleg` | M-mode (`G_PRIV_EN`) |
| `0x4A`–`0x4D` | `CSR_MARCH_CFG0..3` | Hardware topology discovery (RO, always readable; [docs/arch_discovery.md](docs/arch_discovery.md)) |
| `0x4E`–`0x4F` | `CSR_SMT_MODE`, `CSR_HART1_PC` | Split/Merge SMT (`G_SMT_EN`) |
| `0x50`–`0x56` | `sstatus`, `stvec`, `sepc`, `scause`, `stval`, `sscratch`, `satp` | S-mode (`G_PRIV_EN` / `G_MMU_EN`) |

### Split/Merge SMT (`G_SMT_EN`)
[rtl/core/smt_ctrl.vhd](rtl/core/smt_ctrl.vhd), [rtl/core/smt_arbiter.vhd](rtl/core/smt_arbiter.vhd) — Splits Thread 1 onto its own live `IFETCH1` port (`imem1_*`) via `CSR_SMT_MODE` (`0x4E`), enabling parallel execution and future deterministic bus leasing (`sys_mahoraga_lane`, [docs/abi_mahoraga_lane.md](docs/abi_mahoraga_lane.md)). Spec: [docs/smt_split_merge.md](docs/smt_split_merge.md).

### SoC Peripherals (`CLINT`, `PLIC`, `UART 16550A`, `SYSCON`)
All SoC wrappers live under `rtl/soc/`: [clint.vhd](rtl/soc/clint.vhd), [plic.vhd](rtl/soc/plic.vhd), [uart_8250.vhd](rtl/soc/uart_8250.vhd), [mahoraga_linux_soc.vhd](rtl/soc/mahoraga_linux_soc.vhd), [mahoraga_nexys_a7.vhd](rtl/soc/mahoraga_nexys_a7.vhd), and [mahoraga_top_min.vhd](rtl/soc/mahoraga_top_min.vhd).

---

## Extending the Processor

### How to Add a Custom Functional Unit (FU)
1. **Create the FU entity** under `rtl/core/fu_<name>.vhd` (vendor-independent VHDL-2008, Apache-2.0 header, honoring `stall_i`).
2. **Declare opcodes & source/destination socket IDs** in [rtl/core/mahoraga_pkg.vhd](rtl/core/mahoraga_pkg.vhd) and add an enable generic (default `false`) in [rtl/core/mahoraga_core.vhd](rtl/core/mahoraga_core.vhd).
3. **Wire bus muxes & `if ... generate`** inside [rtl/core/mahoraga_core.vhd](rtl/core/mahoraga_core.vhd) so unused configs synthesize 0 LUTs.
4. **Register discovery bit** in `MARCH_CFG` ([rtl/core/fu_gcu.vhd](rtl/core/fu_gcu.vhd) / [docs/arch_discovery.md](docs/arch_discovery.md)).
5. **Add matching support** in `sim/fast/mahoraga64_fast_sim.c`, `tools/asm/mahoraga_asm.py`, and `llvm-mahoraga128` (`MahoragaInstrInfo.td`) and verify via `make test-fast64`.

### How to Add a New CSR
1. **Add constant address** (`CSR_<NAME>_ADDR`) in [rtl/core/mahoraga_pkg.vhd](rtl/core/mahoraga_pkg.vhd).
2. **Add read/write decode** inside `GCU_OP_CSR_RD` / `GCU_OP_CSR_WR` in [rtl/core/fu_gcu.vhd](rtl/core/fu_gcu.vhd) (enforcing M/S/U privilege checks).
3. **Mirror the CSR** in `sim/fast/mahoraga64_fast_sim.c` (`read_csr`/`write_csr`) and expose it to Linux via `csrr` / `csrw` inline asm (`arch/mahoraga/include/asm/csr.h`).

---

## Documentation Index

- **Architecture & Hardware Specs:** [mahoraga_spec.md](docs/mahoraga_spec.md) · [encoding.md](docs/encoding.md) · [arch_discovery.md](docs/arch_discovery.md) · [priv_traps.md](docs/priv_traps.md) · [mmu_sv32.md](docs/mmu_sv32.md) · [smt_split_merge.md](docs/smt_split_merge.md)
- **Software, ABI & Linux:** [abi_mahoraga64.md](docs/abi_mahoraga64.md) · [memory_budget_128mb.md](docs/memory_budget_128mb.md) · [abi_mahoraga_lane.md](docs/abi_mahoraga_lane.md) · [sw/userspace/README.md](sw/userspace/README.md) · [sw/compiler/README.md](sw/compiler/README.md)
- **Performance & History:** [benchmarks.md](docs/benchmarks.md) · [roadmap_v07_linux.md](docs/roadmap_v07_linux.md) · [CHANGELOG.md](CHANGELOG.md)

---

## Roadmap

- **Phase 6B (Parallelisation):**  
  - *Option A:* LLVM Post-RA 4-bus TTA Move Packetizer (`.text` compression + IPC boost).  
  - *Option C:* Parallel Linux scheduler (`CSR_SMT_MODE` Split/Merge SMT) + RTL async-IRQ FU-latch safety (`rtl/core/mahoraga_core.vhd`).
- **Phase 6C (128 MiB Userspace Stack):** `Lua`, `tcc`, `ncurses`/`htop`, `dropbear`, `httpd`, SD-card rootfs (`Python 3`, `SQLite`, `git`, `Doom`).
- **Phase 6D (Performance Benchmark):** Head-to-head **Mahoraga64 vs. RV64** fixed-point 3D ASCII renderer (`cycles/frame`, IPC, bundle count, compute FPS at equal clock).
- **Phase 7 (Real Silicon & `sys_mahoraga_lane`):** Nexys A7 (128 MiB DDR2) & ZCU102 FPGA bring-up + protocol-agnostic bus-leasing ABI.

---

## Contributing & License

Contributions are welcome under the [Apache License 2.0](LICENSE) with DCO sign-off (`git commit -s`). All RTL in `mahoraga128` must remain 100% vendor-independent VHDL-2008.

<a href="https://github.com/The-Silis-Foundation/mahoraga128/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=The-Silis-Foundation/mahoraga128" alt="Contributors" />
</a>
