# Contributing to Mahoraga

1. **Vendor-Independent VHDL-2008:** All RTL under `rtl/` must remain 100% vendor-independent (`ghdl --std=08` clean, zero Xilinx/Altera/Gowin/ASIC primitives). Board wrappers belong in `mahoraga-setups`.
2. **Lockstep Verification:** Any change to RTL, instruction encoding, or FU latency must update `tools/asm/mahoraga_asm.py`, `sim/golden/mahoraga_sim.py`, and `docs/encoding.md`, and pass `make test` and `make test-generics`.
3. **License:** All contributions are licensed under Apache-2.0 and must carry `SPDX-License-Identifier: Apache-2.0`.
