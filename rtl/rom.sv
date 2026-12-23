`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: rom
// Dual-port read-only memory (one BRAM): port A fetches instructions, port B
// serves data loads (.rodata and the .data load image).  Both reads are
// registered.  Addresses are byte addresses; the low two bits are ignored.
//////////////////////////////////////////////////////////////////////////////////

module rom #
(
    parameter ROMAddrWidth = 14,
    parameter ROMWordWidth = 32,
    parameter INIT_FILE = "mem/rom.mem"
)
(
    input  logic                      clk,
    input  logic                      en,
    input  logic [ROMAddrWidth - 1:0] addr_i,    // port A (instruction)
    output logic [ROMWordWidth - 1:0] r_data_o,
    input  logic [ROMAddrWidth - 1:0] addr_b_i,  // port B (data)
    output logic [ROMWordWidth - 1:0] r_data_b_o
);

logic [ROMWordWidth - 1:0] mem_q [0:2**(ROMAddrWidth - 2) - 1];
logic [ROMWordWidth - 1:0] r_data_q;
logic [ROMWordWidth - 1:0] r_data_b_q;

assign r_data_o   = r_data_q;
assign r_data_b_o = r_data_b_q;

initial $readmemh(INIT_FILE, mem_q);

// synchronous reads so the memory maps onto block RAM
always@(posedge clk)
    if (en)
    begin
        r_data_q   <= mem_q[addr_i[ROMAddrWidth - 1:2]];
        r_data_b_q <= mem_q[addr_b_i[ROMAddrWidth - 1:2]];
    end

endmodule
