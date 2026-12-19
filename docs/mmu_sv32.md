<!-- SPDX-License-Identifier: Apache-2.0 -->
# Mahoraga `v0.6` — Parameterized Sv32 MMU & TLB (`G_MMU_EN`)

Optional, compile-time parameterized RISC-V **Sv32** Memory Management Unit (`G_MMU_EN : boolean := false`, `G_TLB_ENTRIES : integer := 16`).
When `G_MMU_EN = false` (default), **zero** TLB/PTW hardware is elaborated and `imem`/`dmem` addresses pass straight through with zero latency.

---

## 1. Dependencies & Feature Discovery

- `G_MMU_EN = true` requires `G_PRIV_EN = true` (checked via VHDL elaboration `assert`).
- When `G_MMU_EN = true`, `CSR_MFEAT1[9]` reads as `'1'`.
- Note: `CSR_MFEAT1[15:8]` remains `RF_NUM_REGS` in legacy `v0.5.1`; `G_PRIV_EN`/`G_MMU_EN` feature bits are exposed cleanly via `CSR_MFEAT1[8]` (Priv) and `CSR_MFEAT1[9]` (MMU) in `fu_gcu.vhd` and `mahoraga_sim.py`.

---

## 2. CSR & System Trigger Extensions

| Item | Encoding | Min Priv | Behavior |
| :--- | :---: | :---: | :--- |
| `satp` CSR | `0x56` | S (`01`) | `[31]=MODE` (`0`=Bare, `1`=Sv32), `[30:22]=ASID`, `[21:0]=PPN` (4 KiB root page table). Traps as cause `2` in U-mode. |
| `SFENCE.VMA` | `GCU0.TRIG_SYS` with `trig_b[2:0] = 4` | S (`01`) | Invalidates all TLB entries (global + ASID). Traps as cause `2` in U-mode. |

---

## 3. Sv32 Translation & Permission Rules

- **Active condition:** Translation runs **only** when `satp.MODE = '1'` AND `priv_mode /= M-mode` (`PRIV_M`). M-mode accesses remain Bare physical addresses.
- **2-level walk (`VA[31:0]`):**
  - `VPN[1] = VA[31:22]`, `VPN[0] = VA[21:12]`, `offset = VA[11:0]`.
  - Level 1 PTE address: `(satp.PPN << 12) + (VPN[1] << 2)`.
  - If `PTE.V = 0` or (`PTE.R = 0` and `PTE.W = 1`): **page fault**.
  - If `PTE.R = 1` or `PTE.X = 1`: **4 MiB megapage leaf** (requires `PTE.PPN[0] = 0`; `PA = {PTE.PPN[21:10], VA[21:0]}`).
  - Otherwise: Level 0 PTE address `(PTE.PPN << 12) + (VPN[0] << 2)`. Non-leaf at level 0 (`R=0 and X=0`) is a **page fault**.
  - Level 0 leaf: `PA = {PTE.PPN[21:0], VA[11:0]}` (4 KiB page).
- **Permission checks (leaf PTE):**
  - **U-mode (`00`):** requires `PTE.U = 1`.
  - **S-mode (`01`):** if `PTE.U = 1`, requires `mstatus.SUM = 1` (`mstatus[18]`).
  - **Fetch:** requires `PTE.X = 1`.
  - **Load:** requires `PTE.R = 1` OR (`mstatus.MXR = 1` and `PTE.X = 1`).
  - **Store:** requires `PTE.W = 1`.
  - **A/D bits:** requires `PTE.A = 1`, and for stores requires `PTE.D = 1` (software-managed A/D fault model).
- **Page-fault cause codes:**
  - `12` = Instruction page fault (`imem_fault_i`)
  - `13` = Load page fault (`dmem_fault_i` on load)
  - `15` = Store/AMO page fault (`dmem_fault_i` on store)
  - Faulting **virtual address** is written to `mtval`/`stval` (respecting `medeleg` delegation to S-mode).

---

## 4. TLB & Hardware Page Table Walker (`rtl/core/mmu_sv32.vhd`)

- **Parameterized fully-associative TLB:** `G_TLB_ENTRIES : integer := 16` entries storing `{valid, is_mega, global, asid[8:0], vpn[19:0], ppn[21:0], perm[7:0]}`.
- **Hit latency:** **0 extra cycles** (combinational TLB tag lookup on `IFETCH` and `LSU0` requests).
- **Miss walk (PTW FSM):**
  - Cleanly stalls the core pipeline via `mmu_stall_o` (`stall_core`) while reading Level 1 (and Level 0 for 4 KiB pages) over `dmem_req(0)`.
  - **Cycle latency (zero-stall DMEM):**
    - 4 MiB megapage miss: **2 cycles** (1 read + 1 fill/resolve)
    - 4 KiB page miss: **4 cycles** (2 reads + 2 fill/resolve)
  - On valid leaf: installs TLB entry, deasserts `mmu_stall_o`, and resumes the exact stalled `IFETCH`/`LSU0` access with the translated physical address.
  - On fault: asserts `imem_fault_o` / `dmem_fault_o` with exact `fault_cause_o` (`12`/`13`/`15`) and `fault_addr_o = VA` for **precise trap squash** in `fu_gcu.vhd`.
