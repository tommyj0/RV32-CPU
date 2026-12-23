`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: frontend
//
//   fetch (PC, ROM, predecode, JAL redirect, stop at Bxx/JALR) -> fetch_queue
//
// Interface to the backend:
//   fq_*        fetch packets {pc, instr}, valid/ready
//   resolve_*   outcome of a branch or JALR {taken, target}, from EX
//////////////////////////////////////////////////////////////////////////////////

module frontend(
    input  logic        clk,
    input  logic        rst,
    // instruction memory
    output logic [31:0] imem_addr_o,
    input  logic [31:0] imem_rdata_i,
    // fetch packets to the backend
    output logic        fq_valid_o,
    output logic [31:0] fq_pc_o,
    output logic [31:0] fq_instr_o,
    input  logic        fq_ready_i,
    // control-flow resolution from the backend
    input  logic        resolve_valid_i,
    input  logic        resolve_taken_i,
    input  logic [31:0] resolve_target_i
);

logic        fq_full;
logic        push;
logic [31:0] push_pc;
logic [31:0] push_instr;

fetch u_fetch(
    .clk(clk),
    .rst(rst),
    .imem_addr_o(imem_addr_o),
    .imem_rdata_i(imem_rdata_i),
    .fq_full_i(fq_full),
    .push_o(push),
    .push_pc_o(push_pc),
    .push_instr_o(push_instr),
    .resolve_valid_i(resolve_valid_i),
    .resolve_taken_i(resolve_taken_i),
    .resolve_target_i(resolve_target_i)
);

fetch_queue #(.DEPTH(4)) u_fetch_queue(
    .clk(clk),
    .rst(rst),
    .push_i(push),
    .push_pc_i(push_pc),
    .push_instr_i(push_instr),
    .full_o(fq_full),
    .valid_o(fq_valid_o),
    .pc_o(fq_pc_o),
    .instr_o(fq_instr_o),
    .ready_i(fq_ready_i)
);

endmodule
