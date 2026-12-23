// Pipeline hazards: forwarding at every distance on both operands,
// load-use, load -> store data, load -> branch, load -> jalr, x0 forwarding.
#include "test_macros.h"
TEST_BEGIN

  li x20, RAM_BASE + 0x200

  // ALU -> ALU, distance 1/2/3, rs1 and rs2
  TEST_CASE( 1, x14, 3, li x1, 1; addi x2, x1, 1; add x14, x1, x2)
  TEST_CASE( 2, x14, 3, li x1, 1; addi x2, x1, 1; add x14, x2, x1)
  TEST_CASE( 3, x14, 11, li x1, 10; nop; addi x14, x1, 1)
  TEST_CASE( 4, x14, 11, li x1, 10; nop; nop; addi x14, x1, 1)
  TEST_CASE( 5, x14, 11, li x1, 10; nop; nop; nop; addi x14, x1, 1)
  TEST_CASE( 6, x14, 0, li x1, 10; nop; sub x14, x1, x1)

  // newest value wins when two in-flight instructions write the same register
  TEST_CASE( 7, x14, 7, li x1, 5; li x1, 6; li x1, 7; addi x14, x1, 0)
  TEST_CASE( 8, x14, 9, li x1, 5; li x1, 9; nop; addi x14, x1, 0)

  // chain of dependencies
  TEST_CASE( 9, x14, 16, li x1, 1; add x1, x1, x1; add x1, x1, x1; add x1, x1, x1; add x14, x1, x1)

  // load-use on rs1 and rs2, then distance 2 and 3
  li x1, 0x1234
  sw x1, 0(x20)
  TEST_CASE(10, x14, 0x1235, lw x2, 0(x20); addi x14, x2, 1)
  TEST_CASE(11, x14, 0x1235, li x3, 1; lw x2, 0(x20); add x14, x3, x2)
  TEST_CASE(12, x14, 0x1235, lw x2, 0(x20); nop; addi x14, x2, 1)
  TEST_CASE(13, x14, 0x1235, lw x2, 0(x20); nop; nop; addi x14, x2, 1)

  // load -> store data and store address
  TEST_CASE(14, x14, 0x1234, lw x2, 0(x20); sw x2, 4(x20); lw x14, 4(x20))
  li x5, RAM_BASE + 0x208
  sw x5, 0(x20)
  TEST_CASE(15, x14, 0x77, li x6, 0x77; lw x2, 0(x20); sw x6, 0(x2); lw x14, 8(x20))

  // load -> load (address from previous load)
  TEST_CASE(16, x14, 0x77, lw x2, 0(x20); lw x14, 0(x2))

  // ALU -> store data
  TEST_CASE(17, x14, 0x55, li x2, 0x55; sw x2, 12(x20); lw x14, 12(x20))

  // load -> branch
  li x28, 18
  li x1, 3
  sw x1, 16(x20)
  lw x2, 16(x20)
  bne x2, x1, fail

  // ALU -> branch
  li x28, 19
  li x1, 4
  addi x2, x1, 0
  bne x2, x1, fail

  // load -> jalr
  li x28, 20
  la x1, 1f
  sw x1, 20(x20)
  lw x2, 20(x20)
  jalr x0, 0(x2)
  j fail
1:

  // ALU -> jalr
  li x28, 21
  la x1, 2f
  addi x1, x1, 0
  jalr x0, 0(x1)
  j fail
2:

  // a write to x0 must not be forwarded
  TEST_CASE(22, x14, 0, li x1, 5; add x0, x1, x1; add x14, x0, x0)
  TEST_CASE(23, x14, 0, li x1, 0x100; lw x0, 0(x20); add x14, x0, x0)

  // load followed by an independent instruction does not stall incorrectly
  TEST_CASE(24, x14, 9, lw x2, 0(x20); li x14, 9)

  // instruction squashed in the branch shadow must not forward or write
  li x28, 25
  li x7, 1
  beq x0, x0, 3f
  li x7, 2
3:
  addi x14, x7, 0
  li x29, 1
  bne x14, x29, fail

  // jump target uses a value produced just before (JAL link then use)
  li x28, 26
  jal x1, 4f
4:
  la x6, 4b
  bne x1, x6, fail

TEST_END
