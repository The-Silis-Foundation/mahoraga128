# Memory Bus Adapters (`rtl/mem/adapters/`)

This directory is reserved for future vendor-independent bus bridges translating `imem_req_t`/`imem_rsp_t` and `dmem_req_t`/`dmem_rsp_t` to:
- **Wishbone B4 (Pipelined/Classic)**
- **AXI4-Lite / AXI4**
- **External SDRAM / Cache Controllers**

Because `mahoraga_core` natively supports `ready` and `err` handshakes on both `imem_rsp_t` and `dmem_rsp_t`, adapters can stall the core cleanly without modifying `fu_lsu.vhd` or `mahoraga_core.vhd`.
