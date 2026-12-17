# Mahoraga v0.2 Architecture Specification (`docs/mahoraga_spec.md`)

## 1. Architectural Philosophy
**Mahoraga** is a flat, coarse-grained, reprogrammable **Transport Triggered Architecture (TTA)** processor with native **SWAR (SIMD Within A Register)** support.
- **100% Vendor-Independent VHDL-2008:** Zero FPGA/ASIC vendor primitives.
- **Pure Mahoraga Adaptation:** No hardcoded foreign-ISA decoders; guest ISAs (RV32, 6502, etc.) are emulated in software.
- **Single-Context `v0`:** Interleaved execution is managed by software scheduling.

## 2. Datapath & Pipeline Contract
- **XLEN:** `32` (parameterized for `64`).
- **Transport Buses:** `NUM_BUSES = 8` using a **home-bus pruned flat topology** (per-bus local 3-bit source and 3..5-bit destination socket maps, with `bus_mask_t` compile-time pruning).
- **Registered FU Boundaries:** Every FU registers both its inputs and outputs. Zero combinational paths exist from any transport bus through FU logic back onto a transport bus.
- **Latencies (from trigger-move cycle `T`):**
  - `RFW0`: synchronous write on rising edge `T -> T+1` (available `T+1`).
  - `ALU0/1`, `SHIFT0`, `MUL0`: 2 cycles (`T` trigger -> `T+1` compute -> `T+2` result valid on bus).
  - `LSU0/1`: 3 cycles for loads (`T` trigger -> `T+1` AGU/`dmem_req` -> `T+2` BRAM `dmem_rsp` -> `T+3` aligned `RDATA` valid on bus); stores commit on `T+1 -> T+2`.
  - `GCU0`: `JUMP`/`CALL`/`TABLE_JUMP` redirect `PC` at `T+1` and flush the 1-cycle prefetched instruction (`if_valid <= '0'`).

## 3. Functional Units & CSRs
- **`ALU_SWAR` (`N_ALU_SWAR = 2`):** Partitionable `1×32`, `2×16`, `4×8` (plus `8×4` when `SWAR_NIBBLE_EN=true`), updating global `Z`, `C`, `ANY`, `ALL` flags.
- **`SHIFT_PERM` (`N_SHIFT_PERM = 1`):** Barrel shifts/rotates, `BEXT`/`BINS`, mask-driven `PEXT`, `BSWAP`, `SHUFFLE`, `ZIP`/`UNZIP`, `POPCNT`, `CLZ`, `FIRST_MATCH`.
- **`MUL_DIV` (`N_MUL_DIV = 1`):** Widening multiply, packed SWAR `MAC`/`DOT`, and optional non-trapping `DIV`/`DIVU`/`REM`/`REMU` (`FU_DIV_EN=true`).
- **`LSU` (`N_LSU = 2`):** Dual-port memory interface (`dmem_req_arr_t` / `dmem_rsp_arr_t`) with `ready`/`err` stall hooks.
- **`GCU` (`N_GCU = 1`):** `PC`, `REPEAT` (1–16 iterations), `table_jump` (`PC = base + (field << stride)`), `CSR_STATUS` (`0x00`), `CSR_FLAGS` (`0x01`), `CSR_LINK` (`0x02`), `CSR_RF_SINK` (`0x03`), `CSR_MFEAT0` (`0x10`), `CSR_MFEAT1` (`0x11`).

## 4. `v1+` Exception & Context-Window Contract
All integer FUs are non-trapping. Only Fetch, `LSU`, and future `MMU` may raise `err`. `mahoraga_core.vhd` and `fu_gcu.vhd` reserve structural hooks for a future 1-cycle commit/squash stage and a CSR context window (~20–30 words) exposing FU registers for precise page faults and interrupts.
