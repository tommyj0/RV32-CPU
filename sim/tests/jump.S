// JAL, JALR (link value, bit-0 clearing, rd == rs1), LUI, AUIPC.
#include "test_macros.h"
TEST_BEGIN

  // JAL links pc+4 and skips the shadow instruction
  li x28, 1
  li x5, 0
  jal x1, 1f
  addi x5, x5, 1
1:
  bne x5, x0, fail
  la x6, 1b
  addi x6, x6, -4         // address after the jal
  bne x1, x6, fail

  // JALR to a computed address, link in a different register
  li x28, 2
  la x2, 2f
  jalr x3, 0(x2)
  j fail
2:
  la x6, 2b
  addi x6, x6, -4
  bne x3, x6, fail

  // JALR clears bit 0 of the target
  li x28, 3
  la x2, 3f
  addi x2, x2, 1
  jalr x0, 0(x2)
  j fail
3:

  // JALR with a negative offset
  li x28, 4
  la x2, 4f
  addi x2, x2, 16
  jalr x0, -16(x2)
  j fail
4:

  // JALR with rd == rs1: target uses the old value
  li x28, 5
  la x4, 5f
  jalr x4, 0(x4)
  j fail
5:
  la x6, 5b
  addi x6, x6, -4
  bne x4, x6, fail

  // call / return through a subroutine
  li x28, 6
  li x10, 7
  call double
  li x6, 14
  bne x10, x6, fail

  // LUI / AUIPC
  TEST_CASE(7, x14, 0x12345000, lui x14, 0x12345)
  TEST_CASE(8, x14, 0xfffff000, lui x14, 0xfffff)
  li x28, 9
6:
  auipc x14, 0
  la x6, 6b
  bne x14, x6, fail
  li x28, 10
7:
  auipc x14, 1
  la x6, 7b
  li x7, 0x1000
  add x6, x6, x7
  bne x14, x6, fail

  j pass

double:
  add x10, x10, x10
  ret

TEST_END
