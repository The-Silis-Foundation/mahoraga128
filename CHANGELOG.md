# Changelog

## v0.2 (Pass 2 — Encoding Upgrades, Hardening & Compiler Bridge)
- Packed 5-bit-per-port `RF_IND` register (`[24:0]`) in `rf_shared.vhd`
- Reclaimed `FMT=10` bits `[41:32]` for `BUS5` (`LSU1` + 32b `IMM`)
- Added `CSR_RF_SINK` (`0x03`) configurable write-drop / zero-read sink
- Upgraded `FMT=01` inline constant to 4-entry LUT (`0, 1, 4, -1`)
- Added non-trapping `MUL0.TRIG_REM` / `MUL0.TRIG_REMU` (`DIV`/`REM` on `0` and `INT_MIN/-1`)
- Added `sw/tests/test_hardening.s` (113 cycles lockstep) and `make test-generics` (6 configs including `XLEN=64`)
- Added `sw/compiler/` OpenASIP `.adf`/`.opp`/`.idf` generator & `sw/benchmarks/` dual-target C99 suite

## v0.1 (Pass 1 — Initial Scaffold)
- Initial vendor-independent VHDL-2008 TTA-SWAR core (`mahoraga_core.vhd`), pluggable memory templates, `mahoraga_top_min.vhd`, Python assembler, golden simulator, and `test_smoke.s` (56 cycles lockstep).
