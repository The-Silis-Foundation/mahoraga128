<!-- SPDX-License-Identifier: Apache-2.0 -->
# Mahoraga Option C — Split/Merge TTA-SMT (`docs/smt_split_merge.md`)

**Status:** Specification (scheduled for **Phase 4 / Layer 3** — see [roadmap_v07_linux.md](roadmap_v07_linux.md)).

**Split/Merge TTA-SMT** turns a single 8-bus Mahoraga core into either **two independent 4-bus SMP harts** (`Split Mode`) for OS throughput and interrupt responsiveness, or **one unified 8-bus compute core** (`Merged Mode`) for peak ILP/SWAR kernels — without duplicating the expensive `ALU_SWAR`, `LSU`, `MUL_DIV`, or `SHIFT_PERM` datapaths.

---

## 1. Generics & Elaboration Constraints

- Controlled by `G_SMT_EN : boolean := false`.
- **Zero-overhead rule:** When `G_SMT_EN = false`, **zero** `GCU1` registers, arbiters, or mode-switch barriers are elaborated.
- **Elaboration assertions when `G_SMT_EN = true`:**
  - `NUM_BUSES >= 8`
  - `N_ALU_SWAR >= 2`
  - `N_LSU >= 2`
  - `G_PRIV_EN = true`
  - Sets `MARCH_CFG2[27] = '1'` (`HAS_SMT`) and reports per-hart `HART_ID` in `MARCH_CFG3[19:16]`.

---

## 2. Operating Modes (`CSR_SMT_MODE`)

Controlled by M-mode CSR `CSR_SMT_MODE` (allocated at `0x4E` in Phase 4, directly adjacent to `MARCH_CFG0..3`):
- `CSR_SMT_MODE[0] = 0`: **Merged Mode** (default at reset — `1 × 8-bus` single hart).
- `CSR_SMT_MODE[0] = 1`: **Split Mode** (`2 × 4-bus` dual-hart SMP).

### Resource Partitioning Table

| Hardware Resource | Merged Mode (`CSR_SMT_MODE = 0`) | Split Mode (`CSR_SMT_MODE = 1`) — Hart 0 | Split Mode (`CSR_SMT_MODE = 1`) — Hart 1 |
| :--- | :--- | :--- | :--- |
| **Instruction Bundle** | `1 × 128-bit` bundle from `IFETCH0` | `1 × 64-bit` compact bundle from `IFETCH0` | `1 × 64-bit` compact bundle from `IFETCH1` |
| **Transport Buses** | `BUS0..BUS7` (all 8) | `BUS0..BUS3` | `BUS4..BUS7` |
| **`ALU_SWAR`** | `ALU0` + `ALU1` | `ALU0` (dedicated) | `ALU1` (dedicated) |
| **`LSU`** | `LSU0` + `LSU1` | `LSU0` (dedicated) | `LSU1` (dedicated) |
| **Register File** | Full `RF_A` + `RF_B` (`64` regs) | Lower RF bank (`r0..r31`) | Upper RF bank (`r32..r63`, aliased as `r0..r31`) |
| **Boolean Guards** | `B0`, `B1` | `B0` (private) | `B1` (private) |
| **Control / CSR (`GCU`)** | `GCU0` (`PC0`, `REPEAT0`, `priv0`) | `GCU0` (`PC0`, `REPEAT0`, `priv0`) | `GCU1` (`PC1`, `REPEAT1`, `priv1`, `stvec1`, `sepc1`, ...) |
| **`MUL0` & `SHIFT0`** | Exclusive to `Hart 0` | **2:1 round-robin arbiter** (with 1-cycle stall on contention) | **2:1 round-robin arbiter** (with 1-cycle stall on contention) |
| **MMU / TLB** | `Hart 0` `satp0` / TLB | `satp0` (ASID-tagged) | `satp1` (ASID-tagged) |

*Because `MUL0` and `SHIFT0` are shared rather than duplicated, Split Mode adds only a second lightweight `GCU1` PC/CSR bank, arbiter muxes, and dual 64-bit fetch alignment.*

---

## 3. Shared FU Arbitration Rules (`MUL0`, `SHIFT0`)

In Split Mode, both harts may issue a `MUL0` or `SHIFT0` trigger on the same cycle:
1. A fair **2-to-1 round-robin arbiter** grants one hart the FU trigger and asserts `stall_hart(loser) = '1'` for the single contention cycle.
2. Each hart keeps its own `last_winner` tag alongside the FU's registered result, or holds the losing hart until the granted trigger's result is captured, guaranteeing **zero cross-hart result corruption** under arbitrary backpressure or `REPEAT` loops.
3. Non-shared resources (`BUS0..3`/`ALU0`/`LSU0` vs. `BUS4..7`/`ALU1`/`LSU1`) never contend and sustain full 2-hart simultaneous execution.

---

## 4. Mode-Switch Drain Barrier Semantics

Switching `CSR_SMT_MODE` is strictly privileged (M-mode only; traps as illegal instruction in S/U-mode) and atomic:

### Split (`1`) → Merged (`0`)
1. `Hart 0` requests merge via `CSR_SMT_MODE <= 0`.
2. Hardware signals `Hart 1` to drain any in-flight `LSU1` / `MUL0` / `SHIFT0` / `PTW` operations.
3. Once `Hart 1` reaches an instruction boundary with zero outstanding transactions, hardware asserts `hart1_parked = '1'`, saves `PC1` into `CSR_HART1_PC`, and gates `IFETCH1`.
4. `Hart 0` clears `stall_mode_switch`, claims `BUS4..7`, `ALU1`, `LSU1`, and full `RF_A`/`RF_B`, and resumes fetching 128-bit bundles.

### Merged (`0`) → Split (`1`)
1. `Hart 0` configures `CSR_HART1_PC` (and `satp1` / `stvec1` if needed), then writes `CSR_SMT_MODE <= 1`.
2. Hardware drains all in-flight `BUS4..7` / `ALU1` / `LSU1` / `MUL0` / `SHIFT0` operations initiated by `Hart 0`.
3. Hardware partitions `BUS0..3` / `ALU0` / `LSU0` to `Hart 0` and `BUS4..7` / `ALU1` / `LSU1` to `Hart 1`, switches both fetchers to 64-bit compact bundle mode, and unparks `Hart 1` at `CSR_HART1_PC`.

---

## 5. Linux SMP Integration Model

- **Normal multitasking:** Kernel runs in **Split Mode** (`2` online CPUs in `/proc/cpuinfo`, standard scheduler + PLIC/CLINT IPIs).
- **High-throughput compute / `ioctl` / SWAR accelerator burst:** Kernel offlines `CPU1` (via `cpu_down(1)` / parking idle loop with `WFI`), executes the M-mode/SBI merge barrier (`CSR_SMT_MODE <= 0`), runs the 128-bit 8-bus compute kernel on `CPU0`, and re-splits (`CSR_SMT_MODE <= 1`) on exit.
- **Deterministic real-time mode:** One hart can be isolated (`isolcpus=1`) on dedicated `BUS4..7`/`ALU1`/`LSU1` with zero contention from Linux housekeeping on `Hart 0` (avoiding `MUL0`/`SHIFT0`).
