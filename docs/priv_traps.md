<!-- SPDX-License-Identifier: Apache-2.0 -->
# Mahoraga `v0.6` — Privilege Modes, Trap CSRs & Precise Traps (`G_PRIV_EN`)

Optional, compile-time parameterized privilege and trap architecture (`G_PRIV_EN : boolean := false`).
When `G_PRIV_EN = false` (default), **zero** privilege/trap registers or redirect logic are elaborated and all `v0.5.1` MCU behavior remains 100% bit-exact.

---

## 1. Privilege Levels (`priv_mode`)

| Encoding | Mode | Description |
| :---: | :--- | :--- |
| `11` (`3`) | **M-mode** | Machine mode (reset default; full CSR & system access) |
| `01` (`1`) | **S-mode** | Supervisor mode (OS kernel; S-mode CSRs & `SRET` allowed) |
| `00` (`0`) | **U-mode** | User mode (application; traps on M/S CSR access, `MRET`, `SRET`) |

---

## 2. CSR Address Map (`0x00..0x1F` Legacy + `0x40..0x5F` Trap/Priv)

Existing `v0.5.1` CSRs (`0x00` `CSR_STATUS`, `0x01` `CSR_FLAGS`, `0x02` `CSR_LINK`, `0x03` `CSR_RF_SINK`, `0x10` `CSR_MFEAT0`, `0x11` `CSR_MFEAT1`) are unchanged. When `G_PRIV_EN = true`, `CSR_MFEAT1[8]` reads as `1`, and `GCU0` decodes `trig_b[7:0]` for the Linux-ready trap/privilege CSRs:

| Address | CSR Name | Min Priv | Access | Fields / Purpose |
| :---: | :--- | :---: | :---: | :--- |
| `0x40` | `mstatus` | M (`11`) | R/W | `[1]=SIE`, `[3]=MIE`, `[5]=SPIE`, `[7]=MPIE`, `[8]=SPP`, `[12:11]=MPP`, `[18]=SUM`, `[19]=MXR` |
| `0x41` | `mtvec` | M (`11`) | R/W | Direct trap vector base address (M-mode) |
| `0x42` | `mepc` | M (`11`) | R/W | Faulting / interrupted bundle PC (M-mode) |
| `0x43` | `mcause` | M (`11`) | R/W | `[XLEN-1]=interrupt`, `[3:0]=cause` (M-mode) |
| `0x44` | `mtval` | M (`11`) | R/W | Faulting address or bad CSR/op value (M-mode) |
| `0x45` | `mie` | M (`11`) | R/W | `[5]=STIE`, `[7]=MTIE`, `[9]=SEIE`, `[11]=MEIE` |
| `0x46` | `mip` | M (`11`) | RO | Live pending bits (`[7]=irq_timer_i`, `[11]=irq_ext_i`) |
| `0x47` | `mscratch` | M (`11`) | R/W | M-mode trap handler scratch / stack-swap register |
| `0x48` | `medeleg` | M (`11`) | R/W | Synchronous exception delegation bitmask to S-mode |
| `0x49` | `mideleg` | M (`11`) | R/W | Interrupt delegation bitmask to S-mode |
| `0x50` | `sstatus` | S (`01`) | R/W | Filtered view of `mstatus` (`SIE`, `SPIE`, `SPP`, `SUM`, `MXR`) |
| `0x51` | `stvec` | S (`01`) | R/W | Direct trap vector base address (S-mode) |
| `0x52` | `sepc` | S (`01`) | R/W | Faulting / interrupted bundle PC (S-mode) |
| `0x53` | `scause` | S (`01`) | R/W | `[XLEN-1]=interrupt`, `[3:0]=cause` (S-mode) |
| `0x54` | `stval` | S (`01`) | R/W | Faulting address or bad CSR/op value (S-mode) |
| `0x55` | `sscratch` | S (`01`) | R/W | S-mode trap handler scratch / stack-swap register |

---

## 3. System Trigger (`GCU_OP_SYS = "110"`)

Encoded cleanly inside the existing 3-bit `GCU0` opcode and 128-bit bundle format (`GCU0.TRIG_SYS` with `IMM` selector):

| Selector `trig_b[1:0]` | Mnemonic | Behavior |
| :---: | :--- | :--- |
| `0` | `ECALL` | Synchronous trap with cause `8` (U), `9` (S), or `11` (M) |
| `1` | `EBREAK` | Synchronous trap with cause `3` |
| `2` | `MRET` | M-mode only: `pc <= mepc`, `priv <= MPP`, `MIE <= MPIE`, `MPIE <= 1`, `MPP <= U` (traps with cause `2` if `priv != M`) |
| `3` | `SRET` | S/M-mode only: `pc <= sepc`, `priv <= SPP`, `SIE <= SPIE`, `SPIE <= 1`, `SPP <= U` (traps with cause `2` if `priv == U`) |

Assembler sugar: `IMM(0) -> GCU0.TRIG_ECALL`, `IMM(1) -> GCU0.TRIG_EBREAK`, `IMM(2) -> GCU0.TRIG_MRET`, `IMM(3) -> GCU0.TRIG_SRET` (or `IMM(k) -> GCU0.TRIG_SYS`).

---

## 4. Cause Codes

| Interrupt Bit | Code | Meaning |
| :---: | :---: | :--- |
| `0` | `0` | Instruction fetch fault (`imem_fault_i`) |
| `0` | `2` | Privilege violation / illegal system or CSR access |
| `0` | `3` | Breakpoint (`EBREAK`) |
| `0` | `5` | Load access fault (`dmem_fault_i` on load) |
| `0` | `7` | Store access fault (`dmem_fault_i` on store) |
| `0` | `8` / `9` / `11` | `ECALL` from U / S / M mode |
| `1` | `7` | Machine timer interrupt (`irq_timer_i`) |
| `1` | `11` | Machine external interrupt (`irq_ext_i`) |

---

## 5. Precise-Trap Semantics on Exposed TTA Datapath

1. **Synchronous Trap (1-cycle redirect):**
   - Triggered by `ECALL`, `EBREAK`, privilege violation (`CSR_RD`/`CSR_WR` above current `priv_mode`, `MRET`/`SRET` below required `priv_mode`), `imem_fault_i`, or `dmem_fault_i`.
   - **Faulting-bundle squash:** When `trap_fire = '1'`, the core suppresses architectural commits from the faulting bundle (`RF_A`/`RF_B` write enables, `BOOL_RF` writes, and `LSU` store write-enables).
   - **Delegation:** If `priv_mode != M` and `medeleg[cause] = '1'`, the trap enters **S-mode** (`sepc`, `scause`, `stval`, `sstatus`, redirect to `stvec`); otherwise it enters **M-mode** (`mepc`, `mcause`, `mtval`, `mstatus`, redirect to `mtvec`).
2. **Asynchronous Interrupt (`irq_timer_i`, `irq_ext_i`):**
   - Taken cleanly on a **non-stalled bundle boundary** when `bundle_val_i = '1'`, `halted_reg = '0'`, `redir_pend_reg = '0'`, and not mid-`REPEAT` (`rep_cnt_reg = 0`).
   - Enabled in M-mode when `mstatus.MIE = '1'` (or unconditionally when `priv_mode < M`) and `mie[cause] = '1'`.
   - Saves the next-to-execute bundle PC (`pc_exec_reg` of the interrupted bundle), suppresses that bundle's writes, updates `mcause` with MSB=`1`, and redirects fetch to `mtvec` in 1 clean cycle.
   - `MRET` returns directly to `mepc`, re-executing the interrupted bundle cleanly with zero lost or duplicated bundles.
3. **Top-Level Ports (`mahoraga_core` / `mahoraga_top_min`):**
   - `irq_timer_i : in std_logic := '0'`
   - `irq_ext_i : in std_logic := '0'`
   - `imem_fault_i : in std_logic := '0'`
   - `dmem_fault_i : in std_logic := '0'`
   - `dmem_fault_addr_i : in xlen_t := (others => '0')`
