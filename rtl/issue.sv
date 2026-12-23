`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: issue   (backend)
//
// Takes the fetch packet at the head of the fetch queue, decodes it, reads
// the register file and registers the ID/EX pipeline stage.  The packet is
// accepted (ready_o) unless it must wait for an operand.
//
// Operands come from forwarding in execute (ALU results from EX/MEM and
// MEM/WB registers) or from the register file, whose write-through returns
// the value being written back this cycle.  Load data is *not* forwarded
// (it arrives late in WB, straight from the RAM), so an instruction waits
// here while a load it depends on is in EX or MEM:
//   load in EX  -> 2 stall cycles,  load in MEM -> 1 stall cycle.
// Nothing older than an issued instruction can redirect it (the frontend
// does not speculate), so there is no flush.  A stall or an empty queue
// issues a bubble (valid = 0, no side effects) into EX.
//////////////////////////////////////////////////////////////////////////////////
`include "opcodes.vh"
`include "ctrl.vh"

module issue(
    input  logic        clk,
    input  logic        rst,
    // fetch packet (head of the fetch queue)
    input  logic        fq_valid_i,
    input  logic [31:0] instr_if_id_i,
    input  logic [31:0] PC_if_id_i,
    output logic        ready_o,                  // packet accepted this cycle
    // load in MEM (EX/MEM register)
    input  logic        load_mem_i,               // valid load that writes a register
    input  logic [4:0]  load_mem_rd_i,
    input  logic [4:0]  write_reg_wb_id_i,        // from wb
    input  logic [31:0] write_data_wb_id_i,       // from wb
    input  logic        write_reg_enable_wb_id_i, // from wb
    output logic        stall_o,                  // waiting for load data
    // ID/EX pipeline register
    output logic        valid_id_exe_o,
    output logic [31:0] PC_id_exe_o,
    output logic [31:0] instr_id_exe_o,
    output logic [31:0] rs1_id_exe_o,
    output logic [31:0] rs2_id_exe_o,
    output logic [4:0]  rs1_addr_id_exe_o,
    output logic [4:0]  rs2_addr_id_exe_o,
    output logic [31:0] imm_id_exe_o,
    output logic [4:0]  write_reg_id_exe_o,
    output logic        ctrl_write_reg_id_exe_o,
    output logic        ctrl_mem_read_id_exe_o,
    output logic        ctrl_mem_write_id_exe_o,
    output logic        ctrl_branch_id_exe_o,
    output logic        ctrl_jal_id_exe_o,
    output logic        ctrl_jalr_id_exe_o,
    output logic [1:0]  ctrl_alu_op_id_exe_o,
    output logic [1:0]  ctrl_alu_a_src_id_exe_o,
    output logic [1:0]  ctrl_alu_b_src_id_exe_o,
    output logic [2:0]  funct3_id_exe_o,
    output logic        funct7_5_id_exe_o
);

// Instruction fields
logic [6:0] opcode;
logic [4:0] rs1;
logic [4:0] rs2;
logic [4:0] rd;
logic [2:0] funct3;

assign opcode = instr_if_id_i[6:0];
assign rs1    = instr_if_id_i[19:15];
assign rs2    = instr_if_id_i[24:20];
assign rd     = instr_if_id_i[11:7];
assign funct3 = instr_if_id_i[14:12];

// Control
logic       reg_write, mem_read, mem_write, branch, jal, jalr;
logic [1:0] alu_op, alu_a_src, alu_b_src;
logic       rs1_used, rs2_used;
/* verilator lint_off UNUSEDSIGNAL */
logic       illegal;   // executes as a NOP; observable by checkers
/* verilator lint_on UNUSEDSIGNAL */

control_unit u_control_unit(
    .instr_i(instr_if_id_i),
    .reg_write_o(reg_write),
    .mem_read_o(mem_read),
    .mem_write_o(mem_write),
    .branch_o(branch),
    .jal_o(jal),
    .jalr_o(jalr),
    .alu_op_o(alu_op),
    .alu_a_src_o(alu_a_src),
    .alu_b_src_o(alu_b_src),
    .rs1_used_o(rs1_used),
    .rs2_used_o(rs2_used),
    .illegal_o(illegal)
);

// Register file (unused source ports read x0 so they never look like a hazard)
logic [4:0]  read_reg1, read_reg2;
logic [31:0] read_data1, read_data2;

assign read_reg1 = rs1_used ? rs1 : 5'd0;
assign read_reg2 = rs2_used ? rs2 : 5'd0;

reg_file u_reg_file (
    .clk(clk),
    .read_reg1_i(read_reg1),
    .read_reg2_i(read_reg2),
    .write_reg_i(write_reg_wb_id_i),
    .write_data_i(write_data_wb_id_i),
    .write_reg_enable_i(write_reg_enable_wb_id_i),
    .read_data1_o(read_data1),
    .read_data2_o(read_data2)
);

// Immediate generation
logic [31:0] Next_imm;

always@(*)
begin
    case (opcode)
        // I
        `JALR,
        `MATHI,
        `LOAD:
            Next_imm = {{20{instr_if_id_i[31]}}, instr_if_id_i[31:20]};
        // B
        `BRANCH:
            Next_imm = {{19{instr_if_id_i[31]}}, instr_if_id_i[31], instr_if_id_i[7],
                        instr_if_id_i[30:25], instr_if_id_i[11:8], 1'b0};
        // S
        `STORE:
            Next_imm = {{20{instr_if_id_i[31]}}, instr_if_id_i[31:25], instr_if_id_i[11:7]};
        // J
        `JAL:
            Next_imm = {{11{instr_if_id_i[31]}}, instr_if_id_i[31], instr_if_id_i[19:12],
                        instr_if_id_i[20], instr_if_id_i[30:21], 1'b0};
        // U
        `LUI,
        `AUIPC:
            Next_imm = {instr_if_id_i[31:12], 12'h000};
        // R and everything else
        default:
            Next_imm = 32'h0;
    endcase
end

// Load-use hazard: a load in EX or MEM writes a register read here
logic load_use;
logic load_use_ex;
logic load_use_mem;

assign load_use_ex  = valid_id_exe_o && ctrl_mem_read_id_exe_o && (write_reg_id_exe_o != 5'd0) &&
                      ((rs1_used && rs1 == write_reg_id_exe_o) ||
                       (rs2_used && rs2 == write_reg_id_exe_o));
assign load_use_mem = load_mem_i && (load_mem_rd_i != 5'd0) &&
                      ((rs1_used && rs1 == load_mem_rd_i) ||
                       (rs2_used && rs2 == load_mem_rd_i));
assign load_use     = load_use_ex || load_use_mem;

assign stall_o = fq_valid_i && load_use;
assign ready_o = !rst && !load_use;

logic bubble;
assign bubble = rst || !fq_valid_i || load_use;

always@(posedge clk)
begin
    // datapath fields: load every cycle (don't-care when valid = 0)
    PC_id_exe_o        <= PC_if_id_i;
    instr_id_exe_o     <= instr_if_id_i;
    rs1_id_exe_o       <= read_data1;
    rs2_id_exe_o       <= read_data2;
    rs1_addr_id_exe_o  <= read_reg1;
    rs2_addr_id_exe_o  <= read_reg2;
    imm_id_exe_o       <= Next_imm;
    write_reg_id_exe_o <= rd;
    ctrl_alu_op_id_exe_o    <= alu_op;
    ctrl_alu_a_src_id_exe_o <= alu_a_src;
    ctrl_alu_b_src_id_exe_o <= alu_b_src;
    funct3_id_exe_o    <= funct3;
    funct7_5_id_exe_o  <= instr_if_id_i[30];
    // control: cleared for a bubble so it cannot change architectural state
    if (bubble)
    begin
        valid_id_exe_o          <= 1'b0;
        ctrl_write_reg_id_exe_o <= 1'b0;
        ctrl_mem_read_id_exe_o  <= 1'b0;
        ctrl_mem_write_id_exe_o <= 1'b0;
        ctrl_branch_id_exe_o    <= 1'b0;
        ctrl_jal_id_exe_o       <= 1'b0;
        ctrl_jalr_id_exe_o      <= 1'b0;
    end
    else
    begin
        valid_id_exe_o          <= 1'b1;
        ctrl_write_reg_id_exe_o <= reg_write && (rd != 5'd0);  // x0 writes are dropped here
        ctrl_mem_read_id_exe_o  <= mem_read;
        ctrl_mem_write_id_exe_o <= mem_write;
        ctrl_branch_id_exe_o    <= branch;
        ctrl_jal_id_exe_o       <= jal;
        ctrl_jalr_id_exe_o      <= jalr;
    end
end

endmodule
