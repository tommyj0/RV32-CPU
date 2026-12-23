`ifndef CTRL_VH
`define CTRL_VH

// ALU operand A select
`define SRC_A_RS1   2'd0
`define SRC_A_PC    2'd1
`define SRC_A_ZERO  2'd2

// ALU operand B select
`define SRC_B_RS2   2'd0
`define SRC_B_IMM   2'd1
`define SRC_B_FOUR  2'd2

// funct3: branches
`define F3_BEQ   3'b000
`define F3_BNE   3'b001
`define F3_BLT   3'b100
`define F3_BGE   3'b101
`define F3_BLTU  3'b110
`define F3_BGEU  3'b111

// funct3: loads / stores ([1:0] = size, [2] = unsigned load)
`define F3_LB    3'b000
`define F3_LH    3'b001
`define F3_LW    3'b010
`define F3_LBU   3'b100
`define F3_LHU   3'b101
`define F3_SB    3'b000
`define F3_SH    3'b001
`define F3_SW    3'b010

`endif
