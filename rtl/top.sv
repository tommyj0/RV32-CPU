`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: top
// Basys 3 top level: core + I/O peripherals.
//
// I/O map (each device decodes its whole 16-byte window, see reg_map.vh):
//   VGA_ADDR  W   pixel write {colour[11:0], y[9:0], x[9:0]} (full-word stores)
//   LED_ADDR  R/W LEDs [15:0]
//   BTN_ADDR  R   buttons [4:0] (synchronised)
// Peripheral read data is registered: it returns one cycle after bus_re.
//////////////////////////////////////////////////////////////////////////////////
`include "reg_map.vh"

module top #
(
  parameter DISPLAY_WIDTH=800,
  parameter DISPLAY_HEIGHT=600,
  parameter DISPLAY_SCALE=2
)
(
  input  logic        clk,
  input  logic        rst,
  input  logic [4:0]  btns_i,
  output logic [15:0] led_o,
  output logic [11:0] colour_out_o,
  output logic        HS_o,
  output logic        VS_o
);

// I/O bus
logic [31:0] bus_addr;
logic [31:0] bus_rdata_q;
logic [31:0] bus_wdata;
logic [3:0]  bus_be;
logic        bus_we;
logic        bus_re;

core core1 (
  .clk(clk),
  .rst(rst),
  .bus_rdata_i(bus_rdata_q),
  .bus_addr_o(bus_addr),
  .bus_wdata_o(bus_wdata),
  .bus_be_o(bus_be),
  .bus_we_o(bus_we),
  .bus_re_o(bus_re)
);

logic vga_sel, led_sel, btn_sel, timer_sel;
assign vga_sel   = (bus_addr & `IO_DEV_MASK) == `VGA_ADDR;
assign led_sel   = (bus_addr & `IO_DEV_MASK) == `LED_ADDR;
assign btn_sel   = (bus_addr & `IO_DEV_MASK) == `BTN_ADDR;
assign timer_sel = (bus_addr & `IO_DEV_MASK) == `TIMER_ADDR;

// Cycle counter (read-only): clock cycles since reset, wraps after 2^32
logic [31:0] cycle_q;
always@(posedge clk)
begin
  if (rst)
    cycle_q <= 32'h0;
  else
    cycle_q <= cycle_q + 32'd1;
end

// LEDs
logic [15:0] led_q;
assign led_o = led_q;

always@(posedge clk)
begin
  if (rst)
    led_q <= 16'h0;
  else if (bus_we && led_sel)
  begin
    if (bus_be[0]) led_q[7:0]  <= bus_wdata[7:0];
    if (bus_be[1]) led_q[15:8] <= bus_wdata[15:8];
  end
end

// Buttons: two-flop synchroniser
logic [4:0] btns_meta_q, btns_q;
always@(posedge clk)
begin
  btns_meta_q <= btns_i;
  btns_q      <= btns_meta_q;
end

// Registered read data
always@(posedge clk)
begin
  if (rst || !bus_re)
    bus_rdata_q <= 32'h0;
  else if (led_sel)
    bus_rdata_q <= {16'h0, led_q};
  else if (btn_sel)
    bus_rdata_q <= {27'h0, btns_q};
  else if (timer_sel)
    bus_rdata_q <= cycle_q;
  else
    bus_rdata_q <= 32'h0;
end

// VGA logic
logic [11:0]         colour;
logic [10:0]         x;
logic [9:0]          y;
logic                frame_trig_q;

vga_driver  #
(
  .DISPLAY_WIDTH(DISPLAY_WIDTH),
  .DISPLAY_HEIGHT(DISPLAY_HEIGHT)
)
vga_driver1
(
    .clk(clk),
    .rst(rst),
    .colour_in_i(colour),
    .colour_out_o(colour_out_o),
    .x_o(x),
    .y_o(y),
    .HS_o(HS_o),
    .VS_o(VS_o),
    .frame_trig_o(frame_trig_q)
);

logic vga_we;
assign vga_we = bus_we && vga_sel && (bus_be == 4'b1111);

vga_memory  #
(
  .DISPLAY_WIDTH(DISPLAY_WIDTH/DISPLAY_SCALE),
  .DISPLAY_HEIGHT(DISPLAY_HEIGHT/DISPLAY_SCALE)
)
vga_memory1
(
    .clk(clk),
    .rst(rst),
    .colour_out_o(colour),
    .x_i(x),
    .y_i(y),
    .bus_wdata_i(bus_wdata),
    .vga_we_i(vga_we),
    .frame_trig_i(frame_trig_q)
);

endmodule
