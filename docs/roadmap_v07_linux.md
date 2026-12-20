<!-- SPDX-License-Identifier: Apache-2.0 -->
# Mahoraga `v0.7+` Phased Architecture & Linux Roadmap (`docs/roadmap_v07_linux.md`)

A segregated, gate-driven engineering roadmap from **`v0.6` (Sv32 Linux 5.0.0 booted via software emulation)** to **native 64-bit Linux + Option C Split/Merge TTA-SMT**. Each phase has explicit exit criteria and mandatory lockstep gates.

---

## Phase 1 — Native RV Linux Boot Comparison *(Current Docs/Bench Pass)*
- **Scope:** Inspect existing `VexRiscv GenFull`, `CV32A6`, and `NaxRiscv OoO` Verilator simulation harnesses against `Mahoraga v0.6`'s measured `rv32nommu` (`57.94 HCPI`) and `Sv32` (`97.83 HCPI`) Linux boots.
- **Exit Criteria:**
  - `docs/benchmarks.md` Section 13 updated with measured native RV Linux boot numbers or exact harness capability status for each baseline core.
  - Zero RTL changes (`git diff d9d0627 -- rtl/` empty).

---

## Phase 2 — Layer 1 Hardware (All Tiers, `v0.7`) *(Complete)*
- **Scope:**
  1. Implement read-only `MARCH_CFG0..3` CSRs (`0x4A..0x4D`) per [arch_discovery.md](arch_discovery.md) (0 FFs, synthesized from VHDL generics).
  2. Recover **`~95–105 MHz`** on live `tierB_linux_lat2` / `tierC_linux_lat2` in Vivado 2024.1 OOC by breaking the `pc_fetch_reg` / `lsu0.base_reg → last_*tlb_reg → mmu_stall_o → scause/stval/CE` critical path (register `LSU0` effective address or add a registered L0 lookup stage).
  3. Add **`G_BUNDLE_W = 64`** compact 64-bit bundle encoding for `NUM_BUSES <= 4` configurations (`Mahoraga-Pico` and `Mahoraga-Linux`), halving instruction memory bandwidth and code size.
- **Exit Criteria & Gates:**
  - `make test`, `make test-generics`, `make test-stalls`, `make test-realtime`, `make test-verif`, `make test-priv`, `make test-mmu`, `make test-linux-soc`, `make test-linux-sv32` all PASS.
  - New `make test-arch-discovery` gate verifies `MARCH_CFG0..3` match configured generics across 4-bus and 8-bus builds.
  - Vivado 2024.1 OOC confirms `tierB_linux_lat2` & `tierC_linux_lat2` timing recovery (`>= 95 MHz` target) with `0` LUT overhead when optional features are disabled.

---

## Phase 3 — Layer 2 Hardware (64-bit Native Linux Generics, `v0.8`) *(Complete)*
- **Scope:**
  1. **`G_MMU_MODE = SV39`** (`XLEN = 64`): 3-level Sv39 page-table walker (4 KiB / 2 MiB / 1 GiB pages), `ASID`-tagged L0/L1 TLB, `satp` 64-bit layout.
  2. **`G_CACHE_EN : boolean := false`**: Parameterized `I$`/`D$` (configurable KiB via `ICACHE_KB`/`DCACHE_KB`), `AXI4` / `Wishbone` external bus bridge, hardware `FENCE.I` coherence.
  3. **`G_ATOMIC_EN : boolean := false`**: Hardware `LR.W/D` / `SC.W/D` reservation station + minimal **PLIC** external interrupt controller.
  4. **`G_BP_EN : boolean := false`** (optional): Lightweight BTB + 2-bit saturating branch predictor to reduce flush penalty on scalar Linux control flow.
- **Exit Criteria & Gates:**
  - `G_MMU_MODE=NONE`, `G_CACHE_EN=false`, `G_ATOMIC_EN=false`, `G_BP_EN=false` produce **0 extra LUTs** and pass all `v0.7` gates identically.
  - New `make test-sv39` and `make test-cache-atomic` GHDL lockstep suites PASS (including `G_STALL_STRESS=true` under cache-miss backpressure).
  - Vivado OOC PPA recorded for `Mahoraga-Linux` (4B/64b + Sv39 + I$/D$).

---

## Phase 4 — Layer 3 Hardware (Option C Split/Merge TTA-SMT, `v0.9`) *(Complete)*
- **Scope:**
  1. Implement `G_SMT_EN : boolean := false` per [smt_split_merge.md](smt_split_merge.md) (requires `NUM_BUSES >= 8`, `N_ALU >= 2`, `N_LSU >= 2`, `G_PRIV_EN = true`).
  2. Add `GCU1` (`PC1`, `REPEAT1`, shadow priv CSRs), 2-to-1 fair round-robin arbiter on shared `MUL0`/`SHIFT0`, and atomic `CSR_SMT_MODE` drain barrier.
- **Exit Criteria & Gates:**
  - New `make test-smt` GHDL lockstep test verifies:
    - Split Mode dual-hart independent execution + concurrent `MUL0`/`SHIFT0` contention correctness.
    - Merged Mode 128-bit 8-bus execution with `Hart 1` parked.
    - Repeated `Split → Merged → Split` barrier transitions with in-flight `LSU`/`MUL`/`PTW` transactions and zero dropped/corrupted writes.

---

## Phase 5 — Native Linux Software Stack (`v1.0`)
- **Scope:**
  1. Upstream-style **LLVM backend** (`lib/Target/Mahoraga`) + **`lld`** linker targeting both `64b` (4-bus) and `128b` (8-bus) bundles.
  2. Static **`musl` + BusyBox** rootfs cross-compiled natively for Mahoraga.
  3. **`arch/mahoraga`** Linux kernel port:
     - Boot-time probing of `MARCH_CFG0..3` with **Option A `ALTERNATIVES`** patching.
     - Sv39 paging, PLIC/CLINT IRQs, 8250 UART console.
     - Optional **Option C Split/Merge** SMP (`cpu_up`/`cpu_down` merge barrier for burst compute).
- **Exit Criteria & Gates:**
  - Single portable `arch/mahoraga` `vmlinux` boots natively to interactive BusyBox `/ #` on both `Mahoraga-Linux` (1-hart 4B) and `Mahoraga-SMT` (2-hart SMP 8B), verified in simulation and on FPGA silicon.
