/*
 * CoreMark port for RV32-CPU (bare metal, RV32I, no OS, no libc).
 *
 * Based on the barebones port in the CoreMark distribution
 * (Copyright 2018 EEMBC, Apache License 2.0).  The benchmark sources
 * themselves (ext/coremark/core_*.c, coremark.h) are used unmodified.
 *
 *   timer    TIMER_ADDR, a free-running clock-cycle counter (100 MHz core)
 *   console  SIM_PUTC_ADDR (printed by the simulation testbench)
 */
#ifndef CORE_PORTME_H
#define CORE_PORTME_H

#include <stddef.h>
#include <stdint.h>

#define HAS_FLOAT   0          /* no FPU, and no soft-float library is linked */
#define HAS_TIME_H  0
#define USE_CLOCK   0
#define HAS_STDIO   0
#define HAS_PRINTF  0

#ifndef COMPILER_VERSION
#define COMPILER_VERSION "GCC" __VERSION__
#endif
#ifndef COMPILER_FLAGS
#define COMPILER_FLAGS FLAGS_STR
#endif
#define MEM_LOCATION "STACK"

typedef signed short   ee_s16;
typedef unsigned short ee_u16;
typedef int32_t        ee_s32;
typedef float          ee_f32;
typedef unsigned char  ee_u8;
typedef uint32_t       ee_u32;
typedef ee_u32         ee_ptr_int;
typedef size_t         ee_size_t;

#define align_mem(x) (void *)(4 + (((ee_ptr_int)(x)-1) & ~3))

#define CORETIMETYPE ee_u32
typedef ee_u32 CORE_TICKS;

#define SEED_METHOD SEED_VOLATILE
#define MEM_METHOD  MEM_STACK

#define MULTITHREAD 1
#define USE_PTHREAD 0
#define USE_FORK    0
#define USE_SOCKET  0

#define MAIN_HAS_NOARGC   1    /* crt0 calls main() without arguments */
#define MAIN_HAS_NORETURN 0

/* Core clock: the timer counts cycles of the 100 MHz system clock */
#define CPU_CLOCK_HZ 100000000u

extern ee_u32 default_num_contexts;

typedef struct CORE_PORTABLE_S
{
    ee_u8 portable_id;
} core_portable;

void portable_init(core_portable *p, int *argc, char *argv[]);
void portable_fini(core_portable *p);

#if !defined(PROFILE_RUN) && !defined(PERFORMANCE_RUN) && !defined(VALIDATION_RUN)
#if (TOTAL_DATA_SIZE == 1200)
#define PROFILE_RUN 1
#elif (TOTAL_DATA_SIZE == 2000)
#define PERFORMANCE_RUN 1
#else
#define VALIDATION_RUN 1
#endif
#endif

int ee_printf(const char *fmt, ...);

#endif /* CORE_PORTME_H */
