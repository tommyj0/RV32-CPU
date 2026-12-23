// Byte / half / word loads and stores, sign/zero extension, every byte offset,
// read-only data in ROM (data port of the ROM).
#include "test_macros.h"
TEST_BEGIN

  li x20, RAM_BASE + 0x100

  // word store / load
  TEST_CASE( 1, x14, 0xdeadbeef, li x1, 0xdeadbeef; sw x1, 0(x20); lw x14, 0(x20))

  // byte loads at each offset, signed and unsigned
  TEST_CASE( 2, x14, 0xffffffef, lb  x14, 0(x20))
  TEST_CASE( 3, x14, 0xffffffbe, lb  x14, 1(x20))
  TEST_CASE( 4, x14, 0xffffffad, lb  x14, 2(x20))
  TEST_CASE( 5, x14, 0xffffffde, lb  x14, 3(x20))
  TEST_CASE( 6, x14, 0x000000ef, lbu x14, 0(x20))
  TEST_CASE( 7, x14, 0x000000de, lbu x14, 3(x20))
  TEST_CASE( 8, x14, 0xffffbeef, lh  x14, 0(x20))
  TEST_CASE( 9, x14, 0xffffdead, lh  x14, 2(x20))
  TEST_CASE(10, x14, 0x0000beef, lhu x14, 0(x20))
  TEST_CASE(11, x14, 0x0000dead, lhu x14, 2(x20))

  // positive bytes / halves are not sign extended
  TEST_CASE(12, x14, 0x0000007f, li x1, 0x00007f7f; sw x1, 4(x20); lb x14, 4(x20))
  TEST_CASE(13, x14, 0x00007f7f, lh x14, 4(x20))

  // byte stores only touch one byte
  li x28, 14
  li x1, 0x11223344
  sw x1, 8(x20)
  li x2, 0xaa
  sb x2, 8(x20)
  sb x2, 10(x20)
  lw x14, 8(x20)
  li x29, 0x11aa33aa
  bne x14, x29, fail

  li x28, 15
  li x3, 0x55
  sb x3, 9(x20)
  sb x3, 11(x20)
  lw x14, 8(x20)
  li x29, 0x55aa55aa
  bne x14, x29, fail

  // half stores at both halves
  li x28, 16
  sw x0, 12(x20)
  li x2, 0xbeef
  sh x2, 12(x20)
  li x2, 0x1234
  sh x2, 14(x20)
  lw x14, 12(x20)
  li x29, 0x1234beef
  bne x14, x29, fail

  // negative offsets
  TEST_CASE(17, x14, 0x0badf00d, li x1, 0x0badf00d; sw x1, -4(x20); lw x14, -4(x20))

  // loads from ROM (read-only data through the ROM data port)
  la x21, rodata
  TEST_CASE(18, x14, 0xcafef00d, lw  x14, 0(x21))
  TEST_CASE(19, x14, 0xfffffffe, lb  x14, 4(x21))
  TEST_CASE(20, x14, 0x00008180, lhu x14, 6(x21))

  // stores to ROM are ignored
  li x28, 21
  li x1, 0x12345678
  sw x1, 0(x21)
  lw x14, 0(x21)
  li x29, 0xcafef00d
  bne x14, x29, fail

  // unmapped quadrant reads as zero
  li x28, 22
  li x1, 0x80000000
  li x14, 1
  lw x14, 0(x1)
  bne x14, x0, fail

  j pass

  .balign 4
rodata:
  .word 0xcafef00d
  .word 0x818000fe

TEST_END
