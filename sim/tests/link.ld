/* Bare-metal layout for the CPU tests: code and constants in ROM at 0. */
ENTRY(_start)
MEMORY
{
  ROM : ORIGIN = 0x00000000, LENGTH = 16K
}
SECTIONS
{
  .text : { *(.text.init) *(.text .text.*) *(.rodata .rodata.*) } > ROM
}
