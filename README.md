# Mahoraga v0 — Platform-Independent VHDL-2008 TTA-SWAR Processor

**Mahoraga** is a flat, coarse-grained, reprogrammable **Transport Triggered Architecture (TTA)** processor with native **SWAR (SIMD Within A Register)** capabilities, implemented in **100% vendor-independent VHDL-2008**. Rather than hardcoding foreign-ISA decoders in hardware, Mahoraga exposes fundamental primitive functional units (`ALU_SWAR`, `SHIFT_PERM`, `MUL_DIV`, `LSU`, `GCU`) over a flat home-bus fabric so guest ISAs (RV32, 6502, etc.) and data-parallel kernels can be adapted in software.

---

## Architecture Overview

```text
                    +-------------------------------------------+
                    |   128-bit Bundle Fetch & Decode (IF/EX)   |
                    |  FMT | LANE | REPEAT | HALT | RF_IDX[35]  |
                    +---------------------+---------------------+
                                          |
   +--------------------------------------v--------------------------------------+
   |              8-Bus Flat Home-Bus Transport Fabric (BUS0..BUS7)              |
   |  (Per-bus local 3b SRC & 3..5b DST maps, 3b Guards, bus_mask_t pruning)     |
   +--+----------+------------+--------------+-----------+-----------+--------+--+
      |          |            |              |           |           |        |
  +---v---+  +---v----+  +----v-----+  +-----v----+  +---v---+  +----v----+ +-v---+
  |  RF   |  | 2x ALU |  |  SHIFT   |  | MUL_DIV  |  |2x LSU |  |   GCU   | | CSR |
  | 64x   |  |  SWAR  |  |  PERM    |  | MUL/MAC/ |  | AGU + |  | PC/JMP  | |MFEAT|
  | XLEN  |  | 1x/2x/ |  |  PEXT    |  | DOT/DIV/ |  | ready |  | REPEAT  | |SINK |
  | 4R/1W |  | 4x/8x  |  | BEXT/CLZ |  |   REM    |  |  err  |  | TBL_JMP | |STAT |
  +-------+  +--------+  +----------+  +----------+  +---+---+  +---------+ +-----+
                                                         |
  imem_req_t / imem_rsp_t <------------------------------+--> dmem_req_arr_t / rsp
       (Strictly Memory-Free Core Boundary; Pluggable BRAM / AXI4 / Wishbone)
```

---

## Locked `v0` Baseline & Verification Status
- **Baseline:** `XLEN=32` (generic-tested to `64`), `NUM_BUSES=8`, `INST_WIDTH=128`, `RF_NUM_REGS=64` (`4R/1W`, packed `RF_IND`, `CSR_RF_SINK`), `2× ALU_SWAR`, `1× SHIFT_PERM`, `1× MUL_DIV` (`FU_DIV_EN=true`), `2× LSU`, `1× GCU`.
- **GHDL (`--std=08`) Lockstep Verification:**
  - `test_smoke.s`: **56 cycles** — 100% cycle-exact lockstep vs. `mahoraga_sim.py`
  - `test_hardening.s`: **113 cycles** — 100% cycle-exact lockstep vs. `mahoraga_sim.py`
  - `make test-generics`: **6/6** configurations elaborated cleanly (`Default`, `G_FU_DIV_EN=false`, `G_RF_INDIRECT_EN=false`, `G_SWAR_NIBBLE_EN=true`, `INT_IMEM_EN=false/INT_DMEM_EN=false`, `XLEN=64`).
- **Pre-Synthesis Note (`v0`):** `fu_mul_div.vhd` currently uses combinational `/` and `rem` inside its registered output stage; this will be replaced with an iterative multi-cycle divider before final FPGA PPA signoff.

---

## Quickstart
```bash
make test           # Assemble & run test_smoke.s + test_hardening.s in GHDL vs Golden Sim
make test-generics  # Elaborate all 6 generic configurations (including XLEN=64)
make compiler-gen   # Parse mahoraga_pkg.vhd -> emit OpenASIP .adf/.opp/.idf/.json
make compiler-check # Validate XML & invoke tcecc if installed
make bench-host     # Compile & run sw/benchmarks/bench_suite.c natively on host
make clean          # Remove build artifacts
```

---

## Roadmap & Planned PPA Comparison
- **`v0` (Current):** Single-context TTA-SWAR core, 128-bit uncompressed bundles, GHDL lockstep, OpenASIP `.adf` bridge.
- **`v1`:** 1-cycle commit/squash stage + CSR context window (`0x40..0x5F`) for precise `LSU`/MMU page faults & compressed bundles.
- **`v2–v3`:** Hardware MMU (`FU_MMU_EN`), `FU_AMO_EN`, Linux/Buildroot (`sw/os/`), and FPGA PPA benchmarking against **PicoRV32**, **NEORV32**, and **GEMMrv32** across `bench_suite.c` (`scalar_control`, `bitmanip_wire`, `swar_pixel_blend`, `int8_gemm8x8`).

## Documentation
- [Architecture Specification](docs/mahoraga_spec.md)
- [128-Bit Bundle Encoding & Socket Map](docs/encoding.md)
- [OpenASIP Compiler Bridge](sw/compiler/README.md)
- [Changelog](CHANGELOG.md) | [Contributing](CONTRIBUTING.md) | [License](LICENSE)
