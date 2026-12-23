// RV32I reference specification, shared by the formal checkers
// (formal/checkers.sv) and the lockstep testbench (sim/cpu_tb.sv).
//
//   decode()      instruction classes, fields and immediate
//   execute()     architectural effect of one instruction
//   load_ext(), store_mask(), mem_aligned()
//   *_ok()        pipeline-register contracts: the producing stage asserts
//                 them on its outputs, the consuming stage assumes them
//
// Deviations from the ISA that the core implements on purpose (no traps):
// misaligned stores are dropped, misaligned load data is unspecified,
// FENCE / SYSTEM / illegal instructions are NOPs.
package rv32_spec_pkg;

`include "alu_ops.vh"
`include "ctrl.vh"

    // ------------------------------------------------------------ decode
    typedef struct packed {
        logic        legal;
        logic        lui, auipc, jal, jalr, branch, load, store, opimm, op;
        logic        writes;        // writes rd (before the rd != 0 check)
        logic        reads_rs1, reads_rs2;
        logic [4:0]  rd, rs1, rs2;
        logic [2:0]  f3;
        logic        f7_5;
        logic [31:0] imm;
    } dec_t;

    function automatic dec_t decode(input logic [31:0] i);
        dec_t d;
        logic [6:0] opc, f7;
        opc = i[6:0];
        f7  = i[31:25];
        d = '0;
        d.rd   = i[11:7];
        d.rs1  = i[19:15];
        d.rs2  = i[24:20];
        d.f3   = i[14:12];
        d.f7_5 = i[30];

        d.lui    = opc == 7'b0110111;
        d.auipc  = opc == 7'b0010111;
        d.jal    = opc == 7'b1101111;
        d.jalr   = opc == 7'b1100111 && d.f3 == 3'b000;
        d.branch = opc == 7'b1100011 && d.f3[2:1] != 2'b01;
        d.load   = opc == 7'b0000011 && d.f3 != 3'b011 && d.f3[2:1] != 2'b11;
        d.store  = opc == 7'b0100011 && d.f3 <= 3'b010;
        d.opimm  = opc == 7'b0010011 &&
                   (d.f3 == 3'b001 ? f7 == 7'h00 :
                    d.f3 == 3'b101 ? (f7 == 7'h00 || f7 == 7'h20) : 1'b1);
        d.op     = opc == 7'b0110011 &&
                   (f7 == 7'h00 || (f7 == 7'h20 && (d.f3 == 3'b000 || d.f3 == 3'b101)));
        d.legal  = d.lui | d.auipc | d.jal | d.jalr | d.branch | d.load | d.store | d.opimm | d.op;

        d.writes    = d.lui | d.auipc | d.jal | d.jalr | d.load | d.opimm | d.op;
        d.reads_rs1 = d.jalr | d.branch | d.load | d.store | d.opimm | d.op;
        d.reads_rs2 = d.branch | d.store | d.op;

        if (d.jalr | d.load | d.opimm) d.imm = {{21{i[31]}}, i[30:20]};
        if (d.store)                   d.imm = {{21{i[31]}}, i[30:25], i[11:7]};
        if (d.branch)                  d.imm = {{20{i[31]}}, i[7], i[30:25], i[11:8], 1'b0};
        if (d.lui | d.auipc)           d.imm = {i[31:12], 12'b0};
        if (d.jal)                     d.imm = {{12{i[31]}}, i[19:12], i[20], i[30:21], 1'b0};
        return d;
    endfunction

    // ------------------------------------------------------------ helpers
    // OP / OP-IMM result; sub_sra = funct7[5] for OP and for SRAI
    function automatic logic [31:0] alu(input logic [2:0] f3, input logic sub_sra,
                                        input logic [31:0] a, input logic [31:0] b);
        case (f3)
            3'b000:  return sub_sra ? a - b : a + b;
            3'b001:  return a << b[4:0];
            3'b010:  return {31'h0, $signed(a) < $signed(b)};
            3'b011:  return {31'h0, a < b};
            3'b100:  return a ^ b;
            3'b101:  return sub_sra ? 32'($signed(a) >>> b[4:0]) : a >> b[4:0];
            3'b110:  return a | b;
            default: return a & b;
        endcase
    endfunction

    function automatic logic branch_taken(input logic [2:0] f3, input logic [31:0] a, input logic [31:0] b);
        case (f3)
            3'b000:  return a == b;
            3'b001:  return a != b;
            3'b100:  return $signed(a) <  $signed(b);
            3'b101:  return $signed(a) >= $signed(b);
            3'b110:  return a <  b;
            default: return a >= b;
        endcase
    endfunction

    function automatic logic mem_aligned(input logic [2:0] f3, input logic [1:0] off);
        return f3[1:0] == 2'b00 || (f3[1:0] == 2'b01 && !off[0]) || off == 2'b00;
    endfunction

    function automatic logic [3:0] store_mask(input logic [2:0] f3, input logic [1:0] off);
        if (!mem_aligned(f3, off)) return 4'b0000;            // dropped
        case (f3[1:0])
            2'b00:   return 4'b0001 << off;
            2'b01:   return 4'b0011 << off;
            default: return 4'b1111;
        endcase
    endfunction

    function automatic logic [31:0] load_ext(input logic [2:0] f3, input logic [31:0] raw,
                                             input logic [1:0] off);
        logic [31:0] s;
        s = raw >> (8 * off);
        case (f3)
            3'b000:  return {{24{s[7]}}, s[7:0]};
            3'b001:  return {{16{s[15]}}, s[15:0]};
            3'b100:  return {24'h0, s[7:0]};
            3'b101:  return {16'h0, s[15:0]};
            default: return raw;
        endcase
    endfunction

    // ------------------------------------------------------------ execute
    typedef struct packed {
        logic        rd_we;         // writes a non-zero rd
        logic [31:0] rd_wdata;
        logic [31:0] next_pc;
        logic        mem_read;
        logic        mem_write;
        logic [31:0] mem_addr;
        logic [3:0]  wmask;         // bytes written (0 for a dropped store)
        logic [31:0] wdata;         // store data on its byte lanes
        logic        misaligned;
    } eff_t;

    // mem_rdata: raw 32-bit word read for a load
    function automatic eff_t execute(input logic [31:0] insn, input logic [31:0] pc,
                                     input logic [31:0] rs1v, input logic [31:0] rs2v,
                                     input logic [31:0] mem_rdata);
        dec_t d;
        eff_t e;
        d = decode(insn);
        e = '0;
        e.next_pc   = pc + 32'd4;
        e.mem_read  = d.load;
        e.mem_write = d.store;
        if (d.load || d.store) begin
            e.mem_addr   = rs1v + d.imm;
            e.misaligned = !mem_aligned(d.f3, e.mem_addr[1:0]);
        end
        if (d.lui)    e.rd_wdata = d.imm;
        if (d.auipc)  e.rd_wdata = pc + d.imm;
        if (d.jal)  begin e.rd_wdata = pc + 32'd4; e.next_pc = pc + d.imm; end
        if (d.jalr) begin e.rd_wdata = pc + 32'd4; e.next_pc = (rs1v + d.imm) & 32'hFFFF_FFFE; end
        if (d.branch && branch_taken(d.f3, rs1v, rs2v)) e.next_pc = pc + d.imm;
        if (d.opimm)  e.rd_wdata = alu(d.f3, d.f3 == 3'b101 && d.f7_5, rs1v, d.imm);
        if (d.op)     e.rd_wdata = alu(d.f3, d.f7_5, rs1v, rs2v);
        if (d.load)   e.rd_wdata = load_ext(d.f3, mem_rdata, e.mem_addr[1:0]);
        if (d.store) begin
            e.wmask = store_mask(d.f3, e.mem_addr[1:0]);
            e.wdata = rs2v << (8 * e.mem_addr[1:0]);
        end
        e.rd_we = d.writes && d.rd != 5'd0;
        return e;
    endfunction

    // ------------------------------------------------------------ contracts
    // ID/EX: a bubble has no side effects; a valid entry carries exactly the
    // controls decode() implies for its instruction.
    function automatic logic id_ex_ok(
        input logic        valid,
        input logic [31:0] insn,
        input logic        write_reg, mem_read, mem_write, branch, jal, jalr,
        input logic [1:0]  alu_op, a_src, b_src,
        input logic [4:0]  rs1_addr, rs2_addr, rd,
        input logic [2:0]  f3,
        input logic        f7_5,
        input logic [31:0] imm);
        dec_t d;
        logic ok;
        d = decode(insn);
        if (!valid)
            return !(write_reg | mem_read | mem_write | branch | jal | jalr);
        ok = write_reg == (d.writes && d.rd != 5'd0) && mem_read == d.load && mem_write == d.store &&
             branch == d.branch && jal == d.jal && jalr == d.jalr &&
             rd == d.rd && f3 == d.f3 && f7_5 == d.f7_5 &&
             rs1_addr == (d.reads_rs1 ? d.rs1 : 5'd0) && rs2_addr == (d.reads_rs2 ? d.rs2 : 5'd0) &&
             a_src != 2'd3 && b_src != 2'd3;
        if (d.legal && !d.op) ok &= imm == d.imm;
        if (d.lui)            ok &= a_src == `SRC_A_ZERO && b_src == `SRC_B_IMM  && alu_op == `ALU_OP_MEM;
        if (d.auipc)          ok &= a_src == `SRC_A_PC   && b_src == `SRC_B_IMM  && alu_op == `ALU_OP_MEM;
        if (d.jal | d.jalr)   ok &= a_src == `SRC_A_PC   && b_src == `SRC_B_FOUR && alu_op == `ALU_OP_MEM;
        if (d.load | d.store) ok &= a_src == `SRC_A_RS1  && b_src == `SRC_B_IMM  && alu_op == `ALU_OP_MEM;
        if (d.opimm)          ok &= a_src == `SRC_A_RS1  && b_src == `SRC_B_IMM  && alu_op == `ALU_OP_MATHI;
        if (d.op)             ok &= a_src == `SRC_A_RS1  && b_src == `SRC_B_RS2  && alu_op == `ALU_OP_MATH;
        return ok;
    endfunction

    // EX/MEM
    function automatic logic ex_mem_ok(
        input logic        valid,
        input logic [31:0] insn,
        input logic        write_reg, mem_read, mem_write,
        input logic [4:0]  rd,
        input logic [2:0]  f3);
        dec_t d;
        d = decode(insn);
        if (!valid)
            return !(write_reg | mem_read | mem_write);
        return write_reg == (d.writes && d.rd != 5'd0) && mem_read == d.load && mem_write == d.store &&
               rd == d.rd && f3 == d.f3;
    endfunction

    // MEM/WB (write_back has no instruction port, so this is stated on controls)
    function automatic logic mem_wb_ok(
        input logic        valid,
        input logic        write_reg, mem_read,
        input logic [4:0]  rd,
        input logic [2:0]  f3);
        if (!valid)
            return !(write_reg | mem_read);
        return (!write_reg || rd != 5'd0) &&
               (!mem_read || (write_reg || rd == 5'd0)) &&
               (!mem_read || (f3 != 3'b011 && f3[2:1] != 2'b11));
    endfunction

endpackage
