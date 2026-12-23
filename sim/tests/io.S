// I/O bus: LED register write/readback (word and byte stores), button read,
// cycle counter,
// device window decode.  The testbench runs this with +BTNS=15.
#include "test_macros.h"
TEST_BEGIN

  li x20, LED_ADDR
  TEST_CASE( 1, x14, 0x0000a5c3, li x1, 0xffffa5c3; sw x1, 0(x20); lw x14, 0(x20))
  // byte store to the upper byte only
  TEST_CASE( 2, x14, 0x00003cc3, li x1, 0x3c3c3c3c; sb x1, 1(x20); lw x14, 0(x20))
  // any address in the 16-byte window reaches the device
  TEST_CASE( 3, x14, 0x00003cc3, lw x14, 12(x20))
  // load-use from the bus
  TEST_CASE( 4, x14, 0x00003cc4, lw x2, 0(x20); addi x14, x2, 1)

  li x21, BTN_ADDR
  TEST_CASE( 5, x14, 0x15, lw x14, 0(x21))

  // unused device window reads 0
  TEST_CASE( 6, x14, 0, li x1, 0xC0000040; lw x14, 0(x1))

  // cycle counter advances: two back-to-back reads differ by 1..15 cycles
  li x22, TIMER_ADDR
  TEST_CASE( 7, x14, 1, lw x2, 0(x22); lw x3, 0(x22); sub x4, x3, x2; addi x4, x4, -1; sltiu x14, x4, 15)

TEST_END
