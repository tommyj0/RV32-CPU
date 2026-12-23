#include "vga_interface.h"

int
vga_display_init(display_t * pdisplay, uint32_t width, uint32_t height, uint32_t scale)
{
  if (width != VGA_FB_WIDTH || height != VGA_FB_HEIGHT || scale != 1)
    return -1;
  pdisplay->width = width;
  pdisplay->height = height;
  pdisplay->scale = scale;
  return 0;
}

void
vga_draw_single_pixel(uint32_t x,uint32_t y, uint32_t colour12b)
{
  uint32_t wdata = 0;
  wdata = colour12b;
  wdata <<= 10; // create space for coords
  wdata |= (y << 1);
  wdata <<= 10;
  wdata |= (x << 1);
  *(volatile uint32_t*)VGA_ADDR = wdata;
}
