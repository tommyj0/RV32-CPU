`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
//
// MODULE: backend
//
// In-order execution pipeline fed by the frontend's fetch queue:
//
//   issue (decode, regfile read, load-use wait) | EX | MEM | WB
//
//  * Forwarding EX/MEM -> EX and MEM/WB -> EX for ALU results, register
//    file write-through for everything written back (including loads).
//  * A load's dependants wait in issue until the load reaches WB.
//  * Branches and JALR are resolved in EX and reported to the frontend,
//    which has stopped fetching after them.  Nothing is ever flushed.
//  * dmem has a registered read: data for a request made in MEM arrives in WB.
//
// rvfi_* describe each retiring instruction (in WB).  They are only used by
// the testbench and formal checkers; synthesis removes them.
//
////////////////////////////////////////////////////////////////////////////////

module backend(
    input  logic        clk,
    input  logic        rst,
    // fetch packets
    input  logic        fq_valid_i,
    input  logic [31:0] fq_pc_i,
    input  logic [31:0] fq_instr_i,
    output logic        fq_ready_o,
    // control-flow resolution to the frontend
    output logic        resolve_valid_o,
    output logic        resolve_taken_o,
    output logic [31:0] resolve_target_o,
    // data memory
    output logic [31:0] dmem_addr_o,
    output logic        dmem_re_o,
    output logic        dmem_we_o,
    output logic [3:0]  dmem_be_o,
    output logic [31:0] dmem_wdata_o,
    input  logic [31:0] dmem_rdata_i,   // data for the previous cycle's request
    // retirement trace
    output logic        rvfi_valid_o,
    output logic [31:0] rvfi_pc_rdata_o,
    output logic [31:0] rvfi_pc_wdata_o,
    output logic [31:0] rvfi_insn_o,
    output logic [31:0] rvfi_rs1_rdata_o,
    output logic [31:0] rvfi_rs2_rdata_o,
    output logic        rvfi_rd_we_o,
    output logic [4:0]  rvfi_rd_addr_o,
    output logic [31:0] rvfi_rd_wdata_o,
    output logic        rvfi_mem_read_o,
    output logic [31:0] rvfi_mem_addr_o,
    output logic [3:0]  rvfi_mem_wmask_o,
    output logic [31:0] rvfi_mem_wdata_o,
    output logic [31:0] rvfi_mem_rdata_o
);

// pipeline registers
logic        valid_mem_wb;
logic [31:0] PC_mem_wb, next_PC_mem_wb, instr_mem_wb, reg_out_mem_wb;
logic [4:0]  write_reg_mem_wb;
logic        ctrl_write_reg_mem_wb, ctrl_mem_read_mem_wb;
logic [2:0]  funct3_mem_wb;
logic [3:0]  mem_wmask_mem_wb;
logic [31:0] mem_wdata_mem_wb;
logic [31:0] rs1_mem_wb, rs2_mem_wb;
logic        valid_exe_mem;
logic [31:0] PC_exe_mem, next_PC_exe_mem, instr_exe_mem;
logic [31:0] alu_result_exe_mem, rs1_exe_mem, rs2_exe_mem;
logic [4:0]  write_reg_exe_mem;
logic        ctrl_write_reg_exe_mem, ctrl_mem_read_exe_mem, ctrl_mem_write_exe_mem;
logic [2:0]  funct3_exe_mem;

// ------------------------------------------------------------------- issue
/* verilator lint_off UNUSEDSIGNAL */
logic        stall_id;         // statistics in the testbench
/* verilator lint_on UNUSEDSIGNAL */
logic [4:0]  write_reg_wb_id;
logic [31:0] write_data_wb_id;
logic        ctrl_write_reg_wb_id;

logic        valid_id_exe;
logic [31:0] PC_id_exe, instr_id_exe;
logic [31:0] rs1_id_exe, rs2_id_exe, imm_id_exe;
logic [4:0]  rs1_addr_id_exe, rs2_addr_id_exe, write_reg_id_exe;
logic        ctrl_write_reg_id_exe, ctrl_mem_read_id_exe, ctrl_mem_write_id_exe;
logic        ctrl_branch_id_exe, ctrl_jal_id_exe, ctrl_jalr_id_exe;
logic [1:0]  ctrl_alu_op_id_exe, ctrl_alu_a_src_id_exe, ctrl_alu_b_src_id_exe;
logic [2:0]  funct3_id_exe;
logic        funct7_5_id_exe;

issue u_issue(
    .clk(clk),
    .rst(rst),
    .fq_valid_i(fq_valid_i),
    .instr_if_id_i(fq_instr_i),
    .PC_if_id_i(fq_pc_i),
    .ready_o(fq_ready_o),
    .load_mem_i(valid_exe_mem && ctrl_mem_read_exe_mem && ctrl_write_reg_exe_mem),
    .load_mem_rd_i(write_reg_exe_mem),
    .write_reg_wb_id_i(write_reg_wb_id),
    .write_data_wb_id_i(write_data_wb_id),
    .write_reg_enable_wb_id_i(ctrl_write_reg_wb_id),
    .stall_o(stall_id),
    .valid_id_exe_o(valid_id_exe),
    .PC_id_exe_o(PC_id_exe),
    .instr_id_exe_o(instr_id_exe),
    .rs1_id_exe_o(rs1_id_exe),
    .rs2_id_exe_o(rs2_id_exe),
    .rs1_addr_id_exe_o(rs1_addr_id_exe),
    .rs2_addr_id_exe_o(rs2_addr_id_exe),
    .imm_id_exe_o(imm_id_exe),
    .write_reg_id_exe_o(write_reg_id_exe),
    .ctrl_write_reg_id_exe_o(ctrl_write_reg_id_exe),
    .ctrl_mem_read_id_exe_o(ctrl_mem_read_id_exe),
    .ctrl_mem_write_id_exe_o(ctrl_mem_write_id_exe),
    .ctrl_branch_id_exe_o(ctrl_branch_id_exe),
    .ctrl_jal_id_exe_o(ctrl_jal_id_exe),
    .ctrl_jalr_id_exe_o(ctrl_jalr_id_exe),
    .ctrl_alu_op_id_exe_o(ctrl_alu_op_id_exe),
    .ctrl_alu_a_src_id_exe_o(ctrl_alu_a_src_id_exe),
    .ctrl_alu_b_src_id_exe_o(ctrl_alu_b_src_id_exe),
    .funct3_id_exe_o(funct3_id_exe),
    .funct7_5_id_exe_o(funct7_5_id_exe)
);

// ------------------------------------------------------------------- EX
execute u_execute(
    .clk(clk),
    .rst(rst),
    .valid_id_exe_i(valid_id_exe),
    .PC_id_exe_i(PC_id_exe),
    .instr_id_exe_i(instr_id_exe),
    .rs1_id_exe_i(rs1_id_exe),
    .rs2_id_exe_i(rs2_id_exe),
    .rs1_addr_id_exe_i(rs1_addr_id_exe),
    .rs2_addr_id_exe_i(rs2_addr_id_exe),
    .imm_id_exe_i(imm_id_exe),
    .write_reg_id_exe_i(write_reg_id_exe),
    .ctrl_write_reg_id_exe_i(ctrl_write_reg_id_exe),
    .ctrl_mem_read_id_exe_i(ctrl_mem_read_id_exe),
    .ctrl_mem_write_id_exe_i(ctrl_mem_write_id_exe),
    .ctrl_branch_id_exe_i(ctrl_branch_id_exe),
    .ctrl_jal_id_exe_i(ctrl_jal_id_exe),
    .ctrl_jalr_id_exe_i(ctrl_jalr_id_exe),
    .ctrl_alu_op_id_exe_i(ctrl_alu_op_id_exe),
    .ctrl_alu_a_src_id_exe_i(ctrl_alu_a_src_id_exe),
    .ctrl_alu_b_src_id_exe_i(ctrl_alu_b_src_id_exe),
    .funct3_id_exe_i(funct3_id_exe),
    .funct7_5_id_exe_i(funct7_5_id_exe),
    // A load's EX/MEM result is its address, not its data: never forward it
    .fwd_write_reg_mem_i(valid_exe_mem && ctrl_write_reg_exe_mem && !ctrl_mem_read_exe_mem),
    .fwd_rd_mem_i(write_reg_exe_mem),
    .fwd_data_mem_i(alu_result_exe_mem),
    // MEM/WB: ALU results only (load data reaches EX through the register file)
    .fwd_write_reg_wb_i(ctrl_write_reg_wb_id && !ctrl_mem_read_mem_wb),
    .fwd_rd_wb_i(write_reg_wb_id),
    .fwd_data_wb_i(reg_out_mem_wb),
    .resolve_valid_o(resolve_valid_o),
    .resolve_taken_o(resolve_taken_o),
    .resolve_target_o(resolve_target_o),
    .valid_exe_mem_o(valid_exe_mem),
    .PC_exe_mem_o(PC_exe_mem),
    .next_PC_exe_mem_o(next_PC_exe_mem),
    .instr_exe_mem_o(instr_exe_mem),
    .alu_result_exe_mem_o(alu_result_exe_mem),
    .rs1_exe_mem_o(rs1_exe_mem),
    .rs2_exe_mem_o(rs2_exe_mem),
    .write_reg_exe_mem_o(write_reg_exe_mem),
    .ctrl_write_reg_exe_mem_o(ctrl_write_reg_exe_mem),
    .ctrl_mem_read_exe_mem_o(ctrl_mem_read_exe_mem),
    .ctrl_mem_write_exe_mem_o(ctrl_mem_write_exe_mem),
    .funct3_exe_mem_o(funct3_exe_mem)
);

// ------------------------------------------------------------------- MEM
/* verilator lint_off UNUSEDSIGNAL */
logic        misaligned_mem;   // observed by the formal checkers
/* verilator lint_on UNUSEDSIGNAL */

mem_access u_mem_access(
    .clk(clk),
    .rst(rst),
    .valid_exe_mem_i(valid_exe_mem),
    .PC_exe_mem_i(PC_exe_mem),
    .next_PC_exe_mem_i(next_PC_exe_mem),
    .instr_exe_mem_i(instr_exe_mem),
    .alu_out_exe_mem_i(alu_result_exe_mem),
    .rs1_exe_mem_i(rs1_exe_mem),
    .w_data_exe_mem_i(rs2_exe_mem),
    .write_reg_exe_mem_i(write_reg_exe_mem),
    .ctrl_write_reg_exe_mem_i(ctrl_write_reg_exe_mem),
    .ctrl_mem_read_exe_mem_i(ctrl_mem_read_exe_mem),
    .ctrl_mem_write_exe_mem_i(ctrl_mem_write_exe_mem),
    .funct3_exe_mem_i(funct3_exe_mem),
    .dmem_addr_o(dmem_addr_o),
    .dmem_re_o(dmem_re_o),
    .dmem_we_o(dmem_we_o),
    .dmem_be_o(dmem_be_o),
    .dmem_wdata_o(dmem_wdata_o),
    .misaligned_o(misaligned_mem),
    .valid_mem_wb_o(valid_mem_wb),
    .PC_mem_wb_o(PC_mem_wb),
    .next_PC_mem_wb_o(next_PC_mem_wb),
    .instr_mem_wb_o(instr_mem_wb),
    .reg_out_mem_wb_o(reg_out_mem_wb),
    .write_reg_mem_wb_o(write_reg_mem_wb),
    .ctrl_write_reg_mem_wb_o(ctrl_write_reg_mem_wb),
    .ctrl_mem_read_mem_wb_o(ctrl_mem_read_mem_wb),
    .funct3_mem_wb_o(funct3_mem_wb),
    .mem_wmask_mem_wb_o(mem_wmask_mem_wb),
    .mem_wdata_mem_wb_o(mem_wdata_mem_wb),
    .rs1_mem_wb_o(rs1_mem_wb),
    .rs2_mem_wb_o(rs2_mem_wb)
);

// ------------------------------------------------------------------- WB
write_back u_write_back(
    .valid_mem_wb_i(valid_mem_wb),
    .r_data_mem_wb_i(dmem_rdata_i),
    .reg_out_mem_wb_i(reg_out_mem_wb),
    .write_reg_mem_wb_i(write_reg_mem_wb),
    .ctrl_write_reg_mem_wb_i(ctrl_write_reg_mem_wb),
    .ctrl_mem_read_mem_wb_i(ctrl_mem_read_mem_wb),
    .funct3_mem_wb_i(funct3_mem_wb),
    .write_data_wb_id_o(write_data_wb_id),
    .write_reg_wb_id_o(write_reg_wb_id),
    .ctrl_write_reg_wb_id_o(ctrl_write_reg_wb_id)
);

// ------------------------------------------------- retirement trace (rvfi-like)
assign rvfi_valid_o     = valid_mem_wb;
assign rvfi_pc_rdata_o  = PC_mem_wb;
assign rvfi_pc_wdata_o  = next_PC_mem_wb;
assign rvfi_insn_o      = instr_mem_wb;
assign rvfi_rs1_rdata_o = rs1_mem_wb;
assign rvfi_rs2_rdata_o = rs2_mem_wb;
assign rvfi_rd_we_o     = ctrl_write_reg_wb_id;
assign rvfi_rd_addr_o   = write_reg_wb_id;
assign rvfi_rd_wdata_o  = write_data_wb_id;
assign rvfi_mem_read_o  = ctrl_mem_read_mem_wb;
assign rvfi_mem_addr_o  = reg_out_mem_wb;
assign rvfi_mem_wmask_o = mem_wmask_mem_wb;
assign rvfi_mem_wdata_o = mem_wdata_mem_wb;
assign rvfi_mem_rdata_o = dmem_rdata_i;

endmodule
