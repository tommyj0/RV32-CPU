`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: core
// CPU + instruction/data memories + address decode.
//
//   0x0000_0000  ROM  (instructions, and read-only data through port B)
//   0x4000_0000  RAM
//   0x8000_0000  unmapped: reads return 0, writes are ignored
//   0xC000_0000  I/O bus (peripherals in top)
//
// All data sources have a registered read, so the read-data select is
// registered alongside the request and applied the following cycle (WB).
// I/O peripherals must likewise return read data one cycle after bus_re_o.
//////////////////////////////////////////////////////////////////////////////////
`include "reg_map.vh"

module core #
(
    parameter ROMAddrWidth = 14,
    parameter RAMAddrWidth = 14
)
(
  input  logic        clk,
  input  logic        rst,
  input  logic [31:0] bus_rdata_i,
  output logic [31:0] bus_addr_o,
  output logic [31:0] bus_wdata_o,
  output logic [3:0]  bus_be_o,
  output logic        bus_we_o,
  output logic        bus_re_o
);

logic [31:0] imem_addr;
logic [31:0] imem_rdata;
logic [31:0] dmem_addr;
logic        dmem_re;
logic        dmem_we;
logic [3:0]  dmem_be;
logic [31:0] dmem_wdata;
logic [31:0] dmem_rdata;

cpu cpu1 (
    .clk(clk),
    .rst(rst),
    .imem_addr_o(imem_addr),
    .imem_rdata_i(imem_rdata),
    .dmem_addr_o(dmem_addr),
    .dmem_re_o(dmem_re),
    .dmem_we_o(dmem_we),
    .dmem_be_o(dmem_be),
    .dmem_wdata_o(dmem_wdata),
    .dmem_rdata_i(dmem_rdata)
);

// ---------------------------------------------------------- address decode
localparam logic [1:0] SEL_NONE = 2'd0;
localparam logic [1:0] SEL_ROM  = 2'd1;
localparam logic [1:0] SEL_RAM  = 2'd2;
localparam logic [1:0] SEL_BUS  = 2'd3;

logic rom_sel, ram_sel, bus_sel;
assign rom_sel = (dmem_addr & `QUAD_MASK) == `ROM_BASE_ADDR;
assign ram_sel = (dmem_addr & `QUAD_MASK) == `RAM_BASE_ADDR;
assign bus_sel = (dmem_addr & `QUAD_MASK) == `IO_BASE_ADDR;

logic [1:0]  rdata_sel_q;   // source of the data returning this cycle
logic [31:0] rom_rdata_b;
logic [31:0] ram_rdata;

always@(posedge clk)
begin
    if (rst || !dmem_re)
        rdata_sel_q <= SEL_NONE;
    else if (rom_sel)
        rdata_sel_q <= SEL_ROM;
    else if (ram_sel)
        rdata_sel_q <= SEL_RAM;
    else if (bus_sel)
        rdata_sel_q <= SEL_BUS;
    else
        rdata_sel_q <= SEL_NONE;
end

always@(*)
begin
    case (rdata_sel_q)
        SEL_ROM: dmem_rdata = rom_rdata_b;
        SEL_RAM: dmem_rdata = ram_rdata;
        SEL_BUS: dmem_rdata = bus_rdata_i;
        default: dmem_rdata = 32'h0;
    endcase
end

assign bus_addr_o  = dmem_addr;
assign bus_wdata_o = dmem_wdata;
assign bus_be_o    = bus_sel ? dmem_be : 4'b0000;
assign bus_we_o    = dmem_we && bus_sel;
assign bus_re_o    = dmem_re && bus_sel;

// ------------------------------------------------------------------ memories
rom #(
    .ROMAddrWidth(ROMAddrWidth),
    .INIT_FILE("mem/rom.mem")
) rom1 (
    .clk(clk),
    .en(1'b1),
    .addr_i(imem_addr[ROMAddrWidth - 1:0]),
    .r_data_o(imem_rdata),
    .addr_b_i(dmem_addr[ROMAddrWidth - 1:0]),
    .r_data_b_o(rom_rdata_b)
);

ram #(
    .RAMAddrWidth(RAMAddrWidth),
    .INIT_FILE("mem/ram.mem")
) ram1 (
    .clk(clk),
    .en(1'b1),
    .be_i((dmem_we && ram_sel) ? dmem_be : 4'b0000),
    .addr_i(dmem_addr[RAMAddrWidth - 1:0]),
    .w_data_i(dmem_wdata),
    .r_data_o(ram_rdata)
);

endmodule
