# Shared Software Macros & Register Conventions (`sw/common/`)

Conventions for `Mahoraga v0`:
- `r0..r31`: General host/scratch registers.
- `r32..r63`: Guest register window / indirect-indexed scratchpad (`RF_INDIRECT_EN`).
