// R-type and I-type ALU instructions, including signed/unsigned and shift corners.
#include "test_macros.h"
TEST_BEGIN

  TEST_RR_OP( 1, add,  0x00000000, 0x00000000, 0x00000000)
  TEST_RR_OP( 2, add,  0x80000000, 0x7fffffff, 0x00000001)
  TEST_RR_OP( 3, add,  0x00000000, 0xffffffff, 0x00000001)
  TEST_RR_OP( 4, sub,  0xffffffff, 0x00000000, 0x00000001)
  TEST_RR_OP( 5, sub,  0x7fffffff, 0x80000000, 0x00000001)
  TEST_RR_OP( 6, sub,  0x96969696, 0xa5a5a5a5, 0x0f0f0f0f)
  TEST_RR_OP( 7, and,  0x05050505, 0xa5a5a5a5, 0x0f0f0f0f)
  TEST_RR_OP( 8, or,   0xafafafaf, 0xa5a5a5a5, 0x0f0f0f0f)
  TEST_RR_OP( 9, xor,  0xaaaaaaaa, 0xa5a5a5a5, 0x0f0f0f0f)
  TEST_RR_OP(10, sll,  0x80000000, 0x00000001, 31)
  TEST_RR_OP(11, sll,  0x00000002, 0x00000001, 0xffffffe1)   // only rs2[4:0] used
  TEST_RR_OP(12, srl,  0x00000001, 0x80000000, 31)
  TEST_RR_OP(13, srl,  0x40000000, 0x80000000, 0x00000021)
  TEST_RR_OP(14, sra,  0xffffffff, 0x80000000, 31)
  TEST_RR_OP(15, sra,  0xc0000000, 0x80000000, 1)
  TEST_RR_OP(16, sra,  0x3fffffff, 0x7fffffff, 1)
  TEST_RR_OP(17, slt,  1, 0xffffffff, 0x00000001)            // -1 < 1
  TEST_RR_OP(18, slt,  0, 0x00000001, 0xffffffff)
  TEST_RR_OP(19, slt,  1, 0x80000000, 0x7fffffff)
  TEST_RR_OP(20, sltu, 0, 0xffffffff, 0x00000001)
  TEST_RR_OP(21, sltu, 1, 0x00000001, 0xffffffff)
  TEST_RR_OP(22, sltu, 0, 0x00000005, 0x00000005)

  TEST_IMM_OP(30, addi,  0x00000000, 0x00000001, -1)
  TEST_IMM_OP(31, addi,  0x800007fe, 0x7fffffff, 0x7ff)
  TEST_IMM_OP(32, addi,  0x7ffff800, 0x80000000, -2048)      // imm[10] set: must not become SUB
  TEST_IMM_OP(33, andi,  0xa5a5a5a5, 0xa5a5a5a5, -1)
  TEST_IMM_OP(34, andi,  0x00000405, 0xa5a5a5a5, 0x40f)
  TEST_IMM_OP(35, ori,   0xfffffff5, 0x00000005, -16)
  TEST_IMM_OP(36, xori,  0x5a5a5a5a, 0xa5a5a5a5, -1)
  TEST_IMM_OP(37, slti,  1, 0xfffffffe, -1)
  TEST_IMM_OP(38, slti,  0, 0x00000000, -1)
  TEST_IMM_OP(39, sltiu, 1, 0x00000000, -1)                  // -1 sign-extends to 0xffffffff
  TEST_IMM_OP(40, sltiu, 0, 0xffffffff, 1)
  TEST_IMM_OP(41, slli,  0x5a5a5a50, 0xa5a5a5a5, 4)
  TEST_IMM_OP(42, srli,  0x0a5a5a5a, 0xa5a5a5a5, 4)
  TEST_IMM_OP(43, srai,  0xfa5a5a5a, 0xa5a5a5a5, 4)
  TEST_IMM_OP(44, srai,  0x00000001, 0x7fffffff, 30)
  TEST_IMM_OP(45, srli,  0xa5a5a5a5, 0xa5a5a5a5, 0)

  TEST_RR_SRC12_EQ_DEST(50, add, 0x00000026, 0x13)
  TEST_RR_SRC12_EQ_DEST(51, sub, 0x00000000, 0x13)

  // writes to x0 are discarded
  TEST_CASE(52, x0, 0, li x1, 5; addi x0, x1, 7; add x0, x1, x1)
  TEST_CASE(53, x14, 5, li x1, 5; addi x0, x1, 7; add x14, x0, x1)

TEST_END
