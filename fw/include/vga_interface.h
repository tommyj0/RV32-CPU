#pragma once

#include <stdint.h>

#include "reg_map.h"

// The hardware frame buffer has a fixed mode: 800x600 output, pixel-doubled
// from a 400x300 buffer with 8-bit colour (not enough BRAM for more).
#define VGA_FB_WIDTH  400u
#define VGA_FB_HEIGHT 300u

typedef struct display_t {
  uint32_t width;
  uint32_t height;
  // resolution reduction cos the FPGA sucks (not enough BRAM)
  uint32_t scale;
} display_t;

// Returns 0 on success, -1 if the requested mode is not the hardware mode
// (the resolution is fixed in hardware and cannot be configured).
int vga_display_init(display_t * pdisplay, uint32_t width, uint32_t height, uint32_t scale);

/*
Draws pixel in 32 bit access [colour12b[12], y[10], x[10]]
Coordinates outside the frame buffer are ignored by the hardware.
*/
void vga_draw_single_pixel(uint32_t x,uint32_t y, uint32_t colour12b);
