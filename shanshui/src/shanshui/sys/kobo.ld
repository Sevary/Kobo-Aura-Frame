/* Static Linux ARM executable for the Kobo: code and read-only data at 0x10000, data on the following page. */
OUTPUT_FORMAT("elf32-littlearm")
OUTPUT_ARCH(arm)
ENTRY(_start)

PHDRS
{
    text PT_LOAD FILEHDR PHDRS FLAGS(5);    /* R X */
    data PT_LOAD FLAGS(6);                  /* R W */
    stack PT_GNU_STACK FLAGS(6);            /* non-executable stack */
}

SECTIONS
{
    . = 0x10000 + SIZEOF_HEADERS;
    .text : { *(.text.startup .text.startup.*) *(.text .text.* .gnu.linkonce.t.*) *(.glue_7 .glue_7t .vfp11_veneer .v4_bx) } :text
    .init : { KEEP(*(.init)) } :text
    .fini : { KEEP(*(.fini)) } :text
    .rodata : { *(.rodata .rodata.* .gnu.linkonce.r.*) } :text
    .ARM.extab : { *(.ARM.extab* .gnu.linkonce.armextab.*) } :text
    .ARM.exidx : {
        PROVIDE_HIDDEN(__exidx_start = .);
        *(.ARM.exidx* .gnu.linkonce.armexidx.*)
        PROVIDE_HIDDEN(__exidx_end = .);
    } :text
    .eh_frame : { KEEP(*(.eh_frame)) } :text

    /* Next page, same offset within the page, so file offsets and addresses stay congruent. */
    . = ALIGN(0x1000) + (. & 0xfff);
    .preinit_array : {
        PROVIDE_HIDDEN(__preinit_array_start = .);
        KEEP(*(.preinit_array))
        PROVIDE_HIDDEN(__preinit_array_end = .);
    } :data
    .init_array : {
        PROVIDE_HIDDEN(__init_array_start = .);
        KEEP(*(SORT(.init_array.*)))
        KEEP(*(.init_array))
        PROVIDE_HIDDEN(__init_array_end = .);
    } :data
    .fini_array : {
        PROVIDE_HIDDEN(__fini_array_start = .);
        KEEP(*(SORT(.fini_array.*)))
        KEEP(*(.fini_array))
        PROVIDE_HIDDEN(__fini_array_end = .);
    } :data
    .data : { *(.data .data.* .gnu.linkonce.d.*) } :data
    /* The kernel zero-fills everything past the file contents of the data segment. */
    .bss : {
        __bss_start__ = .;
        *(.bss .bss.* .gnu.linkonce.b.* COMMON)
        . = ALIGN(8);
        __bss_end__ = .;
    } :data
    . = ALIGN(8);
    end = .;
    _end = .;
    __end__ = .;
}
