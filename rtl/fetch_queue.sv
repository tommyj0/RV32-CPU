`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// MODULE: fetch_queue   (frontend -> backend interface)
//
// FIFO of fetch packets {pc, instr} with a valid/ready output.  It decouples
// the frontend from backend stalls: the backend's ready only moves the read
// pointer, and fetch sees a registered full flag, so there is no
// combinational path from the backend into the ROM address.
//
// full_o does not account for a pop in the same cycle; with DEPTH >= 2 the
// queue still sustains one packet per cycle.
//////////////////////////////////////////////////////////////////////////////////

module fetch_queue #(
    parameter int DEPTH = 4                 // power of two
)(
    input  logic        clk,
    input  logic        rst,
    // push (fetch)
    input  logic        push_i,
    input  logic [31:0] push_pc_i,
    input  logic [31:0] push_instr_i,
    output logic        full_o,
    // pop (backend)
    output logic        valid_o,
    output logic [31:0] pc_o,
    output logic [31:0] instr_o,
    input  logic        ready_i
);

localparam int AW = $clog2(DEPTH);

logic [31:0]  pc_q    [0:DEPTH-1];
logic [31:0]  instr_q [0:DEPTH-1];
logic [AW-1:0] rd_ptr_q;
logic [AW-1:0] wr_ptr_q;
logic [AW:0]   count_q;

logic pop;
assign valid_o = (count_q != '0);
assign pop     = valid_o && ready_i;
assign full_o  = (count_q == DEPTH[AW:0]);
assign pc_o    = pc_q[rd_ptr_q];
assign instr_o = instr_q[rd_ptr_q];

always@(posedge clk)
begin
    if (push_i)
    begin
        pc_q[wr_ptr_q]    <= push_pc_i;
        instr_q[wr_ptr_q] <= push_instr_i;
    end
    if (rst)
    begin
        rd_ptr_q <= '0;
        wr_ptr_q <= '0;
        count_q  <= '0;
    end
    else
    begin
        if (push_i) wr_ptr_q <= wr_ptr_q + 1'b1;
        if (pop)    rd_ptr_q <= rd_ptr_q + 1'b1;
        count_q <= count_q + {{AW{1'b0}}, push_i} - {{AW{1'b0}}, pop};
    end
end

endmodule
