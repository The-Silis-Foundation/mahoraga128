# SPDX-License-Identifier: Apache-2.0
.section .text.start
.global _start
_start:
    lui sp, 0x00010
    call main
1:  j 1b
