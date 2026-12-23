.section .text
.global _start
_start:
  # set up stack and global pointer (C code does not rely on other registers)
  la    sp, _stack_top
  li    gp, 0

  # copy .data initial values from ROM to RAM
  la    t0, _data_load_start
  la    t1, _data_start
  la    t2, _data_end
1:
  bgeu  t1, t2, 2f
  lw    t3, 0(t0)
  sw    t3, 0(t1)
  addi  t0, t0, 4
  addi  t1, t1, 4
  j     1b
2:
  # zero .bss
  la    t1, _bss_start
  la    t2, _bss_end
3:
  bgeu  t1, t2, 4f
  sw    zero, 0(t1)
  addi  t1, t1, 4
  j     3b
4:
  call  main

  # report main's return value to the simulator: 0 -> pass (writes 1),
  # otherwise writes (code << 1) | 1.  Ignored by the hardware.
  slli  a0, a0, 1
  ori   a0, a0, 1
  li    t0, 0xC00000F0      # SIM_EXIT_ADDR
  sw    a0, 0(t0)
5:
  j     5b
