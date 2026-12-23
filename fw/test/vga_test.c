#include "vga_interface.h"

int
main()
{
  display_t game_display;
  if (vga_display_init(&game_display, VGA_FB_WIDTH, VGA_FB_HEIGHT, 1) != 0)
    return 1;
  int i;
  int j;
  for (i = 0; i < 200; i++) {
    for (j = 0;j  < 150; j++) {
      vga_draw_single_pixel(i,j,0xF0F);
    }
  }
  return 0;
}
