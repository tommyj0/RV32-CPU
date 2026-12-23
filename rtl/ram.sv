`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: ram
// Single-port data RAM with per-byte write enables and a registered read
// (read-first).  Addresses are byte addresses; the low two bits are ignored.
//////////////////////////////////////////////////////////////////////////////////

module ram #
(
    parameter RAMAddrWidth = 14,
    parameter RAMWordWidth = 32,
    parameter INIT_FILE = "mem/ram.mem"
)
(
    input  logic                          clk,
    input  logic                          en,
    input  logic [RAMWordWidth/8 - 1:0]   be_i,      // byte write enables
    input  logic [RAMAddrWidth - 1:0]     addr_i,
    input  logic [RAMWordWidth - 1:0]     w_data_i,
    output logic [RAMWordWidth - 1:0]     r_data_o
);

logic [RAMWordWidth - 1:0] mem_q [0:2**(RAMAddrWidth - 2) - 1];
logic [RAMWordWidth - 1:0] r_data_q;

assign r_data_o = r_data_q;

initial $readmemh(INIT_FILE, mem_q);

integer i;
always@(posedge clk)
begin
    if (en)
    begin
        for (i = 0; i < RAMWordWidth/8; i = i + 1)
            if (be_i[i])
                mem_q[addr_i[RAMAddrWidth - 1:2]][8*i +: 8] <= w_data_i[8*i +: 8];
        r_data_q <= mem_q[addr_i[RAMAddrWidth - 1:2]];
    end
end
endmodule
