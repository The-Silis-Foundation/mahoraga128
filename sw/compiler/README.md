# Mahoraga v0.5 OpenASIP Compiler Bridge (`sw/compiler/`)

## 1. Local OpenASIP Toolchain Bring-Up (Docker)
Build the local OpenASIP (`tcecc`, `tcedisasm`, `ttasim`) container image once:
```bash
docker build -t mahoraga-openasip:local -f tools/docker/openasip.Dockerfile tools/docker/
```
All compiler commands automatically wrap `tcecc`/`tcedisasm` via [`openasip_run.sh`](openasip_run.sh) (using native binaries if installed, or `mahoraga-openasip:local` otherwise).

## 2. End-to-End C/C++ Build Commands
```bash
make compiler-gen    # Parse rtl/core/mahoraga_pkg.vhd -> build/compiler/mahoraga.{opp,adf,idf,json}
make compiler-smoke  # Compile & lower examples/smoke_c.c + examples/intrinsics_c.c -> .s + .hex
make compiler-bench  # Compile & lower sw/benchmarks/bench_suite.c (Plain C -O3 & -D__MAHORAGA__=1)
```
Or invoke directly:
```bash
python3 sw/compiler/idf_compiler_maker.py --compile path/to/app.c -o build/app -O3 [--intrinsics]
```

## 3. Architecture & `.tpef` Lowering Contract ([`tpef_to_mahoraga.py`](tpef_to_mahoraga.py))
- **ADF/OPP Generation ([`idf_compiler_maker.py`](idf_compiler_maker.py)):** Parses `../../rtl/core/mahoraga_pkg.vhd` (`XLEN`, `NUM_BUSES`, `RF_NUM_REGS`, `RF_READ_PORTS`, `RF_WRITE_PORTS`, `N_ALU_SWAR`, `N_LSU`, `N_SHIFT_PERM`, `N_MUL_DIV`, `FU_DIV_EN`, `SWAR_NIBBLE_EN`, `RF_INDIRECT_EN`), emits little-endian `mahoraga.adf` (`ld32`/`ld16`/`ld8`/`st32`/`st16`/`st8`) with **both `ALU0` and `ALU1`** unlocked, split register banks **`RF_A` (`r0..27`) + `RF_B` (`r32..51`)** (reserving `r28..31` and `r52..63` for lowering scratch/`GCU.ra`), native 2-entry `BOOL_RF` (`?B0`/`!B0`/`?B1`/`!B1`), and `mahoraga.opp` (`PEXT`, `BEXT`, `BINS`, `SWAR_ADD8_SAT`, `SWAR_ADD16_SAT`, `SWAR_CMP_EQ8`, `ZIP`, `UNZIP`, `ROL`, `ROR`, `POPCNT`, `CLZ`, `DOT8`, `MAC`) matching `Mahoraga v0.5` latencies (`PEXT` = 3 cycles, `MUL`/`MAC`/`DOT8` = 3 cycles pipelined, `ALU_SWAR`/`SHIFT_PERM` = 2 cycles, iterative `DIV`/`MOD` = `XLEN+2` cycles, `LSU` load = 3 cycles).
- **Behavioral OSAL (`mahoraga_osal.cc`):** Compiled via `buildopset` into `build/compiler/mahoraga.opb` for golden `.tpef` verification in `ttasim`.
- **Bundle Packing & Bus Spill:** Compiles with `tcecc --little-endian`, maps `tcedisasm -s` parallel moves onto `FMT=00/01/10`, spills >21-bit immediates and cross-bus hops via scratchpad registers (`r31..r28`), preserves in-flight FU results across split cycles via interval-disjoint allocation (`r57,r56,r63..r59`), resolves same-cycle RF and `BOOL_RF` WAR hazards, lowers `GT`/`GTU` directly to native `CMP_GTS`/`CMP_GTU`, routes `RF_A`/`RF_B` writes to `RFW0`/`RFW1` in parallel, and extracts `.data`/`.rodata` `DA` sections into 32-bit little-endian DMEM hex.
- **Delay-Slot & `GCU.ra` Lowering:** Reorders OpenASIP's 1 delay slot before `JUMP`/`CALL` (with an explicit post-branch `NOP` delay slot) to match Mahoraga's 1-delay-slot fetch pipeline, and maps `GCU.ra` via `CSR_RD(0x02)` / shadow `r58`.
- **Global `LANE` Conflict Resolution:** Splits cycles mixing incompatible `LANE` widths (`1x32`, `2x16`, `4x8`) into consecutive bundles while remapping all label and numeric branch targets.
- **Native `BOOL_RF` Guard Lowering:** Maps `?BOOL_RF.0/1` and `!BOOL_RF.0/1` directly onto `v0.5` hardware `B0`/`NB0`/`B1`/`NB1` guards with zero `ALU1` bubble overhead, and reads `BOOL_RF.0/1` data sources directly via `BUS2`/`BUS6`.
