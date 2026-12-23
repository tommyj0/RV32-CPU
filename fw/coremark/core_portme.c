/*
 * CoreMark port for RV32-CPU: timing, seeds, console and a small printf.
 * Based on the barebones port (Copyright 2018 EEMBC, Apache License 2.0).
 */
#include <stdarg.h>
#include "coremark.h"
#include "core_portme.h"
#include "reg_map.h"

#if VALIDATION_RUN
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PERFORMANCE_RUN
volatile ee_s32 seed1_volatile = 0x0;
volatile ee_s32 seed2_volatile = 0x0;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PROFILE_RUN
volatile ee_s32 seed1_volatile = 0x8;
volatile ee_s32 seed2_volatile = 0x8;
volatile ee_s32 seed3_volatile = 0x8;
#endif
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

ee_u32 default_num_contexts = 1;

/* ------------------------------------------------------------------ timing */
static inline ee_u32 read_cycles(void)
{
    return *(volatile ee_u32 *)TIMER_ADDR;
}

static CORETIMETYPE start_time_val, stop_time_val;

void start_time(void) { start_time_val = read_cycles(); }
void stop_time(void)  { stop_time_val  = read_cycles(); }

CORE_TICKS get_time(void)
{
    return (CORE_TICKS)(stop_time_val - start_time_val);   /* clock cycles */
}

secs_ret time_in_secs(CORE_TICKS ticks)
{
    return (secs_ret)(ticks / CPU_CLOCK_HZ);
}

/* ------------------------------------------------------------------ setup */
void portable_init(core_portable *p, int *argc, char *argv[])
{
    (void)argc;
    (void)argv;
    if (sizeof(ee_ptr_int) < sizeof(ee_u8 *))
        ee_printf("ERROR! Please define ee_ptr_int to a type that holds a pointer!\n");
    if (sizeof(ee_u32) != 4)
        ee_printf("ERROR! Please define ee_u32 to a 32b unsigned type!\n");
    p->portable_id = 1;
}

void portable_fini(core_portable *p)
{
    p->portable_id = 0;
}

/* ------------------------------------------------------------------ console */
static void putch(char c)
{
    *(volatile ee_u32 *)SIM_PUTC_ADDR = (ee_u8)c;
}

/* printf subset used by CoreMark: %[-0][width][l|ll|h]{d,i,u,x,X,s,c,%} */
static int put_padded(const char *s, int len, int width, int left, char pad)
{
    int n = 0;
    if (!left)
        for (; len + n < width; n++) putch(pad);
    for (int i = 0; i < len; i++) putch(s[i]);
    n += len;
    if (left)
        for (; n < width; n++) putch(' ');
    return n;
}

int ee_printf(const char *fmt, ...)
{
    va_list ap;
    int     count = 0;
    va_start(ap, fmt);
    for (; *fmt; fmt++)
    {
        if (*fmt != '%')
        {
            putch(*fmt);
            count++;
            continue;
        }
        fmt++;
        int  left = 0, width = 0;
        char pad  = ' ';
        for (; *fmt == '-' || *fmt == '0'; fmt++)
        {
            if (*fmt == '-') left = 1;
            else             pad  = '0';
        }
        for (; *fmt >= '0' && *fmt <= '9'; fmt++)
            width = width * 10 + (*fmt - '0');
        while (*fmt == 'l' || *fmt == 'h')   /* all integers are 32 bits here */
            fmt++;

        char        buf[12];
        int         len = 0;
        const char *s   = buf;
        switch (*fmt)
        {
            case 'd':
            case 'i':
            case 'u':
            case 'x':
            case 'X': {
                ee_u32 v    = va_arg(ap, ee_u32);
                int    neg  = 0;
                ee_u32 base = (*fmt == 'x' || *fmt == 'X') ? 16 : 10;
                if ((*fmt == 'd' || *fmt == 'i') && (ee_s32)v < 0)
                {
                    neg = 1;
                    v   = -v;
                }
                char tmp[11];
                int  t = 0;
                do
                {
                    ee_u32 digit = v % base;
                    tmp[t++] = (char)(digit < 10 ? '0' + digit
                                                 : (*fmt == 'X' ? 'A' : 'a') + digit - 10);
                    v /= base;
                } while (v);
                if (neg) buf[len++] = '-';
                while (t) buf[len++] = tmp[--t];
                break;
            }
            case 'c':
                buf[len++] = (char)va_arg(ap, int);
                break;
            case 's':
                s = va_arg(ap, const char *);
                while (s[len]) len++;
                break;
            case '%':
                buf[len++] = '%';
                break;
            default:   /* unsupported conversion: print it literally */
                buf[len++] = '%';
                if (*fmt) buf[len++] = *fmt;
                else      fmt--;
                break;
        }
        count += put_padded(s, len, width, left, pad);
    }
    va_end(ap);
    return count;
}
