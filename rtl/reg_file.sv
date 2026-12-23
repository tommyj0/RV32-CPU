`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: reg_file
// 31 x 32-bit registers, x0 hard-wired to zero.  Combinational reads with
// write-through: a read of the register being written this cycle returns the
// new value, so WB -> ID needs no extra forwarding.
//////////////////////////////////////////////////////////////////////////////////

module reg_file(
    input  logic        clk,
    input  logic [4:0]  read_reg1_i,
    input  logic [4:0]  read_reg2_i,
    input  logic [4:0]  write_reg_i,
    input  logic [31:0] write_data_i,
    input  logic        write_reg_enable_i,
    output logic [31:0] read_data1_o,
    output logic [31:0] read_data2_o
);

logic [31:0] regs_q [1:31];

integer i;
initial
    for (i = 1; i < 32; i = i + 1)
        regs_q[i] = 32'h0;

assign read_data1_o = (read_reg1_i == 5'd0) ? 32'h0 :
                      (write_reg_enable_i && write_reg_i == read_reg1_i) ? write_data_i :
                      regs_q[read_reg1_i];
assign read_data2_o = (read_reg2_i == 5'd0) ? 32'h0 :
                      (write_reg_enable_i && write_reg_i == read_reg2_i) ? write_data_i :
                      regs_q[read_reg2_i];

always@(posedge clk)
begin
    if (write_reg_enable_i && write_reg_i != 5'd0)
        regs_q[write_reg_i] <= write_data_i;
end

endmodule
