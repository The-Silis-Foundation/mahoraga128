# Mahoraga v0.4 OpenASIP Compiler Bridge (`sw/compiler/`)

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
- **ADF/OPP Generation ([`idf_compiler_maker.py`](idf_compiler_maker.py)):** Emits `mahoraga.opp` (`PEXT`, `BEXT`, `BINS`, `SWAR_ADD8_SAT`, `SWAR_ADD16_SAT`, `SWAR_CMP_EQ8`, `ZIP`, `UNZIP`, `ROL`, `ROR`, `POPCNT`, `CLZ`, `DOT8`, `MAC`) and `mahoraga.adf` matching `Mahoraga v0.4` latencies (`PEXT` = 3 cycles, `ALU_SWAR`/`SHIFT_PERM`/`MUL_DIV` mul = 2 cycles, iterative `DIV`/`MOD` = `XLEN+2` cycles, `LSU` load = 3 cycles).
- **Bundle Packing & Bus Spill:** Maps `tcedisasm -s` parallel moves onto `FMT=00/01/10`, spills >21-bit immediates and cross-bus hops (e.g. `SHIFT0.RES -> ALU0.TRIG_*`) via scratchpad registers (`r61..`), and extracts `.data`/`.rodata` `DA` sections into 32-bit DMEM hex.
- **Delay-Slot & `GCU.ra` Lowering:** Reorders OpenASIP's 1 delay slot before `JUMP`/`CALL` (preserving FU latency with `NOP`s) to match Mahoraga's 0-delay-slot fetch squash, and maps `GCU.ra` via `CSR_RD(0x02)` / shadow `r58`.
- **Global `LANE` Conflict Resolution:** Splits cycles mixing incompatible `LANE` widths (`1x32`, `2x16`, `4x8`) into consecutive bundles while remapping all label and numeric branch targets.
- **`BOOL_RF` Guard Materialization:** Reserves `ALU1` in the `.adf` to materialize `BOOL_RF.0/1` (`r62`/`r63`) into `Z`/`NZ` flags without clobbering `ALU0` in-flight results.
