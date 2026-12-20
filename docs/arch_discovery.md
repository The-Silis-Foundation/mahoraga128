<!-- SPDX-License-Identifier: Apache-2.0 -->
# Mahoraga Hardware Topology Discovery CSRs (`docs/arch_discovery.md`)

**Status:** Specification (scheduled for **Phase 2 / `v0.7`** — see [roadmap_v07_linux.md](roadmap_v07_linux.md)).

Because Mahoraga is parameterized across buses, bundle widths, functional units, privilege modes, MMU modes, caches, and SMT support, software binaries (bootloaders, protocol firmware, and a unified Linux kernel image) must be able to discover the exact silicon configuration at runtime without hardcoding build-time assumptions.

---

## 1. CSR Address Map (`0x4A..0x4D`, Read-Only)

These four slots sit in the unused gap between `CSR_MIDELEG_ADDR` (`0x49`) and `CSR_SSTATUS_ADDR` (`0x50`) in `rtl/core/mahoraga_pkg.vhd`. All four are **M/S/U-readable read-only constants** synthesized directly from VHDL generics (requiring **zero flip-flops**). Writes to `0x4A..0x4D` are silently ignored when `G_PRIV_EN = false` and trap as illegal instruction (`cause = 2`) when `G_PRIV_EN = true`.

Legacy `CSR_MFEAT0` (`0x10`) and `CSR_MFEAT1` (`0x11`) remain preserved for backward compatibility with `v0.5.1`/`v0.6` software.

| CSR Name | Address | Access | Description |
| :--- | :---: | :---: | :--- |
| **`MARCH_CFG0`** | `0x4A` | RO (M/S/U) | Core datapath geometry (`XLEN`, buses, bundle width, ALU latency, RF) |
| **`MARCH_CFG1`** | `0x4B` | RO (M/S/U) | Functional unit counts & SWAR/FPU capabilities |
| **`MARCH_CFG2`** | `0x4C` | RO (M/S/U) | Memory management, caches, privilege, atomics, branch predictor, SMT |
| **`MARCH_CFG3`** | `0x4D` | RO (M/S/U) | Reserved for future extensions / hart ID / ABI revision (`0x0000_0000` in `v0.7`) |

---

## 2. Bitfield Definitions

### `MARCH_CFG0` (`0x4A`) — Core Datapath Geometry

| Bits | Field | Encoding |
| :---: | :--- | :--- |
| `[3:0]` | `XLEN_ENC` | `0` = 32-bit (`XLEN=32`), `1` = 64-bit (`XLEN=64`), `2..15` reserved |
| `[7:4]` | `NUM_BUSES` | Active transport bus count (e.g. `2`, `4`, `6`, `8`) |
| `[9:8]` | `G_BUNDLE_W_ENC` | `0` = 64-bit compact bundle, `1` = 128-bit full bundle, `2..3` reserved |
| `[11:10]` | `G_ALU_LATENCY` | `1` = 1-cycle registered ALU, `2` = 2-cycle registered ALU |
| `[19:12]` | `RF_DEPTH` | Total architectural registers across RF banks (e.g. `32`, `64`) |
| `[20]` | `HAS_RF_IND` | `1` when `G_RF_INDIRECT_EN = true` |
| `[21]` | `HAS_BOOL_RF` | `1` when native `B0`/`B1` guard register file is present |
| `[31:22]` | `RESERVED` | Reads as `0` |

### `MARCH_CFG1` (`0x4B`) — Functional Unit Inventory

| Bits | Field | Encoding |
| :---: | :--- | :--- |
| `[3:0]` | `N_ALU` | Number of `ALU_SWAR` units (`1`, `2`, ...) |
| `[7:4]` | `N_LSU` | Number of `LSU` units (`1`, `2`, ...) |
| `[11:8]` | `N_MUL` | Number of `MUL_DIV` units (`0`, `1`, ...) |
| `[12]` | `HAS_DIV` | `1` when `G_FU_DIV_EN = true` |
| `[15:13]` | `N_SHIFT` | Number of `SHIFT_PERM` units (`1`, ...) |
| `[19:16]` | `SWAR_LANES` | Max parallel sub-word lanes (`4` = down to 8-bit, `8` = down to 4-bit nibble) |
| `[23:20]` | `N_FPU` | Number of FPU units (`0` = none, `1` = single-precision FPU present) |
| `[24]` | `HAS_PEXT` | `1` when hardware 2-stage `PEXT` is enabled |
| `[31:25]` | `RESERVED` | Reads as `0` |

### `MARCH_CFG2` (`0x4C`) — Memory, Privilege & SMP Capabilities

| Bits | Field | Encoding |
| :---: | :--- | :--- |
| `[1:0]` | `MMU_MODE` | `0` = None (Bare), `1` = Sv32 (`XLEN=32`), `2` = Sv39 (`XLEN=64`), `3` = reserved |
| `[7:2]` | `TLB_ENTRIES` | L1 TLB entry count (`0` when `MMU_MODE=0`; e.g. `16`, `32`) |
| `[15:8]` | `ICACHE_KB` | I-cache size in KiB (`0` = TCM / no cache) |
| `[23:16]` | `DCACHE_KB` | D-cache size in KiB (`0` = TCM / no cache) |
| `[24]` | `HAS_PRIV` | `1` when `G_PRIV_EN = true` (M/S/U rings + trap CSRs) |
| `[25]` | `HAS_ATOMICS` | `1` when `G_ATOMIC_EN = true` (`LR`/`SC` hardware reservation) |
| `[26]` | `HAS_BP` | `1` when `G_BP_EN = true` (BTB + 2-bit branch predictor) |
| `[27]` | `HAS_SMT` | `1` when `G_SMT_EN = true` (Option C Split/Merge TTA-SMT) |
| `[31:28]` | `RESERVED` | Reads as `0` |

### `MARCH_CFG3` (`0x4D`) — ABI & Extension Revision

| Bits | Field | Encoding |
| :---: | :--- | :--- |
| `[15:0]` | `ARCH_REV` | Hardware spec revision (`0x0070` = `v0.7.0`) |
| `[19:16]` | `HART_ID` | Static hardware thread ID (`0` on single-hart cores; `0`/`1` when `G_SMT_EN=true`) |
| `[31:20]` | `RESERVED` | Reads as `0` |

---

## 3. Boot-Time Usage Patterns

### Bare-Metal & Protocol Firmware
1. Read `MARCH_CFG0` (`0x4A`) at startup to confirm `NUM_BUSES`, `G_ALU_LATENCY`, and `HAS_RF_IND`.
2. Read `MARCH_CFG1` (`0x4B`) to select hardware `MUL`/`DIV`/`SWAR`/`PEXT` paths versus compact software fallbacks when running on `Mahoraga-Pico` (`N_MUL=0`, `HAS_DIV=0`).
3. Verify `MARCH_CFG2` (`0x4C`) before touching `satp` or `CACHE` maintenance triggers.

### Linux Kernel `ALTERNATIVES` (Option A)
During early boot (`arch/mahoraga/kernel/setup.c`), a single portable `vmlinux` image:
1. Reads `MARCH_CFG0..3` once on the boot hart.
2. Populates a feature bitmap (`MHG_FEAT_SWAR`, `MHG_FEAT_MUL`, `MHG_FEAT_DIV`, `MHG_FEAT_DUAL_ALU`, `MHG_FEAT_DUAL_LSU`, `MHG_FEAT_SV32`, `MHG_FEAT_SV39`, `MHG_FEAT_ATOMICS`, `MHG_FEAT_SMT`).
3. Patches `.altinstructions` call sites in place — e.g., replacing generic `memcpy`/`memset`/checksum/crypto routines with dual-ALU + SWAR + dual-LSU fast paths on `Mahoraga-DSP`/`Mahoraga-SMT`, or falling back cleanly to 4-bus scalar sequences on `Mahoraga-Linux`.
4. Initializes `cpu_possible_mask` to `{0}` if `HAS_SMT = 0`, or `{0, 1}` when `HAS_SMT = 1` (see [smt_split_merge.md](smt_split_merge.md)).
