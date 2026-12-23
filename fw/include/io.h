#pragma once

#include <stdint.h>

#include "reg_map.h"

void io_write_u32(uint32_t addr, uint32_t data);
void io_write_i32(uint32_t addr, int32_t data);

uint32_t io_read_u32(uint32_t addr);
int32_t io_read_i32(uint32_t addr);

static inline void led_write(uint32_t value) { io_write_u32(LED_ADDR, value & 0xFFFFu); }
static inline uint32_t led_read(void) { return io_read_u32(LED_ADDR); }
static inline uint32_t buttons_read(void) { return io_read_u32(BTN_ADDR) & 0x1Fu; }
