MEMORY {
    imem (rx)  : ORIGIN = 0x00000000, LENGTH = 32K
    dmem (rwx) : ORIGIN = 0x80000000, LENGTH = 32K
}

SECTIONS {
    .text : {
        *(.text.start)
        *(.text*)
        *(.rodata*)
    } > imem

    .data : {
        _sidata = LOADADDR(.data);
        _sdata = .;
        *(.data*)
        *(.sdata*)
        _edata = .;
    } > dmem AT > imem

    .bss : {
        _sbss = .;
        *(.bss*)
        *(.sbss*)
        *(COMMON)
        _ebss = .;
    } > dmem
}
