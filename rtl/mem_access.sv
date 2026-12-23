`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: mem_access
//
// Drives the data memory port from EX/MEM and registers MEM/WB.
// Memories have a registered read, so load data returns in WB (see write_back).
// Stores are formatted here: the store data is replicated across the word
// and the byte enables select the bytes to write.
// Misaligned accesses are not supported (no trap): a misaligned store is
// dropped (all byte enables 0) and misaligned_o is raised.
//////////////////////////////////////////////////////////////////////////////////
`include "ctrl.vh"

module mem_access (
    input  logic        clk,
    input  logic        rst,
    // EX/MEM
    input  logic        valid_exe_mem_i,
    input  logic [31:0] PC_exe_mem_i,
    input  logic [31:0] next_PC_exe_mem_i,
    input  logic [31:0] instr_exe_mem_i,
    input  logic [31:0] alu_out_exe_mem_i,
    input  logic [31:0] rs1_exe_mem_i,
    input  logic [31:0] w_data_exe_mem_i,
    input  logic [4:0]  write_reg_exe_mem_i,
    input  logic        ctrl_write_reg_exe_mem_i,
    input  logic        ctrl_mem_read_exe_mem_i,
    input  logic        ctrl_mem_write_exe_mem_i,
    input  logic [2:0]  funct3_exe_mem_i,
    // data memory request
    output logic [31:0] dmem_addr_o,
    output logic        dmem_re_o,
    output logic        dmem_we_o,
    output logic [3:0]  dmem_be_o,
    output logic [31:0] dmem_wdata_o,
    output logic        misaligned_o,
    // MEM/WB pipeline register
    output logic        valid_mem_wb_o,
    output logic [31:0] PC_mem_wb_o,
    output logic [31:0] next_PC_mem_wb_o,
    output logic [31:0] instr_mem_wb_o,
    output logic [31:0] reg_out_mem_wb_o,     // ALU result / load address
    output logic [4:0]  write_reg_mem_wb_o,
    output logic        ctrl_write_reg_mem_wb_o,
    output logic        ctrl_mem_read_mem_wb_o,
    output logic [2:0]  funct3_mem_wb_o,
    output logic [3:0]  mem_wmask_mem_wb_o,   // trace: bytes written by a store
    output logic [31:0] mem_wdata_mem_wb_o,
    output logic [31:0] rs1_mem_wb_o,         // trace: operand values read
    output logic [31:0] rs2_mem_wb_o
);

logic [1:0]  offset;
logic [3:0]  be;
logic [31:0] wdata;
logic        aligned;

assign offset = alu_out_exe_mem_i[1:0];

always@(*)
begin
    case (funct3_exe_mem_i[1:0])
        2'b00: begin   // byte
            aligned = 1'b1;
            be      = 4'b0001 << offset;
            wdata   = {4{w_data_exe_mem_i[7:0]}};
        end
        2'b01: begin   // half
            aligned = (offset[0] == 1'b0);
            be      = offset[1] ? 4'b1100 : 4'b0011;
            wdata   = {2{w_data_exe_mem_i[15:0]}};
        end
        default: begin // word
            aligned = (offset == 2'b00);
            be      = 4'b1111;
            wdata   = w_data_exe_mem_i;
        end
    endcase
end

logic is_store;
logic is_load;
assign is_store = valid_exe_mem_i && ctrl_mem_write_exe_mem_i;
assign is_load  = valid_exe_mem_i && ctrl_mem_read_exe_mem_i;

assign dmem_addr_o  = alu_out_exe_mem_i;
assign dmem_re_o    = is_load;
assign dmem_we_o    = is_store && aligned;
assign dmem_be_o    = (is_store && aligned) ? be : 4'b0000;
assign dmem_wdata_o = wdata;
assign misaligned_o = (is_store || is_load) && !aligned;

always@(posedge clk)
begin
    PC_mem_wb_o        <= PC_exe_mem_i;
    next_PC_mem_wb_o   <= next_PC_exe_mem_i;
    instr_mem_wb_o     <= instr_exe_mem_i;
    reg_out_mem_wb_o   <= alu_out_exe_mem_i;
    write_reg_mem_wb_o <= write_reg_exe_mem_i;
    funct3_mem_wb_o    <= funct3_exe_mem_i;
    mem_wmask_mem_wb_o <= dmem_be_o;
    mem_wdata_mem_wb_o <= wdata;
    rs1_mem_wb_o       <= rs1_exe_mem_i;
    rs2_mem_wb_o       <= w_data_exe_mem_i;
    if (rst)
    begin
        valid_mem_wb_o          <= 1'b0;
        ctrl_write_reg_mem_wb_o <= 1'b0;
        ctrl_mem_read_mem_wb_o  <= 1'b0;
    end
    else
    begin
        valid_mem_wb_o          <= valid_exe_mem_i;
        ctrl_write_reg_mem_wb_o <= ctrl_write_reg_exe_mem_i;
        ctrl_mem_read_mem_wb_o  <= ctrl_mem_read_exe_mem_i;
    end
end

endmodule
