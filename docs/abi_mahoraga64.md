<!-- SPDX-License-Identifier: Apache-2.0 -->
# Mahoraga-64 Native psABI & ELF64 Specification (`docs/abi_mahoraga64.md`)

**Status:** Frozen Draft (`v0.9.2` / Phase 5.0 baseline)
**Target Triple:** `mahoraga64-unknown-linux-musl` (bare-metal: `mahoraga64-unknown-elf`)
**Grounded in RTL:** [`rtl/core/mahoraga_pkg.vhd`](../rtl/core/mahoraga_pkg.vhd), [`rtl/core/mahoraga_core.vhd`](../rtl/core/mahoraga_core.vhd), [`docs/encoding.md`](encoding.md), [`docs/arch_discovery.md`](arch_discovery.md), [`docs/priv_traps.md`](priv_traps.md).

---

## 1. Baseline Target Profile (`mahoraga64-base`)

Every portable `mahoraga64` binary, library, and Linux `vmlinux` image targets the following lowest-common-denominator RTL profile:

| Generic / Parameter | Value | Notes |
| :--- | :---: | :--- |
| `XLEN` | `64` | 64-bit integer datapath, pointers, and registers |
| `NUM_BUSES` | `4` | Active transport buses `BUS0..BUS3` |
| `G_BUNDLE_W` | `64` | Fixed 64-bit compact bundle, `PC_INC = 8` bytes |
| `G_ALU_LATENCY` | `2` | 2-cycle registered ALU (safe across all clock targets) |
| `G_PRIV_EN` | `true` | M (`11`) / S (`01`) / U (`00`) privilege rings & trap CSRs |
| `G_MMU_EN` | `true` | **Sv39** 3-level paging (`satp.MODE = 8`) |
| `G_ATOMIC_EN` | `true` | `LR.W`/`SC.W`/`LR.D`/`SC.D` hardware reservation |
| Endianness | Little-endian | `ELFDATA2LSB` |
| Alignment | Natural | 8-byte bundle alignment; 16-byte stack alignment |
| Floating-Point | Soft-FP (`soft`) | No FPU assumed in `mahoraga64-base` (`MARCH_CFG1.N_FPU = 0`) |

### Why 64-Bit Compact 4-Bus Bundles Are the Universal ABI
1. **Single binary across tiers:** A `G_BUNDLE_W=64`, `NUM_BUSES=4` instruction stream executes natively on:
   - 4-bus **`Mahoraga-Linux`** (`XLEN=64`, `G_BUNDLE_W=64`, `Sv39`), **and**
   - each independent hardware thread of 8-bus **`Mahoraga-SMT`** in Split Mode (`G_SMT_EN=true`), where `BUS0..3` feed Hart 0 and `BUS4..7` feed Hart 1 as two parallel 64-bit sub-bundles.
2. **Forward acceleration via `ALTERNATIVES`:** On 8-bus `G_BUNDLE_W=128` cores, boot-time feature discovery via `MARCH_CFG0..3` (`0x4A..0x4D`) patches hot kernel paths (`memcpy`, `memset`, checksum, crypto) to 128-bit 8-bus SWAR bursts without breaking ABI compatibility.

---

## 2. Register Allocation Map

### 2.1 Physical RF Constraints in `G_BUNDLE_W = 64`
Per `gen_hdr_64` in [`rtl/core/mahoraga_core.vhd`](../rtl/core/mahoraga_core.vhd#L409-L428):
- **Header RF group `[54:40]`:** `RFR0 = [54:50]`, `RFR1 = [49:45]`, `RFW0 = [44:40]` — **direct 5-bit indexing only** (`rfr_ind = '0'`, `rfw_ind = '0'`).
- **Directly addressable GPRs:** **`r0..r31`** (`RF_A`, 32 × 64-bit, **`2R/1W`** per bundle).
- **`RF_B` (`r32..r63`):** Not directly addressable in `G_BUNDLE_W=64`; reserved for 128-bit `ALTERNATIVES` / firmware fast paths.
- **No hardwired `x0` by default:** `CSR_RF_SINK` (`0x03`) can optionally suppress writes to one register index. In `mahoraga64-base`, **`r0` is designated `zero`**; boot firmware (`_start` / `head.S`) writes `CSR_RF_SINK = (1 << 6) | 0 = 0x40` so `r0` reads as `0` and drops writes.
- **`BOOL_RF`:** 2 × 1-bit guard registers (`B0`, `B1`), both **caller-saved** (saved/restored in `struct pt_regs` across traps/interrupts).

### 2.2 Architectural Register Assignment (`r0..r31`)

| Phys | ABI Name | Saver | Role / Purpose |
| :---: | :--- | :---: | :--- |
| `r0` | `zero` | Constant | Hardwired `0` via `CSR_RF_SINK = 0x40` (reads `0`, drops writes) |
| `r1` | `ra` | Caller | Return address (copied from `CSR_LINK` on non-leaf entry) |
| `r2` | `sp` | Callee | Stack pointer (**16-byte aligned** at all public call boundaries) |
| `r3` | `gp` | Unallocatable | Global pointer (linker relaxation / static base) |
| `r4` | `tp` | Unallocatable | Thread pointer (TLS in user mode; `struct task_struct *current` in kernel) |
| `r5` | `t0` | Caller | Temporary / linker veneer / **syscall/trap scratch** |
| `r6` | `t1` | Caller | Temporary / LLVM lowering scratch |
| `r7` | `t2` | Caller | Temporary |
| `r8` | `s0` / `fp` | Callee | Saved register / optional frame pointer |
| `r9` | `s1` | Callee | Saved register |
| `r10` | `a0` | Caller | Arg 0 / **Return value 0** / Syscall return (`-errno` on error) |
| `r11` | `a1` | Caller | Arg 1 / Return value 1 (128-bit returns) |
| `r12` | `a2` | Caller | Arg 2 |
| `r13` | `a3` | Caller | Arg 3 |
| `r14` | `a4` | Caller | Arg 4 |
| `r15` | `a5` | Caller | Arg 5 |
| `r16` | `a6` | Caller | Arg 6 |
| `r17` | `a7` | Caller | Arg 7 / **Linux syscall number** |
| `r18..r27` | `s2..s11` | Callee | Saved registers (10 regs) |
| `r28..r31` | `t3..t6` | Caller | Temporaries (4 regs) |

> **Summary:** 12 callee-saved (`sp`, `s0..s11` — note `fp = s0`), 15 caller-saved (`ra`, `a0..a7`, `t0..t6`), 3 fixed (`zero`, `gp`, `tp`).

### 2.3 Calling Convention Rules
1. **Stack growth:** Downward (toward lower addresses).
2. **Stack alignment:** `sp % 16 == 0` at every `CALL` boundary and upon trap entry.
3. **Scalar arguments:** First 8 integer/pointer arguments in `a0..a7`; additional arguments passed on the stack in 8-byte slots (16-byte aligned for 128-bit scalars).
4. **Return values:** Up to 64 bits in `a0`; 65..128 bits in `{a0 (lo), a1 (hi)}`; aggregates `> 16` bytes returned via hidden pointer passed in `a0` (shifting explicit args to `a1..a7`).
5. **Variadic functions (`va_list`):** All variadic args occupy consecutive 8-byte slots in the standard `a0..a7` / stack layout; caller never leaves holes for `< 64`-bit promoted args (`char`/`short` promoted to 64-bit `int`).
6. **Red zone:** **None** (interrupts/traps may immediately save state below `sp`).

### 2.4 `struct pt_regs` Layout (`entry.S`, 304 bytes, 16-byte aligned)

| Offset | Field | Size | Description |
| :---: | :--- | :---: | :--- |
| `0x000` | `regs[0]` (`sepc`) | 8 | Saved `sepc` (faulting / `ECALL` bundle PC) |
| `0x008..0x0F8` | `regs[1..31]` (`r1..r31`) | 248 | `ra`, `sp`, `gp`, `tp`, `t0..t2`, `s0..s1`, `a0..a7`, `s2..s11`, `t3..t6` |
| `0x100` | `sstatus` | 8 | Saved `sstatus` |
| `0x108` | `stval` | 8 | Saved `stval` |
| `0x110` | `scause` | 8 | Saved `scause` |
| `0x118` | `flags` | 8 | Saved `CSR_FLAGS` (`[0]=Z, [1]=C, [2]=ANY, [3]=ALL, [4]=EVENT, [5]=B0, [6]=B1`) |
| `0x120` | `orig_a0` | 8 | Original `a0` for syscall restart (`-ERESTARTSYS`) |
| `0x128` | `reserved` | 8 | Padding to 304 bytes (multiple of 16) |

Total `sizeof(struct pt_regs) == 304` (`0x130`, 16-byte aligned).

---

## 3. Linux Syscall ABI (`ECALL`)

| Role | Register | Convention |
| :--- | :---: | :--- |
| Syscall number (`__NR_*`) | `a7` (`r17`) | Standard `asm-generic/unistd.h` numbering |
| Arguments 0..5 | `a0..a5` (`r10..r15`) | 64-bit integer / pointer |
| Return value | `a0` (`r10`) | `>= 0` success; `-4095..-1` negative `-errno` |
| Clobbered | `a0`, `t0..t6`, `BOOL_RF`, `CSR_FLAGS` | All other GPRs preserved across `ECALL` |
| Trigger | `IMM(0) -> GCU0.TRIG_SYS` | Encodes `ECALL` (cause `8` from U-mode, `9` from S-mode) |
| Resume PC | **`sepc += 8`** | Kernel advances `pt_regs->sepc` by 8 bytes (one 64-bit bundle) before `SRET` |

---

## 4. ELF64 Specification (`EM_MAHORAGA`)

### 4.1 ELF Header Fields
- **`EI_CLASS`:** `ELFCLASS64` (`2`)
- **`EI_DATA`:** `ELFDATA2LSB` (`1`, little-endian)
- **`EI_OSABI`:** `ELFOSABI_NONE` (`0`)
- **`e_machine`:** **`EM_MAHORAGA = 0x4D48`** (`19784`, ASCII `'MH'` — unregistered private experimental ID; verified free in `llvm-mahoraga128` LLVM `24.0.0git` `llvm/include/llvm/BinaryFormat/ELF.def`)
- **`e_flags`:**

| Bitmask | Name | Meaning |
| :---: | :--- | :--- |
| `0x0001` | `EF_MAHORAGA_B64` | 64-bit compact 4-bus bundles (`G_BUNDLE_W=64`, default psABI) |
| `0x0002` | `EF_MAHORAGA_B128` | 128-bit full 8-bus bundles (`G_BUNDLE_W=128`) |
| `0x0004` | `EF_MAHORAGA_SOFT_FP` | Software floating-point ABI |
| `0x0008` | `EF_MAHORAGA_NO_ATOMICS` | Built without `LR`/`SC` hardware atomics |

### 4.2 Relocation Table (Static Linking, `R_MAHORAGA_*`)

Matches the exact `G_BUNDLE_W=64` payload bitfields from [`rtl/core/mahoraga_core.vhd`](../rtl/core/mahoraga_core.vhd#L446-L482):

| Code | Name | Calculation | Target Field |
| :---: | :--- | :--- | :--- |
| `0` | `R_MAHORAGA_NONE` | None | — |
| `1` | `R_MAHORAGA_64` | `S + A` | 64-bit data word |
| `2` | `R_MAHORAGA_32` | `S + A` | 32-bit data word |
| `3` | `R_MAHORAGA_IMM19_S` | `sext19(S + A)` | `FMT=00` bundle `[18:0]` (signed 19-bit imm) |
| `4` | `R_MAHORAGA_IMM19_PCREL` | `sext19(S + A - P)` | `FMT=00` bundle `[18:0]` (PC-relative offset) |
| `5` | `R_MAHORAGA_IMM32_S` | `sext32(S + A)` | `FMT=10` bundle `[31:0]` (signed 32-bit imm) |
| `6` | `R_MAHORAGA_ABS_LO32` | `(S + A) & 0xFFFFFFFF` | `FMT=10` bundle `[31:0]` (low 32b of 64-bit addr) |
| `7` | `R_MAHORAGA_ABS_HI32` | `((S + A) >> 32) & 0xFFFFFFFF` | `FMT=10` bundle `[31:0]` (high 32b of 64-bit addr) |
| `8` | `R_MAHORAGA_CALL` | `sext32(S + A)` | `FMT=10` `IMM(addr) -> GCU0.TRIG_CALL` (`[31:0]`) |
| `9` | `R_MAHORAGA_JUMP` | `sext32(S + A)` | `FMT=10` `IMM(addr) -> GCU0.TRIG_JUMP` (`[31:0]`) |
| `10` | `R_MAHORAGA_PCREL_HI32` | `((S + A - P) >> 32)` | `FMT=10` bundle `[31:0]` (for PIC/kernel high-VA) |
| `11` | `R_MAHORAGA_PCREL_LO32` | `(S + A - P) & 0xFFFFFFFF` | `FMT=10` bundle `[31:0]` (low 32b PC-relative) |

> **Code model default:** `medium` / `static` (`-mcmodel=medany` equivalent for kernel `0xFFFF_FFFF_8000_0000` high-VA and `medlow` for user ELF below 2 GiB using single `FMT=10` `IMM32`!).

---

## 5. LLVM Operation → 64-Bit Compact Bundle Lowering Contract

All bus source codes below are verified directly against `decode_src_sock` in [`rtl/core/mahoraga_pkg.vhd`](../rtl/core/mahoraga_pkg.vhd#L317-L378) and destination codes in [`rtl/core/mahoraga_core.vhd`](../rtl/core/mahoraga_core.vhd#L677-L819) for `NUM_BUSES = 4`, `G_BUNDLE_W = 64`:

- **BUS0 `SRC`:** `0=NONE`, `1=IMM`, `2=RFR0`, `3=RFR2`, `4=ALU0.RES`, `5=ALU1.RES`, `6=LSU0.RDATA`, `7=GCU0.CSR`
- **BUS1 `SRC`:** `0=NONE`, `1=IMM`, `2=RFR1`, `3=RFR2`, `4=ALU0.RES`, `5=SHIFT0.RES`, `6=LSU1.RDATA`, `7=GCU0.PC`
- **BUS2 `SRC`:** `0=NONE`, `1=IMM`, `2=RFR0`, `3=RFR2`, `4=ALU1.RES`, `5=SHIFT0.RES`, `6=MUL0.RES`, `7=LSU0.RDATA`
- **BUS3 `SRC`:** `0=NONE`, `1=IMM`, `2=RFR0`, `3=RFR3`, `4=ALU0.RES`, `5=MUL0.RES`, `6=LSU1.RDATA`, `7=B0`

### 5.1 Canonical Lowering Sequences (`G_ALU_LATENCY = 2`)

| Operation | Canonical 64-Bit Compact Bundle Sequence (`FMT`) |
| :--- | :--- |
| **`MOV rd, rs`** | `FMT=01`: `BUS0: RFR0(rs) -> RFW0(rd)` |
| **`LI rd, imm19`** | `FMT=00`: `BUS0: IMM(imm19) -> RFW0(rd)` |
| **`LI rd, imm32`** | `FMT=10`: `BUS0: IMM(imm32) -> RFW0(rd)` |
| **`LI rd, imm64`** | 1. `FMT=10`: `IMM(hi32) -> RFW0(rd)` <br> 2. `FMT=01`: `RFR0(rd) -> SHIFT0.A` <br> 3. `FMT=00`: `IMM(32) -> SHIFT0.TRIG_SLL` *(or `BUS0: IMM(32)` + `BUS1`)* <br> 4. `2× NOP` -> `SHIFT0.RES -> RFW0(rd)` <br> 5. `FMT=10`: `IMM(lo32) -> RFW0(t0)` *(zero-ext masked)* <br> 6. `ALU0.OR(rd, t0) -> rd` |
| **`ADD rd, rs1, rs2`** | 1. `FMT=01`: `BUS0: RFR0(rs1) -> ALU0.A` <br> 2. `FMT=01`: `BUS0: RFR0(rs2) -> ALU0.TRIG_ADD` *(dst=5)* <br> 3. `FMT=01`: `NOP` *(2-cycle ALU latency)* <br> 4. `FMT=01`: `BUS0: ALU0.RES -> RFW0(rd)` |
| **`SUB / AND / OR / XOR`** | Identical to `ADD` with `ALU0.TRIG_<OP>` (`dst = 6, 11, 12, 13`) |
| **`SLL / SRL / SRA rd, rs1, rs2`** | `BUS1: RFR1(rs1) -> SHIFT0.A` (`dst=20`) ; `BUS2: RFR0(rs2) -> SHIFT0.TRIG_<OP>` (`dst=5,6,7`), read `BUS1: SHIFT0.RES -> RFW0(rd)` |
| **`LD rd, off(rs1)`** (`B/BU/H/HU/W/D`) | 1. `FMT=01`: `BUS0: RFR0(rs1) -> LSU0.ADDR` (`dst=20`) <br> 2. `FMT=00`: `BUS0: IMM(off) -> ...` (or `BUS3: RFR0(off_r) -> LSU0.TRIG_LD_D` (`dst=23` on `BUS3` when `NUM_BUSES < 5`)) <br> 3. Wait `LSU` ready -> `BUS0: LSU0.RDATA -> RFW0(rd)` |
| **`SD rs2, off(rs1)`** (`B/H/W/D`) | 1. `FMT=01`: `BUS0: RFR0(rs1) -> LSU0.ADDR` (`dst=20`) ; `BUS1: RFR1(rs2) -> LSU0.WDATA` (`dst=27`, remapped on `NUM_BUSES < 5`) <br> 2. `FMT=01`: `BUS3: RFR0(off_r) -> LSU0.TRIG_ST_D` (`dst=24`) |
| **`LR.D rd, (rs1)`** | `BUS0: RFR0(rs1) -> LSU0.ADDR` (`20`); `BUS3: RFR0(r0) -> LSU0.TRIG_LR_D` (`27`); read `BUS0: LSU0.RDATA -> RFW0(rd)` |
| **`SC.D rd, rs2, (rs1)`** | `BUS0: RFR0(rs1) -> LSU0.ADDR` (`20`); `BUS1: RFR1(rs2) -> LSU0.WDATA` (`27`); `BUS3: RFR0(r0) -> LSU0.TRIG_SC_D` (`28`); read `BUS0: LSU0.RDATA -> RFW0(rd)` (`0` = success, `1` = failure) |
| **`BEQ/BNE/BLT rs1, rs2, target`** | 1. `BUS0: RFR0(rs1) -> ALU0.A` <br> 2. `BUS0: RFR0(rs2) -> ALU0.TRIG_CMP_EQ/LTS` (`dst=15/17`) <br> 3. `NOP` <br> 4. `BUS0: ALU0.RES -> B0` (`dst=23`) <br> 5. `FMT=00`: `B0? IMM(target) -> GCU0.TRIG_JUMP` (`dst=30` on `BUS0`, remapped `NUM_BUSES < 5`) |
| **`CALL target`** | `FMT=10`: `BUS0: IMM(target) -> GCU0.TRIG_CALL` (`dst=31` on `BUS0`); callee reads `CSR_LINK` (`0x02`) via `BUS0: IMM(0x02) -> GCU0.TRIG_CSR_RD` (`dst=27`), then `BUS0: GCU0.CSR -> RFW0(ra)` |
| **`RET`** | `FMT=01`: `BUS0: RFR0(ra) -> GCU0.TRIG_JUMP` (`dst=30`) |
| **`CSRR rd, csr`** | `FMT=00`: `BUS0: IMM(csr) -> GCU0.TRIG_CSR_RD` (`dst=27`); next bundle `BUS0: GCU0.CSR -> RFW0(rd)` |
| **`CSRW csr, rs`** | 1. `FMT=01`: `BUS0: RFR0(rs) -> GCU0.A` (`dst=21`) <br> 2. `FMT=00`: `BUS0: IMM(csr) -> GCU0.TRIG_CSR_WR` (`dst=28`) |
| **`ECALL`** | `FMT=00`: `BUS0: IMM(0) -> GCU0.TRIG_SYS` (`dst=29`, `G_PRIV_EN=true`) |
| **`SRET`** | `FMT=00`: `BUS0: IMM(3) -> GCU0.TRIG_SYS` (`dst=29`) |
| **`SFENCE.VMA`** | `FMT=00`: `BUS0: IMM(4) -> GCU0.TRIG_SYS` (`dst=29`) |
| **`FENCE.I`** | `FMT=00`: `BUS0: IMM(5) -> GCU0.TRIG_SYS` (`dst=29`) |

> **4-bus `IMM` note on `LSU0.TRIG_*`:** In `FMT=00` (`IMM19`), only `BUS0` and `BUS1` are present; `LSU0.TRIG_*` (`dst=15..28`) resides on `BUS3` (`FMT=01`). Therefore, non-zero load/store offsets in `mahoraga64-base` either load `IMM(off)` into `t0` first, or compute `eff = rs1 + off` into `LSU0.ADDR` and trigger with `r0` (`0`) on `BUS3`. A future `v1` encoding refinement may alias `LSU0.TRIG_LD_D`/`ST_D` on `BUS0` for 1-bundle offset loads/stores.
