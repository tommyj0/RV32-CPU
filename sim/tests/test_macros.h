// Macros for the directed CPU tests (style follows riscv-tests).
// x28 holds the current test number; on failure it is reported through
// SIM_EXIT_ADDR as (num << 1) | 1.  x29/x30 are reserved by the macros.

#define SIM_EXIT  0xC00000F0
#define RAM_BASE  0x40000000
#define LED_ADDR  0xC0000010
#define BTN_ADDR  0xC0000020
#define TIMER_ADDR 0xC0000030

#define TEST_BEGIN          \
  .section .text.init;      \
  .global _start;           \
_start:

#define TEST_END            \
pass:                       \
  li x30, SIM_EXIT;         \
  li x29, 1;                \
  sw x29, 0(x30);           \
1: j 1b;                    \
fail:                       \
  li x30, SIM_EXIT;         \
  slli x29, x28, 1;         \
  ori x29, x29, 1;          \
  sw x29, 0(x30);           \
2: j 2b;

#define TEST_CASE(num, testreg, correctval, code...) \
test_ ## num:                 \
  li x28, num;                \
  code;                       \
  li x29, correctval;         \
  bne testreg, x29, fail;

// rd = val1 op val2
#define TEST_RR_OP(num, inst, result, val1, val2) \
  TEST_CASE(num, x14, result, li x1, val1; li x2, val2; inst x14, x1, x2)

// rd = val1 op imm
#define TEST_IMM_OP(num, inst, result, val1, imm) \
  TEST_CASE(num, x14, result, li x1, val1; inst x14, x1, imm)

// rd = op rd, rd (source == destination)
#define TEST_RR_SRC12_EQ_DEST(num, inst, result, val1) \
  TEST_CASE(num, x1, result, li x1, val1; inst x1, x1, x1)

// branch that must be taken / not taken
#define TEST_BR_TAKEN(num, inst, val1, val2) \
test_ ## num:                 \
  li x28, num;                \
  li x1, val1;                \
  li x2, val2;                \
  inst x1, x2, 1f;            \
  j fail;                     \
1:

#define TEST_BR_NOTTAKEN(num, inst, val1, val2) \
test_ ## num:                 \
  li x28, num;                \
  li x1, val1;                \
  li x2, val2;                \
  inst x1, x2, fail;
