`timescale 1ns / 1ps

`include "alu_ops.vh"

module alu(
    input logic [31:0] in1_i,
    input logic [31:0] in2_i,
    input logic [3:0] alu_op_i,
    output logic zero_o,
    output logic [31:0] alu_result_o,
    output logic overflow_o
);

// RV32 shifts use only the low 5 bits of the shift amount
logic [4:0] shamt;
assign shamt = in2_i[4:0];

assign zero_o = (alu_result_o == 'h0);

always@(*)
begin
    overflow_o = 1'b0;
    case(alu_op_i)
        `ADD:  {overflow_o,alu_result_o} = {1'b0, in1_i} + {1'b0, in2_i};
        `SUB:  {overflow_o,alu_result_o} = {1'b0, in1_i} - {1'b0, in2_i};
        `AND:  alu_result_o = in1_i & in2_i;
        `OR:   alu_result_o = in1_i | in2_i;
        `XOR:  alu_result_o = in1_i ^ in2_i;
        `SLL:  alu_result_o = in1_i << shamt;
        `SRL:  alu_result_o = in1_i >> shamt;
        `SRA:  alu_result_o = $signed(in1_i) >>> shamt;
        `SLT:  alu_result_o = ($signed(in1_i) < $signed(in2_i)) ? 32'd1 : 32'd0;
        `SLTU: alu_result_o = (in1_i < in2_i) ? 32'd1 : 32'd0;
        // `MUL: {overflow,alu_result} = in1_i * in2_i;
        // `DIV: {overflow,alu_result} = in1_i / in2_i;
        // `REM: {overflow,alu_result} = in1_i % in2_i;
        default: alu_result_o = 'X;
    endcase
end
endmodule
