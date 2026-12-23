`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: control_unit
// Main decoder: opcode/funct3 -> datapath controls.
// Unsupported encodings (illegal, ECALL/EBREAK/CSR, FENCE) decode to a NOP;
// illegal_o flags encodings that are not valid RV32I.
//////////////////////////////////////////////////////////////////////////////////
`include "opcodes.vh"
`include "alu_ops.vh"
`include "ctrl.vh"

module control_unit(
    input  logic [31:0] instr_i,
    output logic        reg_write_o,  // writes rd
    output logic        mem_read_o,   // load
    output logic        mem_write_o,  // store
    output logic        branch_o,     // conditional branch
    output logic        jal_o,
    output logic        jalr_o,
    output logic [1:0]  alu_op_o,     // format, decoded further by alu_control
    output logic [1:0]  alu_a_src_o,
    output logic [1:0]  alu_b_src_o,
    output logic        rs1_used_o,
    output logic        rs2_used_o,
    output logic        illegal_o
);

logic [6:0] opcode;
logic [2:0] funct3;
logic [6:0] funct7;

assign opcode = instr_i[6:0];
assign funct3 = instr_i[14:12];
assign funct7 = instr_i[31:25];

always@(*)
begin
    reg_write_o = 1'b0;
    mem_read_o  = 1'b0;
    mem_write_o = 1'b0;
    branch_o    = 1'b0;
    jal_o       = 1'b0;
    jalr_o      = 1'b0;
    alu_op_o    = `ALU_OP_MEM;  // ADD
    alu_a_src_o = `SRC_A_RS1;
    alu_b_src_o = `SRC_B_IMM;
    rs1_used_o  = 1'b0;
    rs2_used_o  = 1'b0;
    illegal_o   = 1'b0;
    case (opcode)
        `LOAD:
        begin
            if (funct3 == 3'b011 || funct3[2:1] == 2'b11)
                illegal_o = 1'b1;
            else begin
                mem_read_o  = 1'b1;
                reg_write_o = 1'b1;
                rs1_used_o  = 1'b1;
            end
        end
        `STORE:
        begin
            if (funct3[2] || funct3[1:0] == 2'b11)
                illegal_o = 1'b1;
            else begin
                mem_write_o = 1'b1;
                rs1_used_o  = 1'b1;
                rs2_used_o  = 1'b1;
            end
        end
        `MATHI:
        begin
            // shifts: funct7 must be 0000000 (SLLI/SRLI) or 0100000 (SRAI)
            if ((funct3 == 3'b001 && funct7 != 7'b0000000) ||
                (funct3 == 3'b101 && funct7 != 7'b0000000 && funct7 != 7'b0100000))
                illegal_o = 1'b1;
            else begin
                alu_op_o    = `ALU_OP_MATHI;
                reg_write_o = 1'b1;
                rs1_used_o  = 1'b1;
            end
        end
        `MATHR:
        begin
            // funct7 must be 0000000, or 0100000 for SUB/SRA
            if (!(funct7 == 7'b0000000 ||
                  (funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101))))
                illegal_o = 1'b1;
            else begin
                alu_op_o    = `ALU_OP_MATH;
                alu_b_src_o = `SRC_B_RS2;
                reg_write_o = 1'b1;
                rs1_used_o  = 1'b1;
                rs2_used_o  = 1'b1;
            end
        end
        `LUI:
        begin
            alu_a_src_o = `SRC_A_ZERO;
            reg_write_o = 1'b1;
        end
        `AUIPC:
        begin
            alu_a_src_o = `SRC_A_PC;
            reg_write_o = 1'b1;
        end
        `JAL:
        begin
            jal_o       = 1'b1;
            alu_a_src_o = `SRC_A_PC;    // rd = pc + 4
            alu_b_src_o = `SRC_B_FOUR;
            reg_write_o = 1'b1;
        end
        `JALR:
        begin
            if (funct3 != 3'b000)
                illegal_o = 1'b1;
            else begin
                jalr_o      = 1'b1;
                alu_a_src_o = `SRC_A_PC;    // rd = pc + 4
                alu_b_src_o = `SRC_B_FOUR;
                reg_write_o = 1'b1;
                rs1_used_o  = 1'b1;
            end
        end
        `BRANCH:
        begin
            if (funct3[2:1] == 2'b01)
                illegal_o = 1'b1;
            else begin
                branch_o   = 1'b1;
                rs1_used_o = 1'b1;
                rs2_used_o = 1'b1;
            end
        end
        `FENCE,
        `CSR:
            ; // single hart, no caches, no CSRs: executes as a NOP
        default:
            illegal_o = 1'b1; // includes 16-bit encodings (instr[1:0] != 11)
    endcase
end
endmodule
