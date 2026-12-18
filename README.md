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
  - `test_smoke.s`: **55 cycles** — 100% cycle-exact lockstep vs. `mahoraga_sim.py`
  - `test_hardening.s`: **237 cycles** — 100% cycle-exact lockstep vs. `mahoraga_sim.py`
  - `make test-generics`: **6/6** configurations elaborated cleanly (`Default`, `G_FU_DIV_EN=false`, `G_RF_INDIRECT_EN=false`, `G_SWAR_NIBBLE_EN=true`, `INT_IMEM_EN=false/INT_DMEM_EN=false`, `XLEN=64`).
- **Pre-Synthesis Iterative Divider (`v0.4`):** `fu_mul_div.vhd` uses a non-trapping iterative radix-2 divider (`XLEN` cycles) and a single shared 4-DSP multiplier, while `fu_shift_perm.vhd` uses a 2-stage chunked 8-bit `PEXT` pipeline (3 cycles).

---

## PPA Fighting Arena Summary (`docs/ppa_arena.md`)
Verified across **9 workloads (7 families)** in lockstep simulation, **Vivado 2024.2** OOC P&R (`xc7a100tcsg324-1`), and real **Nexys A7-100T** silicon (JTAG VIO @ **50.00 MHz**):
- **Cycle Speedup vs. Scalar RV32IM (`PicoRV32` / `NEORV32`):** **1.07×–1.60×** (`scalar_control`), **1.13×–1.45×** (`fast_math`), **9.00×–15.54×** (`bitmanip_wire`), **8.46×–20.96×** (`swar_pixel_blend`), **2.50×–4.91×** (`crypto_chacha`), **2.23×–3.19×** (`fp32_matmul8x8` bit-bang IEEE-754). On `int8_gemm32x32`, Mahoraga beats `NEORV32`/`PicoRV32` by **4.77×–6.85×**, while `GEMMrv32`'s dedicated 8×8 systolic CFS wins by **2.17×** (`94,601` vs. `205,476` cycles).
- **Vivado 2024.2 Post-P&R (`xc7a100tcsg324-1`):** `Mahoraga v0.4` = **7,874 LUTs** (`176` LUTRAMs in `rf_shared`), **1,425 FFs**, **4 DSP48E1**, **85.22 MHz** (`2.90×` vs. `v0.3`'s `29.36 MHz`); `PicoRV32` = 1,402 LUTs / 778 FFs / 4 DSPs / **142.90 MHz**; `NEORV32_CPU` = 1,515 LUTs / 894 FFs / 4 DSPs / **109.17 MHz**; `GEMMrv32` = 1,670 LUTs / 1,193 FFs / 4 DSPs / **114.12 MHz**.
- **Nexys A7-100T Silicon (JTAG VIO @ 50.00 MHz):** `Mahoraga v0.4` passed **5/5** workloads (`992` / `11,299` / `2,322` / `7,662` / `101,052` cycles) with exact golden checksums and `WNS = +0.280 ns`.
- **RV32IM Software Emulator (`sw/emulators/rv32i_emu.s`):** Runs GCC `-O2` `scalar_control` to exact `0x5E26A02F` in **23,944 host cycles** (**65.60 HCPI**).

## Quickstart
```bash
make test           # Assemble & run test_smoke.s + test_hardening.s in GHDL vs Golden Sim
make test-generics  # Elaborate all 6 generic configurations (including XLEN=64)
make arena-sim      # Run 4-core cycle-accurate performance arena
make arena-synth    # Run 4-core Xilinx 7-series Yosys synthesis arena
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
- [PPA Fighting Arena Report](docs/ppa_arena.md)
- [Architecture Specification](docs/mahoraga_spec.md)
- [128-Bit Bundle Encoding & Socket Map](docs/encoding.md)
- [OpenASIP Compiler Bridge](sw/compiler/README.md)
- [Changelog](CHANGELOG.md) | [Contributing](CONTRIBUTING.md) | [License](LICENSE)
