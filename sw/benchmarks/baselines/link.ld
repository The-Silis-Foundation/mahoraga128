SECTIONS {
    . = 0x00000000;
    .text : { *(.text.start) *(.text*) *(.rodata*) }
    . = ALIGN(16);
    .data : { *(.data*) *(.sdata*) }
    . = ALIGN(16);
    .bss  : { *(.bss*) *(.sbss*) *(COMMON) }
}
