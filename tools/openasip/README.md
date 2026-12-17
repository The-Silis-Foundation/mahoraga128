# OpenASIP Co-Design Track (`tools/openasip/`)

This directory is reserved for parallel **OpenASIP** Architecture Description File (`mahoraga_v0.adf`) modeling and LLVM backend co-design.

- Custom Mahoraga v0 extensions (`LANE` global SWAR partitioning, `REPEAT` hardware loop controller, and `RF_INDIRECT_EN` dynamic register-file indexing) are driven directly by our table-driven Python assembler ([`tools/asm/mahoraga_asm.py`](../asm/mahoraga_asm.py)) first and tested against OpenASIP separately.
