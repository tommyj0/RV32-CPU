`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: fetch   (frontend)
//
// Fetches instructions in program order and pushes {pc, instr} packets into
// the fetch queue.  There is no branch prediction and nothing is fetched
// speculatively:
//   * JAL:          the target is exact (pc + imm), so fetch redirects itself.
//   * Bxx / JALR:   fetch stops after pushing it and waits for the backend
//                   to resolve it: taken -> resolve_target_i, not taken ->
//                   the next sequential pc, which fetch holds in pc_q.
// The backend therefore never has to flush anything.
//
// Timing: the ROM address only depends on registers (pc_q, redirect_q,
// the queue's registered full flag) and one adder.  Every input from the
// backend and every decision taken on the fetched word is registered first.
//
// The ROM has a registered read: the word for imem_addr_o arrives on
// imem_rdata_i next cycle, when pc_q holds that address (stage F2).
//////////////////////////////////////////////////////////////////////////////////
`include "opcodes.vh"

module fetch
(
    input  logic        clk,
    input  logic        rst,
    // instruction memory
    output logic [31:0] imem_addr_o,
    input  logic [31:0] imem_rdata_i,
    // fetch queue
    input  logic        fq_full_i,       // registered: queue cannot take a push
    output logic        push_o,
    output logic [31:0] push_pc_o,
    output logic [31:0] push_instr_o,
    // backend: outcome of the branch / JALR fetch is waiting for
    input  logic        resolve_valid_i,
    input  logic        resolve_taken_i,
    input  logic [31:0] resolve_target_i
);

logic        f2_valid_q;     // imem_rdata_i is the instruction at pc_q
logic [31:0] pc_q;
logic        wait_q;         // stopped after a branch/JALR, waiting for resolve
logic        redirect_q;     // fetch redirect_pc this cycle
logic        redirect_taken_q;
logic [31:0] redirect_target_q;
logic [31:0] redirect_pc;    // taken: target, otherwise pc_q (= branch pc + 4)

assign redirect_pc = redirect_taken_q ? redirect_target_q : pc_q;

// --------------------------------------------------------------- predecode
logic [6:0]  opcode;
logic [2:0]  funct3;
logic        is_jal;
logic        is_resolve;     // the backend resolves its successor
logic [31:0] jal_imm;

assign opcode  = imem_rdata_i[6:0];
assign funct3  = imem_rdata_i[14:12];
assign is_jal  = (opcode == `JAL);
// Same legality as control_unit: an illegal encoding is a NOP, and the
// backend only resolves what it executes as a branch or JALR.
assign is_resolve = (opcode == `BRANCH && funct3[2:1] != 2'b01) ||
                    (opcode == `JALR   && funct3 == 3'b000);
assign jal_imm = {{11{imem_rdata_i[31]}}, imem_rdata_i[31], imem_rdata_i[19:12],
                  imem_rdata_i[20], imem_rdata_i[30:21], 1'b0};

// --------------------------------------------------------------- push
assign push_o       = f2_valid_q && !fq_full_i;
assign push_pc_o    = pc_q;
assign push_instr_o = imem_rdata_i;

// --------------------------------------------------------------- next address
// Only registers feed this: the word on imem_rdata_i decides whether the
// next fetch is *used* (f2_valid), not where it is fetched from.
logic [31:0] Next_addr;

always@(*)
begin
    if (rst)
        Next_addr = 32'h0;
    else if (redirect_q)
        Next_addr = redirect_pc;
    else if (wait_q || fq_full_i)
        Next_addr = pc_q;               // hold (waiting) / re-read the word not pushed
    else
        Next_addr = pc_q + 32'd4;
end

assign imem_addr_o = Next_addr;

// --------------------------------------------------------------- state
always@(posedge clk)
begin
    pc_q <= Next_addr;
    if (rst)
    begin
        f2_valid_q <= 1'b1;             // address 0 is being read during reset
        wait_q     <= 1'b0;
        redirect_q <= 1'b0;
    end
    else if (redirect_q)
    begin
        f2_valid_q <= 1'b1;
        redirect_q <= 1'b0;
    end
    else if (wait_q)
    begin
        if (resolve_valid_i)
        begin
            wait_q            <= 1'b0;
            redirect_q        <= 1'b1;
            redirect_taken_q  <= resolve_taken_i;
            redirect_target_q <= resolve_target_i;
        end
    end
    else if (push_o)
    begin
        if (is_jal)
        begin
            f2_valid_q        <= 1'b0;  // drop the sequential fetch
            redirect_q        <= 1'b1;
            redirect_taken_q  <= 1'b1;
            redirect_target_q <= pc_q + jal_imm;
        end
        else if (is_resolve)
        begin
            f2_valid_q <= 1'b0;         // pc_q becomes pc + 4 and is held
            wait_q     <= 1'b1;
        end
    end
end

endmodule
