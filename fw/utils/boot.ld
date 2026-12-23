ENTRY(_start)

/* Sizes must match ROMAddrWidth / RAMAddrWidth in rtl/core.sv (2^14 bytes). */
MEMORY
{
  ROM : ORIGIN = 0x00000000, LENGTH = 16K
  RAM : ORIGIN = 0x40000000, LENGTH = 16K
}

SECTIONS
{
  .text :
  {
    *crt0.s.o(.text)
    *(.text .text.*)
  } > ROM

  .rodata :
  {
    *(.rodata .rodata.* .srodata .srodata.*)
    . = ALIGN(4);
  } > ROM

  /* .data runs from RAM; its initial values are stored in ROM after .rodata
     and copied by crt0 */
  .data : ALIGN(4)
  {
    _data_start = .;
    *(.data .data.* .sdata .sdata.*)
    . = ALIGN(4);
    _data_end = .;
  } > RAM AT > ROM
  _data_load_start = LOADADDR(.data);

  .bss (NOLOAD) : ALIGN(4)
  {
    _bss_start = .;
    *(.bss .bss.* .sbss .sbss.* COMMON)
    . = ALIGN(4);
    _bss_end = .;
  } > RAM

  _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
