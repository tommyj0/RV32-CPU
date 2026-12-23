`timescale 1ns / 1ps
////////////////////////////////////////////////////////////////////////////////
//
// MODULE: cpu
//
// In-order RV32I core split into a decoupled frontend and backend:
//
//   FRONTEND                                   BACKEND
//   fetch -> fetch_queue  ==== fq_* ====>      issue | EX | MEM | WB
//     ^                                                 |
//     +------------------ resolve_* <-------------------+
//
//  fq_*       fetch packets {pc, instr} with valid/ready
//  resolve_*  outcome {taken, target} of a branch or JALR (the frontend stops
//             fetching after one; there is no prediction and nothing is flushed)
//
// The rvfi_* signals describe each retiring instruction.  They are not
// ports: the simulation testbench and the formal checkers observe them
// hierarchically, and synthesis removes them.
//
////////////////////////////////////////////////////////////////////////////////

module cpu(
    input  logic        clk,
    input  logic        rst,
    // instruction memory
    output logic [31:0] imem_addr_o,
    input  logic [31:0] imem_rdata_i,
    // data memory
    output logic [31:0] dmem_addr_o,
    output logic        dmem_re_o,
    output logic        dmem_we_o,
    output logic [3:0]  dmem_be_o,
    output logic [31:0] dmem_wdata_o,
    input  logic [31:0] dmem_rdata_i    // data for the previous cycle's request
);

logic        fq_valid;
logic [31:0] fq_pc;
logic [31:0] fq_instr;
logic        fq_ready;
logic        resolve_valid;
logic        resolve_taken;
logic [31:0] resolve_target;

/* verilator lint_off UNUSEDSIGNAL */
logic        rvfi_valid;
logic [31:0] rvfi_pc_rdata;
logic [31:0] rvfi_pc_wdata;
logic [31:0] rvfi_insn;
logic [31:0] rvfi_rs1_rdata;   // operand values the instruction used
logic [31:0] rvfi_rs2_rdata;
logic        rvfi_rd_we;
logic [4:0]  rvfi_rd_addr;
logic [31:0] rvfi_rd_wdata;
logic        rvfi_mem_read;
logic [31:0] rvfi_mem_addr;
logic [3:0]  rvfi_mem_wmask;
logic [31:0] rvfi_mem_wdata;
logic [31:0] rvfi_mem_rdata;
/* verilator lint_on UNUSEDSIGNAL */

frontend u_frontend(
    .clk(clk),
    .rst(rst),
    .imem_addr_o(imem_addr_o),
    .imem_rdata_i(imem_rdata_i),
    .fq_valid_o(fq_valid),
    .fq_pc_o(fq_pc),
    .fq_instr_o(fq_instr),
    .fq_ready_i(fq_ready),
    .resolve_valid_i(resolve_valid),
    .resolve_taken_i(resolve_taken),
    .resolve_target_i(resolve_target)
);

backend u_backend(
    .clk(clk),
    .rst(rst),
    .fq_valid_i(fq_valid),
    .fq_pc_i(fq_pc),
    .fq_instr_i(fq_instr),
    .fq_ready_o(fq_ready),
    .resolve_valid_o(resolve_valid),
    .resolve_taken_o(resolve_taken),
    .resolve_target_o(resolve_target),
    .dmem_addr_o(dmem_addr_o),
    .dmem_re_o(dmem_re_o),
    .dmem_we_o(dmem_we_o),
    .dmem_be_o(dmem_be_o),
    .dmem_wdata_o(dmem_wdata_o),
    .dmem_rdata_i(dmem_rdata_i),
    .rvfi_valid_o(rvfi_valid),
    .rvfi_pc_rdata_o(rvfi_pc_rdata),
    .rvfi_pc_wdata_o(rvfi_pc_wdata),
    .rvfi_insn_o(rvfi_insn),
    .rvfi_rs1_rdata_o(rvfi_rs1_rdata),
    .rvfi_rs2_rdata_o(rvfi_rs2_rdata),
    .rvfi_rd_we_o(rvfi_rd_we),
    .rvfi_rd_addr_o(rvfi_rd_addr),
    .rvfi_rd_wdata_o(rvfi_rd_wdata),
    .rvfi_mem_read_o(rvfi_mem_read),
    .rvfi_mem_addr_o(rvfi_mem_addr),
    .rvfi_mem_wmask_o(rvfi_mem_wmask),
    .rvfi_mem_wdata_o(rvfi_mem_wdata),
    .rvfi_mem_rdata_o(rvfi_mem_rdata)
);

endmodule
