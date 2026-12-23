`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: write_back
// Selects the register write value.  Load data arrives here from the data
// memory (registered read) and is shifted to the addressed byte/half and
// sign- or zero-extended according to funct3.
//////////////////////////////////////////////////////////////////////////////////
`include "ctrl.vh"

module write_back(
    input  logic        valid_mem_wb_i,
    input  logic [31:0] r_data_mem_wb_i,         // raw word from data memory
    input  logic [31:0] reg_out_mem_wb_i,        // ALU result / load address
    input  logic [4:0]  write_reg_mem_wb_i,
    input  logic        ctrl_write_reg_mem_wb_i,
    input  logic        ctrl_mem_read_mem_wb_i,
    input  logic [2:0]  funct3_mem_wb_i,
    output logic [31:0] write_data_wb_id_o,
    output logic [4:0]  write_reg_wb_id_o,
    output logic        ctrl_write_reg_wb_id_o
);

logic [1:0]  offset;
logic [31:0] shifted;
logic [31:0] load_data;
logic        sign_bit;

// Load data comes straight from the RAM output, and the extension bit fills
// up to 24 bits of a value that feeds both forwarding muxes, so it has a
// fanout near 100 on the critical path (RAM -> forward -> branch -> next PC
// -> ROM address).  max_fanout makes Vivado replicate its driver.
(* max_fanout = 16 *) logic ext_fill;

assign offset  = reg_out_mem_wb_i[1:0];
assign shifted = r_data_mem_wb_i >> {offset, 3'b000};

// sign of the addressed byte (LB) or halfword (LH), taken from the raw word
// so it does not pass through the 32-bit shifter
always@(*)
begin
    if (funct3_mem_wb_i[0])
        sign_bit = offset[1] ? r_data_mem_wb_i[31] : r_data_mem_wb_i[15];
    else
        case (offset)
            2'd0:    sign_bit = r_data_mem_wb_i[7];
            2'd1:    sign_bit = r_data_mem_wb_i[15];
            2'd2:    sign_bit = r_data_mem_wb_i[23];
            default: sign_bit = r_data_mem_wb_i[31];
        endcase
end

assign ext_fill = !funct3_mem_wb_i[2] && sign_bit;      // LB/LH sign, LBU/LHU zero

always@(*)
begin
    case (funct3_mem_wb_i[1:0])
        2'b00:   load_data = {{24{ext_fill}}, shifted[7:0]};   // LB, LBU
        2'b01:   load_data = {{16{ext_fill}}, shifted[15:0]};  // LH, LHU
        default: load_data = r_data_mem_wb_i;                  // LW
    endcase
end

assign write_data_wb_id_o     = ctrl_mem_read_mem_wb_i ? load_data : reg_out_mem_wb_i;
assign write_reg_wb_id_o      = write_reg_mem_wb_i;
assign ctrl_write_reg_wb_id_o = valid_mem_wb_i && ctrl_write_reg_mem_wb_i;

endmodule
