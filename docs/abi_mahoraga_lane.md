# Mahoraga-64 Bus-Leasing Lane ABI (`sys_mahoraga_lane`)

**Status:** Proposed / Frozen for Post-Parallelisation Implementation  
**Target:** `mahoraga64` (`XLEN=64`, `G_PRIV_EN=true`, `G_MMU_EN=true`, `G_SMT_EN=true`)  
**Privilege Gate:** `CAP_SYS_RAWIO` (root / hardware-control daemon only)

---

## 1. Motivation

Mahoraga-64 is a Transport Triggered Architecture (TTA) with independently controllable move buses (`NUM_BUSES` = 4 or 8) and Split/Merge SMT (`CSR_SMT_MODE`). When running Linux `7.4.0-rc7`, a real-time driver or custom protocol engine (bit-banged UART/SPI/CAN/I2S, waveform generator, deterministic packet parser) can **lease** 1–2 dedicated move buses as a zero-jitter bare-metal execution lane ("Thread 1") without disrupting Linux running on the remaining buses ("Thread 0").

`sys_mahoraga_lane` defines a single, protocol-agnostic Linux syscall interface for discovering, allocating, loading, starting/stopping, and communicating with a leased hardware lane.

---

## 2. Syscall Signature

```c
#include <linux/types.h>

long sys_mahoraga_lane(int cmd, void __user *arg, size_t size);
```

- Requires `capable(CAP_SYS_RAWIO)`; otherwise returns `-EPERM`.
- Returns `-ENODEV` if `MARCH_CFG` reports `G_SMT_EN == 0` (non-SMT core builds).
- Validates `size` against the command struct size; returns `-EINVAL` on mismatch.

---

## 3. Commands

| Command | ID | `arg` struct | Return value | Description |
| :--- | :---: | :--- | :--- | :--- |
| `LANE_QUERY` | `0` | `struct mahoraga_lane_caps` | `0` | Returns `MARCH_CFG0..3`, total/free bus masks, partitionable FU slice mask, and lane scratchpad size/base. |
| `LANE_ALLOC` | `1` | `struct mahoraga_lane_alloc` | `lane_fd >= 0` | Reserves `1` or `2` dedicated move buses and an optional FU slice mask. Returns an anon-inode file descriptor owning the lease. |
| `LANE_LOAD` | `2` | `struct mahoraga_lane_load` | `0` | Copies a flat position-independent (PIC) Mahoraga64 bundle blob into non-paged lane scratchpad memory (`I-fetch` + data scratchpad). |
| `LANE_START` | `3` | `struct mahoraga_lane_ctrl` | `0` | Splits Thread 1 onto the leased buses via `CSR_SMT_MODE` and begins executing from `entry_offset`. |
| `LANE_STOP` | `4` | `struct mahoraga_lane_ctrl` | `0` | Asserts the mandatory hardware halt/reset kill switch on Thread 1 and merges the buses back into Thread 0 (Linux). |

Closing `lane_fd` (including on process crash or `SIGKILL`) **unconditionally** executes `LANE_STOP` and releases the bus/FU reservation so a dead userspace daemon can never strand hardware buses.

---

## 4. Data Structures

```c
struct mahoraga_lane_caps {
	__u32 march_cfg[4];
	__u32 total_bus_mask;
	__u32 free_bus_mask;
	__u32 partitionable_fu_mask;
	__u32 reserved;
	__u64 scratchpad_bytes;
	__u64 ring_max_bytes;
};

struct mahoraga_lane_alloc {
	__u32 lane_fd;        /* out: unused on input */
	__u32 bus_mask;       /* in: 1 or 2 free buses */
	__u32 fu_slice_mask;  /* in: optional dedicated FU slices */
	__u32 flags;          /* in: reserved (0) */
	__u64 ring_bytes;     /* in: shared TX/RX ring size (page-aligned) */
};

struct mahoraga_lane_load {
	__u32 lane_fd;
	__u32 entry_offset;
	__u64 blob_ptr;       /* userspace pointer to flat PIC bundle blob */
	__u64 blob_size;
};

struct mahoraga_lane_ctrl {
	__u32 lane_fd;
	__u32 flags;
};
```

---

## 5. Lock-Free Shared Memory (`mmap(lane_fd)`)

Calling `mmap(NULL, ring_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, lane_fd, 0)` maps a single non-paged, physically contiguous TX/RX ring buffer shared between Linux (Thread 0) and the bare-metal lane (Thread 1):

- **Producer/consumer indices:** Single-producer, single-consumer (SPSC) head/tail pointers placed on separate cache lines (`64 B` aligned) to eliminate false sharing.
- **No locks or syscalls on the hot path:** Thread 0 writes TX frames and updates `tx_head`; Thread 1 polls `tx_head` from its scratchpad loop and publishes RX frames via `rx_head`.
- **Optional completion IRQ:** Thread 1 may raise a dedicated software-to-PLIC line when batching completes or on ring overflow.

---

## 6. Bare-Metal Lane Execution Contract

Code loaded via `LANE_LOAD` executes directly on Thread 1 with deterministic cycle timing and strict isolation invariants:

1. **No `ECALL` / no `musl` / no syscalls:** The lane blob is self-contained flat Mahoraga64 bundles.
2. **No `Sv39` page faults inside the hot loop:** Both the lane instruction stream and its shared ring buffer reside in pinned, non-paged memory / scratchpad.
3. **Hard hardware kill switch:** Thread 0 can halt and reset Thread 1 at any cycle via `CSR_SMT_MODE`, guaranteeing Linux can always reclaim leased buses regardless of lane hang or infinite loop.

---

## 7. Hardware Isolation & PHY Scope Notes

- **I-fetch scratchpad:** Thread 1 executes out of dedicated local instruction scratchpad (`imem1`) or a conflict-free SRAM bank so DDR2/cache refill stalls on Thread 0 never introduce timing jitter into Thread 1.
- **LSU / memory priority:** Arbiters must assign deterministic priority or dedicated bank routing for lane scratchpad accesses; shared DDR2 traffic is excluded from hard real-time budgets.
- **FU slicing:** When `fu_slice_mask` leaves an FU shared across Thread 0 and Thread 1, `smt_arbiter` enforces strict round-robin/priority gating; hard zero-jitter loops should lease dedicated FU slices.
- **High-speed PHY boundary:** For links whose serial bit rate exceeds the soft-core clock (e.g., 1080p HDMI TMDS, 1 GbE, USB HS), a thin fixed-function `OSERDES` / `ODDR` / SERDES PHY shim is required at the I/O pins; the leased TTA lane handles protocol framing, encoding, CRC, and control at word rate.
