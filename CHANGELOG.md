# Changelog

All notable changes to the **Mahoraga** TTA-SWAR processor are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.5.1] - 2026-12-19

### Added
- **Backpressure stall stress verification (`make test-stalls`):** Added optional `G_STALL_STRESS` and `G_STALL_SEED` generics to `sim/tb/tb_mahoraga.vhd` to inject deterministic pseudo-random `imem_rsp.ready` and `dmem_rsp.ready` wait states.
- **Real-time zero-jitter timing tests (`make test-realtime`):** Added `sw/benchmarks/rt_vga_timing.s` (`640×480 @ 60 Hz`, 0-cycle jitter), `sw/benchmarks/rt_ws2812b.s` (`800 kHz`, 0-cycle / 0 ns jitter), and `tools/check_realtime.py`.
- **Release & CI infrastructure:** Added `rtl/file_list.f`, `.github/workflows/ci.yml`, `CODE_OF_CONDUCT.md`, and this `CHANGELOG.md`.

### Fixed
- **`stall_i` pipeline gating across stateful FUs:** Added `stall_i` gating to `fu_alu_swar.vhd`, `fu_shift_perm.vhd`, `fu_mul_div.vhd`, and `fu_lsu.vhd`, and wired `stall_core` in `mahoraga_core.vhd`.
- **`gcu_redirect` overlap during stalls:** Wrapped `flags_reg`, `b0`/`b1`, `op_a_reg`, `redir_pend_reg`, and `tbl_jump_pend` updates in `fu_gcu.vhd` under `if stall_i = '0' then`, eliminating phantom cycles when a stall releases during a jump/call/table-jump redirect.

### Changed
- Renamed `docs/ppa_arena.md` → `docs/benchmarks.md` and `sw/benchmarks/arena/` → `sw/benchmarks/baselines/`.
- Renamed `Makefile` targets `arena-sim` → `eval-sim` and `arena-synth` → `eval-synth`.
- Refreshed `README.md` to a neutral, standalone specification and implementation overview.
- Reconciled `docs/benchmarks.md` with pre-stall-fix OOC notice, Section 11 (stall-stress and real-time verification results), and known limitations.

## [0.2.0] - Pass 2 (Encoding Upgrades, Hardening & Compiler Bridge)
- Packed 5-bit-per-port `RF_IND` register (`[24:0]`) in `rf_shared.vhd`
- Reclaimed `FMT=10` bits `[41:32]` for `BUS5` (`LSU1` + 32b `IMM`)
- Added `CSR_RF_SINK` (`0x03`) configurable write-drop / zero-read sink
- Upgraded `FMT=01` inline constant to 4-entry LUT (`0, 1, 4, -1`)
- Added non-trapping `MUL0.TRIG_REM` / `MUL0.TRIG_REMU` (`DIV`/`REM` on `0` and `INT_MIN/-1`)
- Added `sw/tests/test_hardening.s` and `make test-generics` (6 configs including `XLEN=64`)
- Added `sw/compiler/` OpenASIP `.adf`/`.opp`/`.idf` generator & `sw/benchmarks/` dual-target C99 suite

## [0.1.0] - Pass 1 (Initial Scaffold)
- Initial vendor-independent VHDL-2008 TTA-SWAR core (`mahoraga_core.vhd`), pluggable memory templates, `mahoraga_top_min.vhd`, Python assembler, golden simulator, and `test_smoke.s` (56 cycles lockstep).
