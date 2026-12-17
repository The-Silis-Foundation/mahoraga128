# Mahoraga v0 OpenASIP Compiler Bridge (`sw/compiler/`)

## 1. Flow Overview
[`idf_compiler_maker.py`](idf_compiler_maker.py) parses [`../../rtl/core/mahoraga_pkg.vhd`](../../rtl/core/mahoraga_pkg.vhd) and generates OpenASIP machine descriptions in `build/compiler/`:
- `mahoraga.opp`: Custom Operation Set XML (`PEXT`, `BEXT`, `BINS`, `SWAR_ADD8_SAT`, `SWAR_ADD16_SAT`, `SWAR_CMP_EQ8`, `ZIP`, `UNZIP`, `POPCNT`, `CLZ`, `DOT8`, `MAC`)
- `mahoraga.adf`: Architecture Description File (buses, sockets, `RF_SHARED`, `BOOL_RF`, `IMM_UNIT`, `"data"`/`"instructions"` address spaces, `GCU`, and Mahoraga Pass 2 FU latencies)
- `mahoraga.idf`: Implementation Definition File mapping FUs/RFs to VHDL entities
- `mahoraga_config.json`: Parsed hardware generic snapshot

## 2. Global `LANE` & `.tpef` Lowering Contract (`tpef_to_mahoraga.py`)
OpenASIP's `tcecc` (LLVM backend) schedules operations onto `.adf` FUs and emits standard `.tpef` (Transport Program Exchange Format) binaries rather than Mahoraga's custom 128-bit `FMT=00/01/10` bundle encoding.
The upcoming `tpef_to_mahoraga.py` lowerer bridges `.tpef` to Mahoraga 128-bit hex bundles with two key rules:
1. **Bundle Packing:** Maps `.tpef` moves onto `FMT=00` (6-move + 21b IMM), `FMT=01` (8-move + `IMM_LUT`), or `FMT=10` (5-move + 32b IMM) and decouples RF indices into `[118:84]`.
2. **Global `LANE` Conflict Resolution:** Because `Mahoraga v0` uses a **bundle-wide** `LANE[1:0]` header (`1x32`, `2x16`, `4x8`, `8x4`), if `tcecc` schedules a `4x8` SWAR op (`SWAR_ADD8_SAT`, `SWAR_CMP_EQ8`) and a `1x32` scalar op (`ADD`, `SUB`) in the same `.tpef` cycle, `tpef_to_mahoraga.py` MUST detect the mixed-`LANE` conflict and split the conflicting move into a subsequent Mahoraga bundle with the appropriate `LANE` setting.
