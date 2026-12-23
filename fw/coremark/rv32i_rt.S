/*
 * Minimal compiler runtime for RV32I (no M extension).
 *
 * The toolchain has no rv32i/ilp32 libgcc multilib, so the helpers GCC
 * calls for '*', '/' and '%' are provided here, plus memcpy/memset/memmove
 * (GCC may emit those for struct copies and initialisers even with
 * -ffreestanding).  Division follows the RISC-V M semantics:
 * x / 0 = all ones, x % 0 = x, INT_MIN / -1 = INT_MIN.
 */
    .text

/* a0 * a1 (low 32 bits) */
    .globl __mulsi3
__mulsi3:
    mv      t0, a0
    li      a0, 0
1:  andi    t1, a1, 1
    beqz    t1, 2f
    add     a0, a0, t0
2:  slli    t0, t0, 1
    srli    a1, a1, 1
    bnez    a1, 1b
    ret

/* unsigned a0 / a1 -> quotient a0, remainder a1 (uses t0-t4 only) */
__udivmod:
    li      t0, 0               /* quotient */
    li      t1, 0               /* remainder */
    li      t2, 32
1:  srli    t4, t1, 31          /* bit shifted out of the remainder */
    slli    t1, t1, 1
    srli    t3, a0, 31
    or      t1, t1, t3
    slli    a0, a0, 1
    slli    t0, t0, 1
    bnez    t4, 2f              /* remainder >= 2^32 > divisor */
    bltu    t1, a1, 3f
2:  sub     t1, t1, a1
    ori     t0, t0, 1
3:  addi    t2, t2, -1
    bnez    t2, 1b
    mv      a0, t0
    mv      a1, t1
    ret

    .globl __udivsi3
__udivsi3:
    mv      t5, ra
    jal     __udivmod
    jr      t5

    .globl __umodsi3
__umodsi3:
    mv      t5, ra
    jal     __udivmod
    mv      a0, a1
    jr      t5

    .globl __divsi3
__divsi3:
    mv      t5, ra
    xor     t6, a0, a1          /* sign of the quotient */
    bgez    a0, 1f
    neg     a0, a0
1:  bgez    a1, 2f
    neg     a1, a1
2:  jal     __udivmod
    bgez    t6, 3f
    neg     a0, a0
3:  jr      t5

    .globl __modsi3
__modsi3:
    mv      t5, ra
    mv      t6, a0              /* remainder takes the dividend's sign */
    bgez    a0, 1f
    neg     a0, a0
1:  bgez    a1, 2f
    neg     a1, a1
2:  jal     __udivmod
    mv      a0, a1
    bgez    t6, 3f
    neg     a0, a0
3:  jr      t5

/* void *memcpy(void *d, const void *s, size_t n) -- byte loop */
    .globl memcpy
memcpy:
    mv      t0, a0
1:  beqz    a2, 2f
    lbu     t1, 0(a1)
    sb      t1, 0(t0)
    addi    a1, a1, 1
    addi    t0, t0, 1
    addi    a2, a2, -1
    j       1b
2:  ret

/* void *memmove(void *d, const void *s, size_t n) */
    .globl memmove
memmove:
    bleu    a0, a1, memcpy      /* forward copy is safe */
    add     t0, a0, a2
    add     a1, a1, a2
1:  beqz    a2, 2f
    addi    a1, a1, -1
    addi    t0, t0, -1
    lbu     t1, 0(a1)
    sb      t1, 0(t0)
    addi    a2, a2, -1
    j       1b
2:  ret

/* void *memset(void *d, int c, size_t n) */
    .globl memset
memset:
    mv      t0, a0
1:  beqz    a2, 2f
    sb      a1, 0(t0)
    addi    t0, t0, 1
    addi    a2, a2, -1
    j       1b
2:  ret
