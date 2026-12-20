<!-- SPDX-License-Identifier: Apache-2.0 -->
# Mahoraga Architecture Specification (`docs/mahoraga_spec.md`)

## 1. Architectural Philosophy
**Mahoraga** is a flat, coarse-grained, reprogrammable **Transport Triggered Architecture (TTA)** processor with native **SWAR (SIMD Within A Register)** support.
- **100% Vendor-Independent VHDL-2008:** Zero FPGA/ASIC vendor primitives anywhere in `rtl/`.
- **Pure Mahoraga Adaptation:** No hardcoded foreign-ISA decoders; guest ISAs (RV32, RV64, 6502, Z80, etc.) are emulated in software via `PEXT`/`BEXT`, indirect RF indexing, and jump tables.
- **Zero-Overhead Generics Guarantee:** Every optional architectural subsystem (`G_PRIV_EN`, `G_MMU_EN`, `G_FU_DIV_EN`, `G_RF_INDIRECT_EN`, `G_SWAR_NIBBLE_EN`, and planned `G_CACHE_EN`, `G_ATOMIC_EN`, `G_BP_EN`, `G_SMT_EN`) is guarded by VHDL `if ... generate`. When set to `false`, **zero** extra LUTs, FFs, BRAMs, or critical-path stages are elaborated.

---

## 2. Four-Tier Scalable RTL IP Matrix

The exact same vendor-independent RTL core (`rtl/core/mahoraga_core.vhd`) scales from a minimal deterministic microcontroller up to a dual-hart Linux-capable SMP/compute core strictly through top-level VHDL generics and package configuration (`mahoraga_pkg.vhd`):

| Tier | Buses / Bundle Width | XLEN | FUs (`ALU`/`LSU`/`MUL`/`SHIFT`) | Memory & Privilege | Target Use Case |
| :--- | :---: | :---: | :---: | :--- | :--- |
| **Mahoraga-Pico** *(MCU / Protocol)* | `2–4B` / `64b`* | `32` | `1 / 1 / 0 / 1` (no `DIV`) | Bare-metal TCM, 0-jitter `REPEAT`, `PRIV=false`, `MMU=false` | Deterministic protocol engines (UART/SPI/CAN/WS2812B/VGA), ultra-small MCU |
| **Mahoraga-DSP** *(Compute / SWAR)* | `4–8B` / `128b` | `32` / `64` | `1–2 / 1–2 / 1 / 1` (`SWAR`, `PEXT`) | Dual-port TCM, `RF_IND`, optional `FPU_F`, `PRIV=false` | SWAR pixel/DSP kernels, crypto, GEMM, software-defined radio & emulation |
| **Mahoraga-Linux** *(App Processor)* | `4B` / `64b`–`128b` | `32` / `64` | `1 / 1 / 1 / 1` (`DIV=true`) | `PRIV=true`, `Sv32`/`Sv39` MMU*, `I$/D$`*, `LR/SC`*, PLIC*, optional `BP`* | Native Linux (single-hart) with runtime `ALTERNATIVES` probing via `MARCH_CFG0..3` |
| **Mahoraga-SMT** *(Split/Merge SMP)* | `8B` / `2×64b` or `1×128b`* | `64` | `2 / 2 / 1 (arb) / 1 (arb)` + `GCU1`* | `G_SMT_EN=true`*, `Sv39` MMU, coherent `I$/D$`*, `LR/SC`*, PLIC* | Dynamic 2-hart SMP Linux (`Split`) ↔ 1-hart 8-bus compute accelerator (`Merged`) |

*\*Items marked with `*` (`G_BUNDLE_W=64`, `Sv39`, `I$/D$`, `LR/SC`, `BP`, `G_SMT_EN`, and `MARCH_CFG0..3`) are specified in [arch_discovery.md](arch_discovery.md), [smt_split_merge.md](smt_split_merge.md), and [roadmap_v07_linux.md](roadmap_v07_linux.md) as the `v0.7+` phased roadmap.*

---

## 3. Datapath & Pipeline Contract (`v0.6` Baseline)
- **XLEN:** `32` (parameterized for `64`).
- **Transport Buses:** `NUM_BUSES = 8` (scales down to `4` with `BUS0` CSR/SYS fallback) using a **home-bus pruned flat topology** with `bus_mask_t` compile-time pruning.
- **Registered FU Boundaries:** Every FU registers its outputs (and inputs where configured), preventing combinational loops across the transport bus.
- **Latencies (from trigger-move cycle `T`):**
  - `RFW0`/`RFW1`: synchronous write on rising edge `T -> T+1` (available `T+1`).
  - `ALU0/1`: parameterized `G_ALU_LATENCY = 1` (single-cycle registered) or `2` (default 2-cycle registered).
  - `SHIFT0`: 2 cycles for standard shifts/bitops; **3 cycles** for 2-stage pipelined `PEXT`.
  - `MUL0`: 2–3 cycles for multiply/MAC/DOT (`shared 4-DSP`); non-trapping iterative radix-2 `DIV`/`REM` (`XLEN` cycles when `FU_DIV_EN=true`).
  - `LSU0/1`: 3 cycles for loads (`T` trigger -> `T+1` AGU/`dmem_req` -> `T+2` BRAM `dmem_rsp` -> `T+3` aligned `RDATA` valid on bus); stores commit on `T+1 -> T+2`.
  - `GCU0`: `JUMP`/`CALL`/`TABLE_JUMP` redirect `PC` at `T+1` and flush the 1-cycle prefetched instruction (`if_valid <= '0'`).

## 4. Functional Units & CSRs
- **`ALU_SWAR` (`N_ALU_SWAR`):** Partitionable `1×32`, `2×16`, `4×8` (plus `8×4` when `SWAR_NIBBLE_EN=true`), updating global `Z`, `C`, `ANY`, `ALL` flags and direct `BOOL_RF` (`B0`/`B1`) guard writes.
- **`SHIFT_PERM` (`N_SHIFT_PERM = 1`):** Barrel shifts/rotates, `BEXT`/`BINS`, 2-stage mask-driven `PEXT`, `BSWAP`, `SHUFFLE`, `ZIP`/`UNZIP`, `POPCNT`, `CLZ`, `FIRST_MATCH`.
- **`MUL_DIV` (`N_MUL_DIV = 1`):** Widening multiply, packed SWAR `MAC`/`DOT`, and optional non-trapping `DIV`/`DIVU`/`REM`/`REMU` (`FU_DIV_EN=true`).
- **`LSU` (`N_LSU`):** Dual-port memory interface (`dmem_req_arr_t` / `dmem_rsp_arr_t`) with `ready`/`err` backpressure stalling and deterministic `LSU0` write priority.
- **`GCU` (`N_GCU = 1`):** `PC`, `REPEAT` (1–16 iterations), `table_jump` (`PC = base + (field << stride)`), `CSR_STATUS` (`0x00`), `CSR_FLAGS` (`0x01`), `CSR_LINK` (`0x02`), `CSR_RF_SINK` (`0x03`), `CSR_MFEAT0` (`0x10`), `CSR_MFEAT1` (`0x11`).
- **Optional Privilege & MMU (`v0.6`):** `G_PRIV_EN` (`0x40..0x49`, `0x50..0x55`, see [priv_traps.md](priv_traps.md)) and `G_MMU_EN` (`satp` at `0x56`, 2-tier L0/L1 Sv32 TLB, see [mmu_sv32.md](mmu_sv32.md)).

## 5. Exception & Context-Window Contract
All integer FUs are non-trapping. Only Fetch, `LSU`, `MMU`, and explicit `SYS` triggers (`ECALL`/`EBREAK`/`MRET`/`SRET`/`SFENCE.VMA`) may raise traps. When `G_PRIV_EN = false`, all privilege and trap CSRs are pruned away (`0` LUT overhead).
