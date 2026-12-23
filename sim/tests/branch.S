// Conditional branches: taken / not taken, signed vs unsigned, backward loops.
#include "test_macros.h"
TEST_BEGIN

  TEST_BR_TAKEN   ( 1, beq,  0, 0)
  TEST_BR_NOTTAKEN( 2, beq,  0, 1)
  TEST_BR_TAKEN   ( 3, bne,  0, 1)
  TEST_BR_NOTTAKEN( 4, bne,  7, 7)
  TEST_BR_TAKEN   ( 5, blt,  -1, 1)
  TEST_BR_NOTTAKEN( 6, blt,  1, -1)
  TEST_BR_NOTTAKEN( 7, blt,  3, 3)
  TEST_BR_TAKEN   ( 8, bge,  1, -1)
  TEST_BR_TAKEN   ( 9, bge,  3, 3)
  TEST_BR_NOTTAKEN(10, bge,  -1, 1)
  TEST_BR_TAKEN   (11, bltu, 1, -1)
  TEST_BR_NOTTAKEN(12, bltu, -1, 1)
  TEST_BR_TAKEN   (13, bgeu, -1, 1)
  TEST_BR_TAKEN   (14, bgeu, 0, 0)
  TEST_BR_NOTTAKEN(15, bgeu, 1, -1)
  TEST_BR_TAKEN   (16, blt,  0x80000000, 0x7fffffff)
  TEST_BR_TAKEN   (17, bltu, 0x7fffffff, 0x80000000)

  // instructions after a taken branch must not execute
  li x28, 20
  li x5, 0
  beq x0, x0, 1f
  addi x5, x5, 1
  addi x5, x5, 2
  sw x5, 0(x0)
1:
  bne x5, x0, fail

  // backward branch: loop 10 times
  li x28, 21
  li x5, 10
  li x6, 0
3:
  addi x6, x6, 3
  addi x5, x5, -1
  bne x5, x0, 3b
  li x7, 30
  bne x6, x7, fail

  // two taken branches back to back
  li x28, 22
  li x5, 0
  beq x0, x0, 4f
  addi x5, x5, 1
4:
  beq x0, x0, 5f
  addi x5, x5, 1
5:
  bne x5, x0, fail

TEST_END
