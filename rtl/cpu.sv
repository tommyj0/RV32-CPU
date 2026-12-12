`timescale 1ns / 1ps

////////////////////////////////////////////////////////////////////////////////
//
// MODULE: CPU
//
////////////////////////////////////////////////////////////////////////////////


module cpu(
    input logic               clk,
    input logic               rst,
    input logic  [31:0]       rom_rdata_i,
    input logic  [31:0]       ram_rdata_i,
    output logic              ram_we_o,
    output logic [31:0]       ram_wdata_o,
    output logic [31:0]       rom_addr_o,
    output logic [31:0]       ram_addr_o,
    output logic [15:0]       led_o
);

// Instruction Fetch wires
logic [31:0] PC_branch_mem_if_i;
assign PC_branch_mem_if_i = 0; // TODO fix
logic        ctrl_branch_mem_if_i;

logic [31:0] PC_if_id_q;
logic [31:0] instr_if_id_i;
// Decode asserts this to hold instruction fetch during a load-use hazard.
// Declare it before its first use to avoid creating an implicit net.
logic        stall_id;

// Instruction Fetch instantiation
instr_fetch u_instr_fetch(
    .clk(clk),
    .rst(rst),
    .branch_mem_if_i(ctrl_branch_mem_if_i),
    .PC_branch_mem_if_i(PC_branch_mem_if_i),
    .stall_i(stall_id),
    // .instr_if_id_i(instr_if_id_i),
    .PC_if_id_o(PC_if_id_q)
);
assign instr_if_id_i = rom_rdata_i;
assign rom_addr_o = PC_if_id_q;

// Decode wires
logic [31:0] rs1_id_exe_q;
logic [31:0] rs2_id_exe_q;
logic [31:0] PC_id_exe_q;
logic [31:0] imm_id_exe_q;
logic [4:0]  write_reg_wb_id_i;
logic [31:0] write_data_wb_id_i;
logic [0:0]  ctrl_write_reg_wb_id; // finish at id

logic [4:0]  write_reg_id_exe_q;

// ctrl wires
logic [0:0]    ctrl_branch_id_exe_q; // finishes at instr_fetch
logic [0:0]    ctrl_mem_read_id_exe_q; // finishes at mem_access
logic [0:0]    ctrl_mem_to_reg_id_exe_q; // finish at wb
logic [1:0]    ctrl_alu_op_id_exe_q; // finish at exe
logic [0:0]    ctrl_mem_write_id_exe_q; // finish at mem_q
logic [0:0]    ctrl_alu_src_id_exe_q; // finish at exe
logic [0:0]    ctrl_write_reg_id_exe_q; // finish at id

// alu ctrl wires
logic [2:0]    funct3_id_exe_q;
logic [0:0]    funct7_5_id_exe_q;

// Decode instantiation
decode u_decode(
    .clk(clk),
    .rst(rst),
    .instr_if_id_i(instr_if_id_i),
    .PC_if_id_i(PC_if_id_q),
    .write_reg_wb_id_i(write_reg_wb_id_i),
    .write_data_wb_id_i(write_data_wb_id_i),
    .write_reg_enable_wb_id_i(ctrl_write_reg_wb_id),
    .rs1_id_exe_o(rs1_id_exe_q),
    .rs2_id_exe_o(rs2_id_exe_q),
    .PC_id_exe_o(PC_id_exe_q),
    .imm_id_exe_o(imm_id_exe_q),
    .write_reg_id_exe_o(write_reg_id_exe_q),
    .ctrl_branch_id_exe_o(ctrl_branch_id_exe_q),
    .ctrl_mem_read_id_exe_o(ctrl_mem_read_id_exe_q),
    .ctrl_mem_to_reg_id_exe_o(ctrl_mem_to_reg_id_exe_q),
    .ctrl_alu_op_id_exe_o(ctrl_alu_op_id_exe_q),
    .ctrl_mem_write_id_exe_o(ctrl_mem_write_id_exe_q),
    .ctrl_alu_src_id_exe_o(ctrl_alu_src_id_exe_q),
    .ctrl_write_reg_id_exe_o(ctrl_write_reg_id_exe_q),
    .funct3_id_exe_o(funct3_id_exe_q),
    .funct7_5_id_exe_o(funct7_5_id_exe_q),
    .stall_out_o(stall_id)
);

// Execute wires
logic [31:0] alu_result_exe_mem_q;
logic        zero_exe_mem_q;
logic [31:0] PC_branch_exe_mem_q;
logic [31:0] rs2_exe_mem_q;
logic [4:0]  write_reg_exe_mem_q;

// ctrl wires
logic [0:0]    ctrl_branch_exe_mem_q; // finishes at instr_fetch
logic [0:0]    ctrl_mem_read_exe_mem_q; // finishes at mem_access
logic [0:0]    ctrl_mem_to_reg_exe_mem_q; // finish at wb
logic [0:0]    ctrl_mem_write_exe_mem_q; // finish at mem_q
logic [0:0]    ctrl_write_reg_exe_mem_q; // finish at id


// Execute instantiation
execute u_execute(
    // inputs
    .clk(clk),
    .rst(rst),
    .PC_id_exe_i(PC_id_exe_q),
    .rs1_id_exe_i(rs1_id_exe_q),
    .rs2_id_exe_i(rs2_id_exe_q),
    .imm_id_exe_i(imm_id_exe_q),
    .ctrl_alu_src_id_exe_i(ctrl_alu_src_id_exe_q),
    .ctrl_alu_op_id_exe_i(ctrl_alu_op_id_exe_q),
    .ctrl_branch_id_exe_i(ctrl_branch_id_exe_q),
    .ctrl_mem_read_id_exe_i(ctrl_mem_read_id_exe_q),
    .ctrl_mem_to_reg_id_exe_i(ctrl_mem_to_reg_id_exe_q),
    .ctrl_mem_write_id_exe_i(ctrl_mem_write_id_exe_q),
    .ctrl_write_reg_id_exe_i(ctrl_write_reg_id_exe_q),
    .write_reg_id_exe_i(write_reg_id_exe_q),
    .funct3_id_exe_i(funct3_id_exe_q),
    .funct7_5_id_exe_i(funct7_5_id_exe_q),
    // outputs
    .alu_result_exe_mem_o(alu_result_exe_mem_q),
    .zero_exe_mem_o(zero_exe_mem_q),
    .PC_branch_exe_mem_o(PC_branch_exe_mem_q), // TODO connect to mem_q
    .rs2_exe_mem_o(rs2_exe_mem_q),
    .write_reg_exe_mem_o(write_reg_exe_mem_q),
    .ctrl_branch_exe_mem_o(ctrl_branch_exe_mem_q),
    .ctrl_mem_read_exe_mem_o(ctrl_mem_read_exe_mem_q),
    .ctrl_mem_to_reg_exe_mem_o(ctrl_mem_to_reg_exe_mem_q),
    .ctrl_mem_write_exe_mem_o(ctrl_mem_write_exe_mem_q),
    .ctrl_write_reg_exe_mem_o(ctrl_write_reg_exe_mem_q)
);

// Memory Access wires
logic [31:0] r_data_mem_wb_i;
logic [31:0] reg_out_mem_wb_q;
logic [4:0]  write_reg_mem_wb_q;

// ctrl wires
// logic [0:0]    ctrl_branch_mem_if_i; // finishes at instr_fetch
logic [0:0]    ctrl_mem_to_reg_mem_wb_q; // finish at wb
logic [0:0]    ctrl_write_reg_mem_wb_q; // finish at id

// Memory Access instantiation
mem_access u_mem_access(
    // INPUTS
    .clk(clk),
    .ctrl_branch_exe_mem_i(ctrl_branch_exe_mem_q),
    .ctrl_mem_read_exe_mem_i(ctrl_mem_read_exe_mem_q),
    // .ctrl_mem_write_exe_mem_i(ctrl_mem_write_exe_mem_q),
    .ctrl_mem_to_reg_exe_mem_i(ctrl_mem_to_reg_exe_mem_q),
    .ctrl_write_reg_exe_mem_i(ctrl_write_reg_exe_mem_q),
    .alu_out_exe_mem_i(alu_result_exe_mem_q),
    // .w_data_exe_mem_i(rs2_exe_mem_q),
    .write_reg_exe_mem_i(write_reg_exe_mem_q),
    // .r_data_mem_wb(r_data_mem_wb_i),
    // OUTPUTS
    .reg_out_mem_wb_o(reg_out_mem_wb_q),
    .write_reg_mem_wb_o(write_reg_mem_wb_q),
    .ctrl_branch_mem_wb_o(ctrl_branch_mem_if_i),
    .ctrl_mem_to_reg_mem_wb_o(ctrl_mem_to_reg_mem_wb_q),
    .ctrl_write_reg_mem_wb_o(ctrl_write_reg_mem_wb_q)
);

assign r_data_mem_wb_i = ram_rdata_i;

assign ram_addr_o = alu_result_exe_mem_q;

assign ram_we_o = ctrl_mem_write_exe_mem_q;

assign ram_wdata_o = rs2_exe_mem_q;


// write back instantiation
write_back u_write_back(
    // inputs
    // .clk(clk),
    .r_data_mem_wb_i(r_data_mem_wb_i),
    .reg_out_mem_wb_i(reg_out_mem_wb_q),
    .write_reg_mem_wb_i(write_reg_mem_wb_q),
    // .ctrl_branch_mem_wb_i(ctrl_branch_mem_wb_q),
    .ctrl_mem_to_reg_mem_wb_i(ctrl_mem_to_reg_mem_wb_q),
    .ctrl_write_reg_mem_wb_i(ctrl_write_reg_mem_wb_q),
    // outputs
    .write_data_wb_id_o(write_data_wb_id_i),
    .write_reg_wb_id_o(write_reg_wb_id_i),
    .ctrl_write_reg_wb_id_o(ctrl_write_reg_wb_id)
    // .ctrl_branch_wb_if_q(ctrl_branch_wb_if)
);


assign led_o = r_data_mem_wb_i[15:0];

endmodule
