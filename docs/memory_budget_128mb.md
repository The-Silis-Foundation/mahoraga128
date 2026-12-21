# Mahoraga64 Memory Budget & 128 MiB DDR2 Feasibility

All baseline figures below are measured directly from the live **Linux `7.4.0-rc7-mahoraga64` (`#82`)** `CONFIG_MMU=y` `Sv39` build with embedded static `musl-1.2.5` + `BusyBox 1.36.1` `initramfs`.

---

## 1. Verified Live Footprint (64 MiB Simulation RAM)

From `llvm-size vmlinux` (`#82`) and file sizes:

| Artifact / Section | Bytes | MiB | Notes |
| :--- | ---: | ---: | :--- |
| `vmlinux` `.text` (incl. `init` & `initramfs`) | `31,528,084` | `30.07` | Unpacked sequential 64-bit TTA bundles |
| `vmlinux` `.data` | `1,184,944` | `1.13` | Kernel RW data + rodata |
| `vmlinux` `.bss` | `198,065` | `0.19` | Zero-initialized kernel state |
| **Total `vmlinux` (`dec`)** | **`32,911,093`** | **`31.39`** | `34M` ELF on disk (with symbols) |
| Static `busybox` (`1.36.1` + `musl-1.2.5`) | `~3,880,000` | `3.70` | Single static `EM_MAHORAGA` ELF64 |

From live `free` at the interactive `# ` prompt (`64 MiB` simulated RAM):

```text
              total        used        free      shared  buff/cache   available
Mem:          33160        2468       26664        3740        4028       25744
Swap:             0           0           0
```

Kernel boot report: `Memory: 30716K/64512K available (29368K kernel code, 555K rwdata, 220K rodata, 1816K init, 193K bss, 33168K reserved, 0K cma-reserved)`.

---

## 2. Extrapolated 128 MiB DDR2 Budget (Nexys A7-100T)

| Configuration | Kernel `.text` / Reserved | Usable Userspace + Page Cache |
| :--- | :--- | :--- |
| **Current** (unpacked sequential bundles, no packetizer) | `~31–34 MiB` | **`~90–96 MiB`** |
| **Projected post-Option-A** (LLVM 4-bus TTA move packetizer) | `~10–15 MiB` (est.) | **`~108–115 MiB`** |

*Note: `BusyBox` + `musl` currently boot completely from RAM via `CONFIG_INITRAMFS_SOURCE` (no SD card required). Adding SD/SPI storage enables persistent `ext2`/`FAT32` root filesystems for larger userspace packages without consuming `initramfs` RAM.*

---

## 3. 128 MiB Workload Feasibility Matrix (`musl` static / lean)

| Tier | Workloads | Notes |
| :--- | :--- | :--- |
| **Smooth & Snappy** | `BusyBox` (`ash`, coreutils, `vi`, `grep`, `awk`), `ncurses` TUIs (`htop`, `tmux`), `dropbear` SSH, `busybox httpd` / `lighttpd`, `Lua`, `MicroPython`, `tcc`, classic `Doom` (framebuffer / SPI LCD), small native C programs | Fits comfortably in RAM with zero swapping and fast startup. |
| **Possible / Tight** | Lightweight `Python 3` scripts, `SQLite` small DBs, `git` (small repositories), `nginx` static serving, `SDL` / 2D pixel games, basic `X11` + ultra-light WM (`dwm` / `twm`) | Best paired with an SD-card rootfs so binaries do not sit permanently in `initramfs`. |
| **Out of Reach (128 MiB ceiling)** | Self-hosting `clang`/LLVM/GCC or native Linux kernel builds, modern web browsers, Electron, `GNOME` / `KDE`, `JVM` / Docker, heavy ML stacks | Exceeds 128 MiB RAM and/or single-core soft-FPGA throughput. |
