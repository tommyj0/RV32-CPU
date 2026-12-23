`timescale 1ns / 1ps

`include "alu_ops.vh"

// Self-checking ALU testbench.
//  1. Drives each ALU op directly and compares against a reference model.
//  2. Drives alu_control -> alu with R-type / I-type encodings (alu_op,
//     funct3, funct7[5]) and checks the RISC-V instruction semantics.
module alu_tb();

logic [31:0] in1, in2;
logic [3:0]  alu_sel;
logic        zero;
logic [31:0] alu_result;
logic        overflow;

// decode path
logic [1:0]  ctrl_alu_op;
logic [2:0]  funct3;
logic        funct7_5;
logic [3:0]  dec_alu_sel;
logic [31:0] dec_result;

integer errors = 0;
integer checks = 0;

alu alu_inst(
    .in1_i(in1), .in2_i(in2), .alu_op_i(alu_sel),
    .zero_o(zero), .alu_result_o(alu_result), .overflow_o(overflow)
);

alu_control alu_control_inst(
    .funct3_i(funct3), .funct7_5_i(funct7_5),
    .ctrl_alu_op_i(ctrl_alu_op), .alu_ctrl_o(dec_alu_sel)
);

alu alu_dec_inst(
    .in1_i(in1), .in2_i(in2), .alu_op_i(dec_alu_sel),
    .zero_o(), .alu_result_o(dec_result), .overflow_o()
);

function automatic logic [31:0] ref_alu(input logic [3:0] op, input logic [31:0] a, input logic [31:0] b);
    case (op)
        `ADD:  return a + b;
        `SUB:  return a - b;
        `AND:  return a & b;
        `OR:   return a | b;
        `XOR:  return a ^ b;
        `SLL:  return a << b[4:0];
        `SRL:  return a >> b[4:0];
        `SRA:  return $signed(a) >>> b[4:0];
        `SLT:  return {31'b0, $signed(a) < $signed(b)};
        `SLTU: return {31'b0, a < b};
        default: return 'x;
    endcase
endfunction

task automatic check_direct(input logic [3:0] op, input logic [31:0] a, input logic [31:0] b);
    logic [31:0] exp;
    begin
        alu_sel = op; in1 = a; in2 = b;
        #1;
        exp = ref_alu(op, a, b);
        checks = checks + 1;
        if (alu_result !== exp || zero !== (exp == 0)) begin
            errors = errors + 1;
            $display("FAIL alu op=%h a=%h b=%h got=%h zero=%b exp=%h", op, a, b, alu_result, zero, exp);
        end
    end
endtask

// name is for messages; exp_op is the ALU op the instruction should perform
task automatic check_decode(input string name, input logic [1:0] aop, input logic [2:0] f3,
                            input logic f7, input logic [3:0] exp_op,
                            input logic [31:0] a, input logic [31:0] b);
    logic [31:0] exp;
    begin
        ctrl_alu_op = aop; funct3 = f3; funct7_5 = f7; in1 = a; in2 = b;
        #1;
        exp = ref_alu(exp_op, a, b);
        checks = checks + 1;
        if (dec_result !== exp) begin
            errors = errors + 1;
            $display("FAIL %-5s f7_5=%b a=%h b=%h got=%h exp=%h (alu_sel=%h)",
                     name, f7, a, b, dec_result, exp, dec_alu_sel);
        end
    end
endtask

localparam logic [3:0] OPS [10] = '{`ADD, `SUB, `AND, `OR, `XOR, `SLL, `SRL, `SRA, `SLT, `SLTU};

// corner-case operands
localparam logic [31:0] EDGE [8] = '{32'h0, 32'h1, 32'hFFFF_FFFF, 32'h8000_0000,
                                     32'h7FFF_FFFF, 32'h0000_001F, 32'h0000_0020, 32'hFFFF_FFE1};

integer i, j, k;
logic [31:0] a, b;

initial begin
    // ---------------- direct ALU ----------------
    for (k = 0; k < 10; k = k + 1) begin
        for (i = 0; i < 8; i = i + 1)
            for (j = 0; j < 8; j = j + 1)
                check_direct(OPS[k], EDGE[i], EDGE[j]);
        for (i = 0; i < 200; i = i + 1)
            check_direct(OPS[k], $random, $random);
    end

    // ---------------- decode: R-type ----------------
    for (i = 0; i < 100; i = i + 1) begin
        a = $random; b = $random;
        if (i < 8) begin a = EDGE[i]; b = EDGE[7 - i]; end
        check_decode("ADD",  `ALU_OP_MATH, 3'b000, 1'b0, `ADD,  a, b);
        check_decode("SUB",  `ALU_OP_MATH, 3'b000, 1'b1, `SUB,  a, b);
        check_decode("SLL",  `ALU_OP_MATH, 3'b001, 1'b0, `SLL,  a, b);
        check_decode("SLT",  `ALU_OP_MATH, 3'b010, 1'b0, `SLT,  a, b);
        check_decode("SLTU", `ALU_OP_MATH, 3'b011, 1'b0, `SLTU, a, b);
        check_decode("XOR",  `ALU_OP_MATH, 3'b100, 1'b0, `XOR,  a, b);
        check_decode("SRL",  `ALU_OP_MATH, 3'b101, 1'b0, `SRL,  a, b);
        check_decode("SRA",  `ALU_OP_MATH, 3'b101, 1'b1, `SRA,  a, b);
        check_decode("OR",   `ALU_OP_MATH, 3'b110, 1'b0, `OR,   a, b);
        check_decode("AND",  `ALU_OP_MATH, 3'b111, 1'b0, `AND,  a, b);
    end

    // ---------------- decode: I-type ----------------
    // instr[30] (funct7_5) is an immediate bit for everything except SRAI,
    // so both values are tried and must give the same result.
    for (i = 0; i < 100; i = i + 1) begin
        a = $random; b = $random;
        for (j = 0; j < 2; j = j + 1) begin
            check_decode("ADDI",  `ALU_OP_MATHI, 3'b000, j[0], `ADD,  a, b);
            check_decode("SLTI",  `ALU_OP_MATHI, 3'b010, j[0], `SLT,  a, b);
            check_decode("SLTIU", `ALU_OP_MATHI, 3'b011, j[0], `SLTU, a, b);
            check_decode("XORI",  `ALU_OP_MATHI, 3'b100, j[0], `XOR,  a, b);
            check_decode("ORI",   `ALU_OP_MATHI, 3'b110, j[0], `OR,   a, b);
            check_decode("ANDI",  `ALU_OP_MATHI, 3'b111, j[0], `AND,  a, b);
        end
        check_decode("SLLI",  `ALU_OP_MATHI, 3'b001, 1'b0, `SLL, a, b);
        check_decode("SRLI",  `ALU_OP_MATHI, 3'b101, 1'b0, `SRL, a, b);
        check_decode("SRAI",  `ALU_OP_MATHI, 3'b101, 1'b1, `SRA, a, b);
        // loads/stores use ADD for address generation, branches use SUB
        check_decode("MEM",   `ALU_OP_MEM,   3'b010, 1'b0, `ADD, a, b);
        check_decode("BEQ",   `ALU_OP_BEQ,   3'b000, 1'b0, `SUB, a, b);
    end

    if (errors == 0)
        $display("PASS: alu_tb (%0d checks)", checks);
    else
        $display("FAIL: alu_tb (%0d of %0d checks failed)", errors, checks);
    $finish;
end

endmodule
