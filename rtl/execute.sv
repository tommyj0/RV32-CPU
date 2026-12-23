`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: execute   (backend)
//
// * Forwarding: rs1/rs2 take the newest value from EX/MEM, then MEM/WB, then
//   the register file value captured in issue.  Only ALU results are
//   forwarded, from pipeline registers; load data reaches a consumer through
//   the register file (issue waits for it).
// * ALU with operand selects (rs1 | pc | 0) and (rs2 | imm | 4), which covers
//   LUI, AUIPC and the JAL/JALR link value (pc + 4).
// * Branch unit: for a branch or JALR, resolve_* tells the frontend (which
//   has stopped fetching) whether it is taken and its target; the frontend
//   knows the fall-through pc.  Taken and target are separate so the
//   compare and the target adder stay in parallel.  JAL needs no resolve:
//   the frontend computes its target itself.
//////////////////////////////////////////////////////////////////////////////////
`include "ctrl.vh"

module execute(
    input  logic        clk,
    input  logic        rst,
    // ID/EX
    input  logic        valid_id_exe_i,
    input  logic [31:0] PC_id_exe_i,
    input  logic [31:0] instr_id_exe_i,
    input  logic [31:0] rs1_id_exe_i,
    input  logic [31:0] rs2_id_exe_i,
    input  logic [4:0]  rs1_addr_id_exe_i,
    input  logic [4:0]  rs2_addr_id_exe_i,
    input  logic [31:0] imm_id_exe_i,
    input  logic [4:0]  write_reg_id_exe_i,
    input  logic        ctrl_write_reg_id_exe_i,
    input  logic        ctrl_mem_read_id_exe_i,
    input  logic        ctrl_mem_write_id_exe_i,
    input  logic        ctrl_branch_id_exe_i,
    input  logic        ctrl_jal_id_exe_i,
    input  logic        ctrl_jalr_id_exe_i,
    input  logic [1:0]  ctrl_alu_op_id_exe_i,
    input  logic [1:0]  ctrl_alu_a_src_id_exe_i,
    input  logic [1:0]  ctrl_alu_b_src_id_exe_i,
    input  logic [2:0]  funct3_id_exe_i,
    input  logic        funct7_5_id_exe_i,
    // forwarding sources
    input  logic        fwd_write_reg_mem_i,   // EX/MEM
    input  logic [4:0]  fwd_rd_mem_i,
    input  logic [31:0] fwd_data_mem_i,
    input  logic        fwd_write_reg_wb_i,    // MEM/WB (final writeback value)
    input  logic [4:0]  fwd_rd_wb_i,
    input  logic [31:0] fwd_data_wb_i,
    // control flow: outcome of a branch / JALR
    output logic        resolve_valid_o,
    output logic        resolve_taken_o,
    output logic [31:0] resolve_target_o,
    // EX/MEM pipeline register
    output logic        valid_exe_mem_o,
    output logic [31:0] PC_exe_mem_o,
    output logic [31:0] next_PC_exe_mem_o,
    output logic [31:0] instr_exe_mem_o,
    output logic [31:0] alu_result_exe_mem_o,
    output logic [31:0] rs1_exe_mem_o,         // trace only (forwarded rs1)
    output logic [31:0] rs2_exe_mem_o,         // store data (forwarded)
    output logic [4:0]  write_reg_exe_mem_o,
    output logic        ctrl_write_reg_exe_mem_o,
    output logic        ctrl_mem_read_exe_mem_o,
    output logic        ctrl_mem_write_exe_mem_o,
    output logic [2:0]  funct3_exe_mem_o
);

// ---------------------------------------------------------------- forwarding
logic [31:0] rs1_val;
logic [31:0] rs2_val;

always@(*)
begin
    if (fwd_write_reg_mem_i && fwd_rd_mem_i != 5'd0 && fwd_rd_mem_i == rs1_addr_id_exe_i)
        rs1_val = fwd_data_mem_i;
    else if (fwd_write_reg_wb_i && fwd_rd_wb_i != 5'd0 && fwd_rd_wb_i == rs1_addr_id_exe_i)
        rs1_val = fwd_data_wb_i;
    else
        rs1_val = rs1_id_exe_i;

    if (fwd_write_reg_mem_i && fwd_rd_mem_i != 5'd0 && fwd_rd_mem_i == rs2_addr_id_exe_i)
        rs2_val = fwd_data_mem_i;
    else if (fwd_write_reg_wb_i && fwd_rd_wb_i != 5'd0 && fwd_rd_wb_i == rs2_addr_id_exe_i)
        rs2_val = fwd_data_wb_i;
    else
        rs2_val = rs2_id_exe_i;
end

// ---------------------------------------------------------------------- ALU
logic [31:0] alu_in1;
logic [31:0] alu_in2;
logic [3:0]  alu_ctrl;
logic [31:0] Next_alu_result;

always@(*)
begin
    case (ctrl_alu_a_src_id_exe_i)
        `SRC_A_PC:   alu_in1 = PC_id_exe_i;
        `SRC_A_ZERO: alu_in1 = 32'h0;
        default:     alu_in1 = rs1_val;
    endcase
    case (ctrl_alu_b_src_id_exe_i)
        `SRC_B_RS2:  alu_in2 = rs2_val;
        `SRC_B_FOUR: alu_in2 = 32'd4;
        default:     alu_in2 = imm_id_exe_i;
    endcase
end

alu_control u_alu_control (
   .funct3_i(funct3_id_exe_i),
   .funct7_5_i(funct7_5_id_exe_i),
   .ctrl_alu_op_i(ctrl_alu_op_id_exe_i),
   .alu_ctrl_o(alu_ctrl)
);

alu u_alu(
    .in1_i(alu_in1),
    .in2_i(alu_in2),
    .alu_op_i(alu_ctrl),
    .zero_o(),
    .alu_result_o(Next_alu_result),
    .overflow_o()
);

// -------------------------------------------------------------- branch unit
logic        branch_taken;
logic [31:0] target_base;
logic [31:0] target_sum;
logic [31:0] target;
logic [31:0] PC_plus4;

always@(*)
begin
    case (funct3_id_exe_i)
        `F3_BEQ:  branch_taken = (rs1_val == rs2_val);
        `F3_BNE:  branch_taken = (rs1_val != rs2_val);
        `F3_BLT:  branch_taken = ($signed(rs1_val) <  $signed(rs2_val));
        `F3_BGE:  branch_taken = ($signed(rs1_val) >= $signed(rs2_val));
        `F3_BLTU: branch_taken = (rs1_val <  rs2_val);
        `F3_BGEU: branch_taken = (rs1_val >= rs2_val);
        default:  branch_taken = 1'b0;
    endcase
end

assign target_base = ctrl_jalr_id_exe_i ? rs1_val : PC_id_exe_i;
assign target_sum  = target_base + imm_id_exe_i;
assign target      = {target_sum[31:1], target_sum[0] & ~ctrl_jalr_id_exe_i}; // JALR clears bit 0
assign PC_plus4    = PC_id_exe_i + 32'd4;

logic taken;
logic [31:0] next_pc;
assign taken   = ctrl_jal_id_exe_i || ctrl_jalr_id_exe_i || (ctrl_branch_id_exe_i && branch_taken);
assign next_pc = taken ? target : PC_plus4;

assign resolve_valid_o  = valid_id_exe_i && (ctrl_branch_id_exe_i || ctrl_jalr_id_exe_i);
assign resolve_taken_o  = taken;
assign resolve_target_o = target;

// ------------------------------------------------------------ EX/MEM register
always@(posedge clk)
begin
    PC_exe_mem_o         <= PC_id_exe_i;
    next_PC_exe_mem_o    <= next_pc;
    instr_exe_mem_o      <= instr_id_exe_i;
    alu_result_exe_mem_o <= Next_alu_result;
    rs1_exe_mem_o        <= rs1_val;
    rs2_exe_mem_o        <= rs2_val;
    write_reg_exe_mem_o  <= write_reg_id_exe_i;
    funct3_exe_mem_o     <= funct3_id_exe_i;
    if (rst)
    begin
        valid_exe_mem_o          <= 1'b0;
        ctrl_write_reg_exe_mem_o <= 1'b0;
        ctrl_mem_read_exe_mem_o  <= 1'b0;
        ctrl_mem_write_exe_mem_o <= 1'b0;
    end
    else
    begin
        valid_exe_mem_o          <= valid_id_exe_i;
        ctrl_write_reg_exe_mem_o <= ctrl_write_reg_id_exe_i;
        ctrl_mem_read_exe_mem_o  <= ctrl_mem_read_id_exe_i;
        ctrl_mem_write_exe_mem_o <= ctrl_mem_write_id_exe_i;
    end
end

endmodule
