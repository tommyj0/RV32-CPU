// Formal checkers for every pipeline stage, attached with `bind`.
// Run with scripts/formal.sh (SymbiYosys + yosys-slang, see formal/stages.sby).
//
// Frontend:  fetch -> fetch_queue      Backend:  issue | EX | MEM | WB
//
// Contracts link the stages (assumed by the consumer when it is proved on
// its own, asserted by the producer):
//   fetch      pushes only when the queue is not full     (fetch_queue)
//   backend    resolves only while fetch waits for it     (fetch)
//   issue      asserts id_ex_ok  on ID/EX     execute    assumes it (standalone)
//   execute    asserts ex_mem_ok on EX/MEM    mem_access assumes it
//   mem_access asserts mem_wb_ok on MEM/WB    write_back assumes it
// Each assertion is proved by the producing stage's own unbounded proof, so
// the assumptions are discharged without relying on the bounded cpu run.
// Input assumptions are active only when the stage is the top of the run
// (FV_TOP); in the cpu run every checker's assertions are active together.
//
// yosys-slang limits: no clocked concurrent SVA, no $anyconst, no initial
// assume.  Checks are clocked immediate assert/assume with $past; a free
// constant is a register that only holds its value.

`ifndef FV_TOP
`define FV_TOP none
`endif
`define FV_STR(x) `"x`"

// Per-checker boilerplate:
//   IS_TOP  this module is the top of the formal run
//   fv_p1   one clock has passed (reset applied; pipeline registers defined)
//   fv_p2   two clocks have passed ($past of a defined value)
`define FV_COMMON(name)                                        \
    localparam bit IS_TOP = (`FV_STR(`FV_TOP) == name);        \
    logic fv_p1 = 1'b0, fv_p2 = 1'b0;                          \
    always @(posedge clk) begin                                \
        fv_p1 <= 1'b1;                                         \
        fv_p2 <= fv_p1;                                        \
    end                                                        \
    always @(*) if (IS_TOP && !fv_p1) assume (rst);

`include "ctrl.vh"
`include "alu_ops.vh"

// =========================================================================
// Frontend: fetch
// =========================================================================
// Specification of the packet stream (independent of how fetch works):
// packets are pushed in program order; a JAL is followed by its target; after
// a branch/JALR nothing is pushed until the backend resolves it; a packet's
// word is the ROM word at its pc; fetch never idles for long otherwise.
module fetch_chk import rv32_spec_pkg::*; (
    input logic        clk, rst,
    input logic [31:0] imem_addr_o, imem_rdata_i,
    input logic        fq_full_i, push_o,
    input logic [31:0] push_pc_o, push_instr_o,
    input logic        resolve_valid_i, resolve_taken_i,
    input logic [31:0] resolve_target_i,
    // internal state, for the inductive invariants only
    input logic        f2_valid_q, wait_q, redirect_q,
    input logic [31:0] pc_q, redirect_pc
);
    `FV_COMMON("fetch")

    dec_t        d;
    logic [31:0] exp_pc;
    logic        exp_known;          // next pc is known (not waiting for resolve)
    logic [1:0]  idle = 2'd0;
    assign d = decode(push_instr_o);

    always @(posedge clk) begin
        if (rst) begin
            exp_pc    <= 32'h0;
            exp_known <= 1'b1;
        end else if (push_o) begin
            exp_pc <= d.jal ? push_pc_o + d.imm : push_pc_o + 32'd4;
            if (d.branch || d.jalr) exp_known <= 1'b0;
        end else if (resolve_valid_i) begin
            if (resolve_taken_i) exp_pc <= resolve_target_i;
            exp_known <= 1'b1;
        end
        idle <= (rst || !exp_known || fq_full_i || push_o) ? 2'd0 : idle + 2'd1;
    end

    // contract: the backend resolves only the branch/JALR fetch waits for
    always @(*) if (IS_TOP && !rst) assume (!resolve_valid_i || !exp_known);
    always @(*) if (!IS_TOP && fv_p1 && !rst) assert (!resolve_valid_i || !exp_known);

    always @(*) if (fv_p1 && !rst) begin
        if (push_o) begin
            assert (!fq_full_i);                       // contract with fetch_queue
            assert (exp_known && push_pc_o == exp_pc); // program order
            assert (push_instr_o == imem_rdata_i);
        end
        assert (idle < 2'd2);                          // no needless fetch bubbles
        // inductive invariants
        assert (wait_q == !exp_known);
        if (wait_q)     assert (!f2_valid_q && !redirect_q && pc_q == exp_pc);
        if (redirect_q) assert (!f2_valid_q && redirect_pc == exp_pc);
        if (!wait_q && !redirect_q) assert (f2_valid_q && pc_q == exp_pc);
    end
    // the word on the ROM output belongs to pc_q
    always @(posedge clk) if (fv_p1) assert (pc_q == $past(imem_addr_o));

    always @(posedge clk) if (fv_p1 && !rst) begin
        cover (push_o && d.jal);
        cover (resolve_valid_i);
        cover ($past(fq_full_i && f2_valid_q) && push_o);
    end
endmodule

// =========================================================================
// Frontend: fetch_queue (DEPTH = 4)
// =========================================================================
// FIFO: one arbitrary pushed packet (chosen by a free input) is followed to
// the head of the queue and must come out unchanged and in order.
module fetch_queue_chk (
    input logic        clk, rst,
    input logic        push_i,
    input logic [31:0] push_pc_i, push_instr_i,
    input logic        full_o, valid_o,
    input logic [31:0] pc_o, instr_o,
    input logic        ready_i,
    input logic [1:0]  rd_ptr_q, wr_ptr_q,
    input logic [2:0]  count_q,
    input logic [31:0] pc_q [0:3],
    input logic [31:0] instr_q [0:3]
);
    `FV_COMMON("fetch_queue")

    always @(*) if (IS_TOP) assume (!(push_i && full_o));   // guaranteed by fetch

    logic pop;
    assign pop = valid_o && ready_i;

    logic        f_pick;                 // undriven: free choice every cycle
    logic        trk = 1'b0;             // following one packet
    logic [1:0]  slot;
    logic [2:0]  ahead;                  // packets in front of it
    logic [63:0] pkt;

    always @(posedge clk) begin
        if (rst)
            trk <= 1'b0;
        else if (!trk) begin
            if (push_i && f_pick) begin
                trk   <= 1'b1;
                slot  <= wr_ptr_q;
                pkt   <= {push_pc_i, push_instr_i};
                ahead <= count_q - {2'b0, pop};
            end
        end else if (pop) begin
            if (ahead == 3'd0) trk   <= 1'b0;
            else               ahead <= ahead - 3'd1;
        end
    end

    always @(*) if (fv_p1 && !rst) begin
        assert (count_q <= 3'd4);
        assert (wr_ptr_q == rd_ptr_q + count_q[1:0]);
        assert (full_o  == (count_q == 3'd4));
        assert (valid_o == (count_q != 3'd0));
        if (trk) begin
            assert (ahead < count_q);
            assert (slot == rd_ptr_q + ahead[1:0]);
            assert ({pc_q[slot], instr_q[slot]} == pkt);
            if (ahead == 3'd0) assert ({pc_o, instr_o} == pkt);
        end
    end
    always @(posedge clk) if (fv_p1 && $past(rst)) assert (!valid_o);

    always @(posedge clk) if (fv_p1 && !rst) begin
        cover (full_o);
        cover (trk && pop && ahead == 3'd0 && $past(full_o));
    end
endmodule

// =========================================================================
// Backend: issue
// =========================================================================
module issue_chk import rv32_spec_pkg::*; (
    input logic        clk, rst,
    input logic        fq_valid_i, ready_o,
    input logic [31:0] instr_if_id_i, PC_if_id_i,
    input logic        load_mem_i,
    input logic [4:0]  load_mem_rd_i,
    input logic        stall_o, load_use,
    input logic        valid_id_exe_o,
    input logic [31:0] PC_id_exe_o, instr_id_exe_o, imm_id_exe_o,
    input logic [4:0]  rs1_addr_id_exe_o, rs2_addr_id_exe_o, write_reg_id_exe_o,
    input logic        ctrl_write_reg_id_exe_o, ctrl_mem_read_id_exe_o, ctrl_mem_write_id_exe_o,
    input logic        ctrl_branch_id_exe_o, ctrl_jal_id_exe_o, ctrl_jalr_id_exe_o,
    input logic [1:0]  ctrl_alu_op_id_exe_o, ctrl_alu_a_src_id_exe_o, ctrl_alu_b_src_id_exe_o,
    input logic [2:0]  funct3_id_exe_o,
    input logic        funct7_5_id_exe_o
);
    `FV_COMMON("issue")

    dec_t d;
    assign d = decode(instr_if_id_i);

    // load-use: a load in EX or MEM writes a register this instruction reads
    // (load data is only available from the register file, in WB)
    function automatic logic reads(input logic [4:0] r);
        return r != 5'd0 && ((d.reads_rs1 && d.rs1 == r) || (d.reads_rs2 && d.rs2 == r));
    endfunction
    logic s_load_use;
    assign s_load_use = (valid_id_exe_o && ctrl_mem_read_id_exe_o && reads(write_reg_id_exe_o)) ||
                        (load_mem_i && reads(load_mem_rd_i));

    always @(*) if (fv_p1) begin
        assert (load_use == s_load_use);
        assert (stall_o == (fq_valid_i && s_load_use));
        assert (ready_o == (!rst && !s_load_use));
        // contract on ID/EX (also proves decode correct for the stored insn)
        assert (id_ex_ok(valid_id_exe_o, instr_id_exe_o,
                         ctrl_write_reg_id_exe_o, ctrl_mem_read_id_exe_o, ctrl_mem_write_id_exe_o,
                         ctrl_branch_id_exe_o, ctrl_jal_id_exe_o, ctrl_jalr_id_exe_o,
                         ctrl_alu_op_id_exe_o, ctrl_alu_a_src_id_exe_o, ctrl_alu_b_src_id_exe_o,
                         rs1_addr_id_exe_o, rs2_addr_id_exe_o, write_reg_id_exe_o,
                         funct3_id_exe_o, funct7_5_id_exe_o, imm_id_exe_o));
    end

    always @(posedge clk) if (fv_p1) begin
        assert (valid_id_exe_o == $past(!rst && fq_valid_i && !s_load_use));   // bubbles
        if (valid_id_exe_o) begin
            assert (PC_id_exe_o    == $past(PC_if_id_i));
            assert (instr_id_exe_o == $past(instr_if_id_i));
        end
    end

    always @(posedge clk) if (fv_p1 && !rst) begin
        cover (stall_o);
        cover (valid_id_exe_o && ctrl_jalr_id_exe_o);
    end
endmodule

// =========================================================================
// Register file (inside decode)
// =========================================================================
module reg_file_chk (
    input logic        clk,
    input logic [4:0]  read_reg1_i, read_reg2_i, write_reg_i,
    input logic [31:0] write_data_i,
    input logic        write_reg_enable_i,
    input logic [31:0] read_data1_o, read_data2_o,
    input logic [31:0] regs_q [1:31]
);
    // arbitrary register k (free constant) and its shadow; all start at 0
    logic [4:0]  k;
    logic [31:0] shadow = 32'h0;
    always @(posedge clk) begin
        k <= k;
        if (write_reg_enable_i && write_reg_i == k) shadow <= write_data_i;
    end
    always @(*) assume (k != 5'd0);
`ifndef FORMAL
    initial k = 5'd1;     // simulation: track x1 (formal: k is free)
`endif

    logic [31:0] expect_k;
    assign expect_k = (write_reg_enable_i && write_reg_i == k) ? write_data_i : shadow;

    always @(*) begin
        assert (regs_q[k] == shadow);                       // inductive invariant
        if (read_reg1_i == 5'd0) assert (read_data1_o == 32'h0);
        if (read_reg2_i == 5'd0) assert (read_data2_o == 32'h0);
        if (read_reg1_i == k)    assert (read_data1_o == expect_k);
        if (read_reg2_i == k)    assert (read_data2_o == expect_k);
        cover (read_reg1_i == k && write_reg_enable_i && write_reg_i == k);
    end
endmodule

// =========================================================================
// EX
// =========================================================================
module execute_chk import rv32_spec_pkg::*; (
    input logic        clk, rst,
    input logic        valid_id_exe_i,
    input logic [31:0] PC_id_exe_i, instr_id_exe_i, rs1_id_exe_i, rs2_id_exe_i, imm_id_exe_i,
    input logic [4:0]  rs1_addr_id_exe_i, rs2_addr_id_exe_i, write_reg_id_exe_i,
    input logic        ctrl_write_reg_id_exe_i, ctrl_mem_read_id_exe_i, ctrl_mem_write_id_exe_i,
    input logic        ctrl_branch_id_exe_i, ctrl_jal_id_exe_i, ctrl_jalr_id_exe_i,
    input logic [1:0]  ctrl_alu_op_id_exe_i, ctrl_alu_a_src_id_exe_i, ctrl_alu_b_src_id_exe_i,
    input logic [2:0]  funct3_id_exe_i,
    input logic        funct7_5_id_exe_i,
    input logic        fwd_write_reg_mem_i, fwd_write_reg_wb_i,
    input logic [4:0]  fwd_rd_mem_i, fwd_rd_wb_i,
    input logic [31:0] fwd_data_mem_i, fwd_data_wb_i,
    input logic        resolve_valid_o, resolve_taken_o,
    input logic [31:0] resolve_target_o,
    input logic        valid_exe_mem_o,
    input logic [31:0] PC_exe_mem_o, next_PC_exe_mem_o, instr_exe_mem_o,
    input logic [31:0] alu_result_exe_mem_o, rs2_exe_mem_o,
    input logic [4:0]  write_reg_exe_mem_o,
    input logic        ctrl_write_reg_exe_mem_o, ctrl_mem_read_exe_mem_o, ctrl_mem_write_exe_mem_o,
    input logic [2:0]  funct3_exe_mem_o
);
    `FV_COMMON("execute")

    always @(*) if (IS_TOP)
        assume (id_ex_ok(valid_id_exe_i, instr_id_exe_i,
                         ctrl_write_reg_id_exe_i, ctrl_mem_read_id_exe_i, ctrl_mem_write_id_exe_i,
                         ctrl_branch_id_exe_i, ctrl_jal_id_exe_i, ctrl_jalr_id_exe_i,
                         ctrl_alu_op_id_exe_i, ctrl_alu_a_src_id_exe_i, ctrl_alu_b_src_id_exe_i,
                         rs1_addr_id_exe_i, rs2_addr_id_exe_i, write_reg_id_exe_i,
                         funct3_id_exe_i, funct7_5_id_exe_i, imm_id_exe_i));

    // operands: newest older writer (EX/MEM, then MEM/WB), else the register file
    function automatic logic [31:0] operand(input logic [4:0] a, input logic [31:0] rf);
        if (a == 5'd0)                                 return rf;
        if (fwd_write_reg_mem_i && fwd_rd_mem_i == a)  return fwd_data_mem_i;
        if (fwd_write_reg_wb_i  && fwd_rd_wb_i  == a)  return fwd_data_wb_i;
        return rf;
    endfunction

    dec_t        d;
    logic [31:0] r1, r2, s_result, s_target;
    logic        s_redirect;
    assign d  = decode(instr_id_exe_i);
    assign r1 = operand(rs1_addr_id_exe_i, rs1_id_exe_i);
    assign r2 = operand(rs2_addr_id_exe_i, rs2_id_exe_i);

    // ISA meaning of the instruction (independent of the control encoding)
    always @(*) begin
        s_result = 32'h0;
        if (d.lui)            s_result = d.imm;
        if (d.auipc)          s_result = PC_id_exe_i + d.imm;
        if (d.jal | d.jalr)   s_result = PC_id_exe_i + 32'd4;
        if (d.opimm)          s_result = alu(d.f3, d.f3 == 3'b101 && d.f7_5, r1, d.imm);
        if (d.op)             s_result = alu(d.f3, d.f7_5, r1, r2);
        if (d.load | d.store) s_result = r1 + d.imm;                 // address
    end
    assign s_redirect = valid_id_exe_i && (d.jal || d.jalr || (d.branch && branch_taken(d.f3, r1, r2)));
    assign s_target   = d.jalr ? ((r1 + d.imm) & 32'hFFFF_FFFE) : PC_id_exe_i + d.imm;

    always @(*) if (fv_p1) begin
        assert (resolve_valid_o == (valid_id_exe_i && (d.branch || d.jalr)));
        if (resolve_valid_o) begin
            assert (resolve_taken_o == s_redirect);
            if (s_redirect) assert (resolve_target_o == s_target);
        end
        assert (ex_mem_ok(valid_exe_mem_o, instr_exe_mem_o, ctrl_write_reg_exe_mem_o,
                          ctrl_mem_read_exe_mem_o, ctrl_mem_write_exe_mem_o,
                          write_reg_exe_mem_o, funct3_exe_mem_o));
    end

    always @(posedge clk) begin
        if (fv_p1) begin
            if ($past(rst)) assert (!valid_exe_mem_o);
            else            assert (valid_exe_mem_o == $past(valid_id_exe_i));
            assert (PC_exe_mem_o    == $past(PC_id_exe_i));
            assert (instr_exe_mem_o == $past(instr_id_exe_i));
        end
        if (fv_p2 && $past(valid_id_exe_i)) begin
            assert (next_PC_exe_mem_o == $past(s_redirect ? s_target : PC_id_exe_i + 32'd4));
            if ($past(d.writes | d.load | d.store))
                assert (alu_result_exe_mem_o == $past(s_result));
            if ($past(d.store))
                assert (rs2_exe_mem_o == $past(r2));
        end
    end

    always @(posedge clk) if (fv_p1 && !rst) begin
        cover (resolve_valid_o && d.branch && resolve_taken_o);
        cover (resolve_valid_o && d.branch && !resolve_taken_o);
        cover (valid_id_exe_i && fwd_write_reg_mem_i && fwd_write_reg_wb_i && rs1_addr_id_exe_i != 0 &&
               fwd_rd_mem_i == rs1_addr_id_exe_i && fwd_rd_wb_i == rs1_addr_id_exe_i);
    end
endmodule

// =========================================================================
// MEM
// =========================================================================
module mem_access_chk import rv32_spec_pkg::*; (
    input logic        clk, rst,
    input logic        valid_exe_mem_i,
    input logic [31:0] PC_exe_mem_i, instr_exe_mem_i, alu_out_exe_mem_i, w_data_exe_mem_i,
    input logic [4:0]  write_reg_exe_mem_i,
    input logic        ctrl_write_reg_exe_mem_i, ctrl_mem_read_exe_mem_i, ctrl_mem_write_exe_mem_i,
    input logic [2:0]  funct3_exe_mem_i,
    input logic [31:0] dmem_addr_o, dmem_wdata_o,
    input logic        dmem_re_o, dmem_we_o, misaligned_o,
    input logic [3:0]  dmem_be_o,
    input logic        valid_mem_wb_o,
    input logic [31:0] PC_mem_wb_o, reg_out_mem_wb_o,
    input logic [4:0]  write_reg_mem_wb_o,
    input logic        ctrl_write_reg_mem_wb_o, ctrl_mem_read_mem_wb_o,
    input logic [2:0]  funct3_mem_wb_o,
    input logic [3:0]  mem_wmask_mem_wb_o
);
    `FV_COMMON("mem_access")

    always @(*) if (IS_TOP)
        assume (ex_mem_ok(valid_exe_mem_i, instr_exe_mem_i, ctrl_write_reg_exe_mem_i,
                          ctrl_mem_read_exe_mem_i, ctrl_mem_write_exe_mem_i,
                          write_reg_exe_mem_i, funct3_exe_mem_i));

    logic [1:0]  off;
    logic        st, ld;
    logic [31:0] lanes;
    assign off   = alu_out_exe_mem_i[1:0];
    assign st    = valid_exe_mem_i && ctrl_mem_write_exe_mem_i;
    assign ld    = valid_exe_mem_i && ctrl_mem_read_exe_mem_i;
    assign lanes = w_data_exe_mem_i << (8 * off);

    always @(*) if (fv_p1) begin
        assert (dmem_addr_o == alu_out_exe_mem_i);
        assert (dmem_re_o == ld);
        assert (dmem_be_o == (st ? store_mask(funct3_exe_mem_i, off) : 4'b0000));
        assert (dmem_we_o == (dmem_be_o != 4'b0000));
        assert (misaligned_o == ((st || ld) && !mem_aligned(funct3_exe_mem_i, off)));
        for (int k = 0; k < 4; k++)
            if (dmem_be_o[k]) assert (dmem_wdata_o[8*k +: 8] == lanes[8*k +: 8]);
        assert (mem_wb_ok(valid_mem_wb_o, ctrl_write_reg_mem_wb_o, ctrl_mem_read_mem_wb_o,
                          write_reg_mem_wb_o, funct3_mem_wb_o));
    end

    always @(posedge clk) if (fv_p1) begin
        if ($past(rst)) assert (!valid_mem_wb_o);
        else begin
            assert (valid_mem_wb_o          == $past(valid_exe_mem_i));
            assert (ctrl_write_reg_mem_wb_o == $past(ctrl_write_reg_exe_mem_i));
            assert (ctrl_mem_read_mem_wb_o  == $past(ctrl_mem_read_exe_mem_i));
        end
        assert (PC_mem_wb_o        == $past(PC_exe_mem_i));
        assert (reg_out_mem_wb_o   == $past(alu_out_exe_mem_i));
        assert (write_reg_mem_wb_o == $past(write_reg_exe_mem_i));
        assert (funct3_mem_wb_o    == $past(funct3_exe_mem_i));
        assert (mem_wmask_mem_wb_o == $past(dmem_be_o));
    end

    always @(posedge clk) if (fv_p1 && !rst) begin
        cover (dmem_be_o == 4'b1000);
        cover (dmem_be_o == 4'b1100);
        cover (misaligned_o);
    end
endmodule

// =========================================================================
// WB (combinational)
// =========================================================================
module write_back_chk import rv32_spec_pkg::*; (
    input logic        valid_mem_wb_i, ctrl_write_reg_mem_wb_i, ctrl_mem_read_mem_wb_i,
    input logic [31:0] r_data_mem_wb_i, reg_out_mem_wb_i,
    input logic [4:0]  write_reg_mem_wb_i,
    input logic [2:0]  funct3_mem_wb_i,
    input logic [31:0] write_data_wb_id_o,
    input logic [4:0]  write_reg_wb_id_o,
    input logic        ctrl_write_reg_wb_id_o
);
    localparam bit IS_TOP = (`FV_STR(`FV_TOP) == "write_back");

    always @(*) begin
        if (IS_TOP)
            assume (mem_wb_ok(valid_mem_wb_i, ctrl_write_reg_mem_wb_i, ctrl_mem_read_mem_wb_i,
                              write_reg_mem_wb_i, funct3_mem_wb_i));
        assert (ctrl_write_reg_wb_id_o == (valid_mem_wb_i && ctrl_write_reg_mem_wb_i));
        assert (write_reg_wb_id_o == write_reg_mem_wb_i);
        if (!ctrl_mem_read_mem_wb_i)
            assert (write_data_wb_id_o == reg_out_mem_wb_i);
        else if (mem_aligned(funct3_mem_wb_i, reg_out_mem_wb_i[1:0]))
            assert (write_data_wb_id_o == load_ext(funct3_mem_wb_i, r_data_mem_wb_i, reg_out_mem_wb_i[1:0]));
        cover (ctrl_mem_read_mem_wb_i && funct3_mem_wb_i == 3'b000 && write_data_wb_id_o[31]);
    end
endmodule

// =========================================================================
// Backend pipeline invariants (checked in the cpu run)
// =========================================================================
module backend_chk (
    input logic        clk, rst,
    input logic        valid_id_exe,
    input logic [4:0]  rs1_addr_id_exe, rs2_addr_id_exe,
    input logic        valid_exe_mem, ctrl_mem_read_exe_mem,
    input logic [4:0]  write_reg_exe_mem,
    input logic        valid_mem_wb, ctrl_mem_read_mem_wb,
    input logic [4:0]  write_reg_mem_wb,
    input logic        dmem_re_o, dmem_we_o
);
    `FV_COMMON("backend")

    function automatic logic uses(input logic [4:0] r);
        return r != 5'd0 && (rs1_addr_id_exe == r || rs2_addr_id_exe == r);
    endfunction

    always @(*) if (fv_p1 && !rst) begin
        // load data is never forwarded: no consumer in EX while its load is
        // in MEM or WB (issue held it until the load wrote the register file)
        if (valid_id_exe) begin
            assert (!(valid_exe_mem && ctrl_mem_read_exe_mem && uses(write_reg_exe_mem)));
            assert (!(valid_mem_wb  && ctrl_mem_read_mem_wb  && uses(write_reg_mem_wb)));
        end
        assert (!(dmem_re_o && dmem_we_o));
    end
endmodule

// =========================================================================
// Whole CPU: end-to-end ISA check for any program (bounded)
// =========================================================================
module cpu_chk import rv32_spec_pkg::*; (
    input logic        clk, rst,
    input logic [31:0] imem_addr_o, imem_rdata_i,
    input logic        rvfi_valid, rvfi_rd_we, rvfi_mem_read,
    input logic [31:0] rvfi_pc_rdata, rvfi_pc_wdata, rvfi_insn, rvfi_rs1_rdata, rvfi_rs2_rdata,
    input logic [4:0]  rvfi_rd_addr,
    input logic [31:0] rvfi_rd_wdata, rvfi_mem_addr, rvfi_mem_wdata, rvfi_mem_rdata,
    input logic [3:0]  rvfi_mem_wmask
);
    `FV_COMMON("cpu")

    // environment: the instruction memory behaves like a memory (registered
    // read; the same address returns the same word).  Load data is free.
    always @(posedge clk)
        if (fv_p2 && $past(imem_addr_o) == $past(imem_addr_o, 2))
            assume (imem_rdata_i == $past(imem_rdata_i));

    // progress: the core keeps retiring (no deadlock between frontend and
    // backend).  Worst case is a branch that waits for a load: 4 idle cycles.
    logic [3:0] since_retire;
    always @(posedge clk)
        if (rst || rvfi_valid)           since_retire <= 4'd0;
        else if (since_retire != 4'hF)   since_retire <= since_retire + 4'd1;
    always @(*) if (fv_p1 && !rst) begin
        assert (since_retire < 4'd8);
        if (rvfi_rd_we) assert (rvfi_valid && rvfi_rd_addr != 5'd0);
    end

    // reference model: register state is not assumed at start; operands come
    // from the trace and are checked against the last value written
    dec_t        d;
    eff_t        e;
    logic [31:0] shadow [1:31];
    logic [31:0] shadow_valid = 32'h0;
    logic [31:0] expect_pc;
    assign d = decode(rvfi_insn);
    assign e = execute(rvfi_insn, rvfi_pc_rdata, rvfi_rs1_rdata, rvfi_rs2_rdata, rvfi_mem_rdata);

    always @(posedge clk) begin
        if (rst)             expect_pc <= 32'h0;
        else if (rvfi_valid) expect_pc <= rvfi_pc_wdata;
        if (fv_p1 && rvfi_valid && rvfi_rd_we) begin
            shadow[rvfi_rd_addr]       <= rvfi_rd_wdata;
            shadow_valid[rvfi_rd_addr] <= 1'b1;
        end
    end

    always @(*) if (fv_p1 && rvfi_valid) begin
        if (d.reads_rs1) begin
            if (d.rs1 == 5'd0)            assert (rvfi_rs1_rdata == 32'h0);
            else if (shadow_valid[d.rs1]) assert (rvfi_rs1_rdata == shadow[d.rs1]);
        end
        if (d.reads_rs2) begin
            if (d.rs2 == 5'd0)            assert (rvfi_rs2_rdata == 32'h0);
            else if (shadow_valid[d.rs2]) assert (rvfi_rs2_rdata == shadow[d.rs2]);
        end
        assert (rvfi_pc_rdata == expect_pc);          // in order, nothing lost or repeated
        assert (rvfi_pc_wdata == e.next_pc);
        assert (rvfi_rd_we == e.rd_we);
        if (e.rd_we) begin
            assert (rvfi_rd_addr == d.rd);
            if (!(e.mem_read && e.misaligned)) assert (rvfi_rd_wdata == e.rd_wdata);
        end
        assert (rvfi_mem_read == e.mem_read);
        if (e.mem_read || e.mem_write) assert (rvfi_mem_addr == e.mem_addr);
        assert (rvfi_mem_wmask == e.wmask);
        for (int k = 0; k < 4; k++)
            if (e.wmask[k]) assert (rvfi_mem_wdata[8*k +: 8] == e.wdata[8*k +: 8]);
    end

    logic [3:0] retired;
    always @(posedge clk)
        if (rst) retired <= 4'd0;
        else if (rvfi_valid && retired != 4'hF) retired <= retired + 4'd1;

    always @(posedge clk) if (fv_p1 && !rst) begin
        cover (rvfi_valid && d.branch && rvfi_pc_wdata != rvfi_pc_rdata + 32'd4);
        cover (rvfi_valid && d.jalr);
        cover (rvfi_valid && e.mem_read && rvfi_rd_we);
        cover (rvfi_valid && e.mem_write && rvfi_mem_wmask != 4'h0);
        cover (retired == 4'd6);
    end
endmodule

bind fetch       fetch_chk       u_fetch_chk       (.*);
bind fetch_queue fetch_queue_chk u_fetch_queue_chk (.*);
bind issue       issue_chk       u_issue_chk       (.*);
bind reg_file    reg_file_chk    u_reg_file_chk    (.*);
bind execute     execute_chk     u_execute_chk     (.*);
bind mem_access  mem_access_chk  u_mem_access_chk  (.*);
bind write_back  write_back_chk  u_write_back_chk  (.*);
bind backend     backend_chk     u_backend_chk     (.*);
bind cpu         cpu_chk         u_cpu_chk         (.*);
