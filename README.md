# Mahoraga128 — 64-Bit Scalable TTA-SWAR Processor & Native Linux Stack

```text
           (o)            ███╗   ███╗ █████╗ ██╗  ██╗ ██████╗ ██████╗  █████╗  ██████╗  █████╗  ██╗██████╗  █████╗   
      (o) .-'-. (o)       ████╗ ████║██╔══██╗██║  ██║██╔═══██╗██╔══██╗██╔══██╗██╔════╝ ██╔══██╗███║╚════██╗██╔══██╗  
        \/  |  \/         ██╔████╔██║███████║███████║██║   ██║██████╔╝███████║██║  ███╗███████║╚██║ █████╔╝╚█████╔╝  
    (o)--[ (O) ]--(o)     ██║╚██╔╝██║██╔══██║██╔══██║██║   ██║██╔══██╗██╔══██║██║   ██║██╔══██║ ██║██╔═══╝ ██╔══██╗  
        /\  |  /\         ██║ ╚═╝ ██║██║  ██║██║  ██║╚██████╔╝██║  ██║██║  ██║╚██████╔╝██║  ██║ ██║███████╗╚█████╔╝██╗
      (o) '-.-' (o)       ╚═╝     ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝ ╚═╝╚══════╝ ╚════╝ ╚═╝
           (o)            TTA // 128-bit Transport Triggered Architecture · The Silis Foundation
```

[![LLVM / Clang-24](https://img.shields.io/badge/Compiler-llvm--mahoraga128-0969da?style=flat-square&logo=llvm)](https://github.com/The-Silis-Foundation/llvm-mahoraga128)
[![Linux 7.4 Kernel](https://img.shields.io/badge/Linux-7.4.0--rc7--mahoraga64-238636?style=flat-square&logo=linux)](https://github.com/The-Silis-Foundation/mahoraga128-linux)
[![OpenASIP Bare-Metal](https://img.shields.io/badge/Bare--Metal-openasip--mahoraga128-8957e5?style=flat-square&logo=github)](https://github.com/The-Silis-Foundation/openasip-mahoraga128)
[![ISA](https://img.shields.io/badge/ISA-Mahoraga64%20TTA--SWAR-1f6feb?style=flat-square)]()
[![ELF](https://img.shields.io/badge/ELF-EM__MAHORAGA%20(0x4D48)-d29922?style=flat-square)]()
[![MMU](https://img.shields.io/badge/MMU-Sv39-238636?style=flat-square)]()
[![Userspace](https://img.shields.io/badge/OS-Linux%207.4.0--rc7%20%2B%20musl%201.2.5%20%2B%20BusyBox%201.36.1-d29922?style=flat-square)]()
[![Lockstep](https://img.shields.io/badge/Lockstep-GHDL%201%3A1%20Verified-2ea043?style=flat-square)]()

**Mahoraga128** is a 100% open-source, vendor-independent **VHDL-2008 Transport Triggered Architecture (TTA)** processor family spanning compact deterministic MCU cores up to a **64-bit `Sv39` Linux-capable CPU** compiled with a native **LLVM/Clang-24** backend, running **static `musl-1.2.5` + `BusyBox 1.36.1`** on **Linux `7.4.0-rc7`**.

---

## Ecosystem Overview

| Repository | Role | Branch | Status |
| :--- | :--- | :--- | :--- |
| **[`mahoraga128`](https://github.com/The-Silis-Foundation/mahoraga128)** | Vendor-independent VHDL-2008 RTL, fast C simulator, assembler, GHDL lockstep tests, `musl` overlay, specs | `main` | Active (`make test-fast64` 1:1 PASS) |
| **[`llvm-mahoraga128`](https://github.com/The-Silis-Foundation/llvm-mahoraga128)** | Native LLVM/Clang-24 + LLD backend (`mahoraga64-unknown-linux-musl`, `EM_MAHORAGA 0x4D48`) | `mahoraga/main` | Active (compiles Linux 7.4, `musl`, `BusyBox`) |
| **[`mahoraga128-linux`](https://github.com/The-Silis-Foundation/mahoraga128-linux)** | Native `arch/mahoraga` Linux `7.4.0-rc7` kernel (`CONFIG_MMU=y`, `Sv39`, `serial8250`, full syscalls) | `mahoraga/main` | Active (interactive `BusyBox` `# ` shell) |
| **[`openasip-mahoraga128`](https://github.com/The-Silis-Foundation/openasip-mahoraga128)** | Bare-metal OpenASIP / TCE compiler bridge, ADF/OPP/IDF generator, and OSAL definitions | `main` | Active (early TTA co-design & bare-metal) |

---

## Architecture Highlights

- **Single-instruction (`MOVE`) TTA-SWAR datapath:** Parameterized `XLEN=32|64`, `NUM_BUSES=4|8`, `G_BUNDLE_W=64|128`, `G_ALU_LATENCY=1|2`, split register banks (`RF_A`/`RF_B`), and native `BOOL_RF` guards.
- **Full OS hardware support (generic-gated, 0 LUTs when disabled):** `G_PRIV_EN` (M/S/U privilege rings & trap CSRs), `G_MMU_EN` (`Sv39` / `Sv32` 3-level MMU + 2-tier L0/L1 TLB), `G_ATOMIC_EN` (`LR.W`/`SC.W`, `LR.D`/`SC.D`), and `G_SMT_EN` (Split/Merge SMT via `CSR_SMT_MODE`).
- **Runtime discovery:** Read-only `MARCH_CFG0..3` CSRs (`0x4A..0x4D`) expose bus count, FU inventory, `XLEN`, MMU, atomic, and SMT capabilities to Linux (`/proc/cpuinfo`).
- **SoC peripherals:** CLINT (`mtime`/`mtimecmp`), PLIC external interrupt controller, 16550A-compatible 8250 UART (`ttyS0`, `irq = 1`, `RDA` + `THRI` interrupts), and `SYSCON` poweroff/reboot (`0x5555` / `0x7777`).
- **1:1 Verification:** `make test-fast64` runs **GHDL (`--std=08 -frelaxed`) ↔ `sim/fast/mahoraga64_fast_sim.c`** lockstep across `XLEN=64`, `G_BUNDLE_W=64` (70/70 valid bundles verified).

---

## Compiler & Toolchain Stack

- **Native LLVM/Clang-24 & LLD ([`llvm-mahoraga128`](https://github.com/The-Silis-Foundation/llvm-mahoraga128)):**  
  Full C/C++ compiler targeting `mahoraga64-unknown-linux-gnu` / `mahoraga64-unknown-linux-musl` (`EM_MAHORAGA = 0x4D48`) with `SelectionDAG` lowering, GNU inline assembly, LP64 `va_arg`, `DYNAMIC_STACKALLOC` (VLAs/`alloca`), callee-saved `s0..s11` ABI (with and without `-fomit-frame-pointer`), and VLA epilogue restoration (`sp = s0 - StackSize`).
- **Bare-Metal OpenASIP / TCE Compiler ([`openasip-mahoraga128`](https://github.com/The-Silis-Foundation/openasip-mahoraga128)):**  
  Used for early TTA architectural exploration, parameterized ADF/OPP/IDF generation, behavioral `OSAL` definitions, and bare-metal `.tpef` → Mahoraga bundle lowering.

---

## Native Linux `7.4.0-rc7` & Live `BusyBox 1.36.1` Transcript

Boots `CONFIG_MMU=y` `Sv39` at `0xffffffff80100000` with `swapper_pg_dir` activated in `paging_init()`, `VMALLOC_START = 0xffffffffc0000000` (`PGD[511]`), unmodified `fs/binfmt_elf.c`, demand-paged `mmap`, COW `fork`/`wait4`, IRQ-driven `serial8250` `ttyS0` (`irq = 1`), full 64-bit `asm-generic` syscall table (`getdents64`, `newfstat`, `newfstatat`, `statx`, `reboot`, ...), and clean `syscon` `poweroff`/`reboot`:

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

---

## Documentation Index & Quickstart

- [Native `mahoraga64` psABI & ELF64 Spec](docs/abi_mahoraga64.md)
- [Memory Budget & 128 MiB DDR2 Feasibility](docs/memory_budget_128mb.md)
- [Bus-Leasing Lane ABI (`sys_mahoraga_lane`)](docs/abi_mahoraga_lane.md)
- [Reproducible `musl-1.2.5` + `BusyBox 1.36.1` Overlay](sw/userspace/README.md)
- [Benchmarks & Reference Baselines](docs/benchmarks.md)

```bash
# Run Native-64 GHDL <-> Fast-Sim 1:1 lockstep gate
make test-fast64

# Boot a compiled Linux vmlinux in the fast simulator
./build/mahoraga64_fast_sim /path/to/vmlinux --max-cycles 30000000000
```

---

## Roadmap

- **Phase 6B (Parallelisation):**  
  - *Option A:* LLVM Post-RA 4-bus TTA Move Packetizer (`.text` compression + IPC boost).  
  - *Option C:* Parallel Linux scheduler (`CSR_SMT_MODE` Split/Merge SMT) + RTL async-IRQ FU-latch safety (`rtl/core/mahoraga_core.vhd`).
- **Phase 6C (128 MiB Userspace Stack):** `Lua`, `tcc`, `ncurses`/`htop`, `dropbear`, `httpd`, SD-card rootfs (`Python 3`, `SQLite`, `git`, `Doom`).
- **Phase 6D (Performance Benchmark):** Head-to-head **Mahoraga64 vs. RV64** fixed-point 3D ASCII renderer (`cycles/frame`, IPC, bundle count, compute FPS at equal clock).
- **Phase 7 (Real Silicon & `sys_mahoraga_lane`):** Nexys A7 (128 MiB DDR2) & ZCU102 FPGA bring-up + protocol-agnostic bus-leasing ABI.

---

## License

Licensed under the [Apache License 2.0](LICENSE). All RTL in `mahoraga128` is vendor-independent VHDL-2008.
