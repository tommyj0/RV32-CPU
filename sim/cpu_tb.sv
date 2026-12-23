`timescale 1ns / 1ps
`include "reg_map.vh"

//////////////////////////////////////////////////////////////////////////////////
// cpu_tb: lockstep co-simulation of the whole system (top) against a
// behavioural RV32I instruction-set model.
//
// Every instruction that retires from the pipeline (cpu.rvfi_*) is replayed on
// the model (formal/rv32_spec_pkg.sv, shared with the formal checkers) and
// compared: PC, next PC, instruction word, operands, register write, store
// address/mask/data and load data from ROM/RAM.  I/O loads take their
// value from the DUT (the model has no peripherals).
//
// The program ends by storing to SIM_EXIT_ADDR: 1 = pass, (code<<1)|1 = fail.
// Bytes stored to SIM_PUTC_ADDR are printed (console output).
//
// Plusargs:
//   +ROM=<file> +RAM=<file>  memory images (default rom.mem / ram.mem)
//   +MAX_CYCLES=<n>          timeout (default 2,000,000)
//   +TRACE                   print every retired instruction
//   +VCD=<file>              dump waves
//   +BTNS=<hex>              button input value
//////////////////////////////////////////////////////////////////////////////////

module cpu_tb();

import rv32_spec_pkg::*;

localparam int MEM_WORDS = 4096;     // 16 KiB ROM and RAM (AddrWidth 14)

logic        clk = 0;
logic        rst = 1;
logic [4:0]  btns = 5'h0;
logic [15:0] led;
logic [11:0] colour_out;
logic        HS, VS;

top dut (
    .clk(clk),
    .rst(rst),
    .btns_i(btns),
    .led_o(led),
    .colour_out_o(colour_out),
    .HS_o(HS),
    .VS_o(VS)
);

always #5 clk = ~clk;

// ------------------------------------------------------------ model state
logic [31:0] iss_x   [0:31];
logic [31:0] iss_rom [0:MEM_WORDS-1];
logic [31:0] iss_ram [0:MEM_WORDS-1];
logic [31:0] iss_pc;

// ------------------------------------------------------------ bookkeeping
string  rom_file, ram_file, vcd_file;
int     max_cycles;
bit     trace;
longint cycles = 0;
longint retired = 0;
longint stalls = 0;
longint resolves = 0;
longint fq_empty = 0;
int     errors = 0;
int     idle = 0;
bit     done = 0;
logic [31:0] exit_code;

// DUT retirement interface
`define RV dut.core1.cpu1

task automatic fail(input string what, input logic [31:0] got, input logic [31:0] exp);
    errors++;
    $display("[%0t] MISMATCH %s at pc=%08h insn=%08h: dut=%08h model=%08h",
             $time, what, `RV.rvfi_pc_rdata, `RV.rvfi_insn, got, exp);
endtask

// Step the model by one instruction (rv32_spec_pkg::execute, the same
// specification the formal checkers use) and compare it with the DUT.
task automatic check_retire();
    dec_t        d;
    eff_t        e;
    logic [31:0] insn, rs1v, rs2v, addr, word, wdata;
    logic [3:0]  wmask;   // Icarus cannot index struct members with a variable

    if (iss_pc !== `RV.rvfi_pc_rdata) begin
        fail("pc", `RV.rvfi_pc_rdata, iss_pc);
        return;
    end
    insn = iss_rom[iss_pc[13:2]];
    if (`RV.rvfi_insn !== insn)
        fail("insn", `RV.rvfi_insn, insn);

    d    = decode(insn);
    rs1v = iss_x[d.rs1];
    rs2v = iss_x[d.rs2];
    if (d.reads_rs1 && `RV.rvfi_rs1_rdata !== rs1v) fail("rs1 operand", `RV.rvfi_rs1_rdata, rs1v);
    if (d.reads_rs2 && `RV.rvfi_rs2_rdata !== rs2v) fail("rs2 operand", `RV.rvfi_rs2_rdata, rs2v);

    // the word a load reads: modelled ROM/RAM, peripherals taken from the DUT
    addr = rs1v + d.imm;
    case (addr[31:30])
        2'd0:    word = iss_rom[addr[13:2]];
        2'd1:    word = iss_ram[addr[13:2]];
        2'd3:    word = `RV.rvfi_mem_rdata;
        default: word = 32'h0;
    endcase
    if (d.load && `RV.rvfi_mem_rdata !== word)
        fail("load raw data", `RV.rvfi_mem_rdata, word);

    e = execute(insn, iss_pc, rs1v, rs2v, word);
    wmask = e.wmask;
    wdata = e.wdata;

    if (`RV.rvfi_pc_wdata !== e.next_pc)
        fail("next pc", `RV.rvfi_pc_wdata, e.next_pc);
    if (`RV.rvfi_rd_we !== e.rd_we)
        fail("rd write enable", {31'h0, `RV.rvfi_rd_we}, {31'h0, e.rd_we});
    else if (e.rd_we) begin
        if (`RV.rvfi_rd_addr !== d.rd)
            fail("rd", {27'h0, `RV.rvfi_rd_addr}, {27'h0, d.rd});
        if (`RV.rvfi_rd_wdata !== e.rd_wdata && !(e.mem_read && e.misaligned))
            fail("rd value", `RV.rvfi_rd_wdata, e.rd_wdata);
    end
    if (`RV.rvfi_mem_wmask !== e.wmask)
        fail("store mask", {28'h0, `RV.rvfi_mem_wmask}, {28'h0, e.wmask});
    if ((e.mem_read || e.mem_write) && `RV.rvfi_mem_addr !== e.mem_addr)
        fail("mem addr", `RV.rvfi_mem_addr, e.mem_addr);
    for (int b = 0; b < 4; b++)
        if (wmask[b] && `RV.rvfi_mem_wdata[8*b +: 8] !== wdata[8*b +: 8])
            fail("store data", `RV.rvfi_mem_wdata, wdata);

    if (trace)
        $display("%8d  %08h  %08h  %s x%0d=%08h%s", cycles, iss_pc, insn,
                 e.rd_we ? "W" : " ", d.rd, e.rd_wdata,
                 e.wmask != 0 ? $sformatf("  M[%08h]<=%08h/%b", e.mem_addr, e.wdata, e.wmask) : "");

    // update the model
    if (e.rd_we) iss_x[d.rd] = e.rd_wdata;
    if (e.wmask != 0) begin
        if (e.mem_addr[31:30] == 2'd1)
            for (int b = 0; b < 4; b++)
                if (wmask[b]) iss_ram[e.mem_addr[13:2]][8*b +: 8] = wdata[8*b +: 8];
        if ((e.mem_addr & `IO_DEV_MASK) == `SIM_PUTC_ADDR && wmask[0])
            $write("%c", wdata[7:0]);
        if ((e.mem_addr & `IO_DEV_MASK) == `SIM_EXIT_ADDR && e.wmask == 4'hF) begin
            exit_code = e.wdata;
            done = 1;
        end
    end
    iss_pc = e.next_pc;
endtask

// ------------------------------------------------------------ run control
initial begin
    if (!$value$plusargs("ROM=%s", rom_file)) rom_file = "rom.mem";
    if (!$value$plusargs("RAM=%s", ram_file)) ram_file = "ram.mem";
    if (!$value$plusargs("MAX_CYCLES=%d", max_cycles)) max_cycles = 2000000;
    trace = $test$plusargs("TRACE");
    if ($value$plusargs("BTNS=%h", btns)) ;
    if ($value$plusargs("VCD=%s", vcd_file)) begin
        $dumpfile(vcd_file);
        $dumpvars(0, cpu_tb);
    end

    for (int i = 0; i < 32; i++) iss_x[i] = 32'h0;
    for (int i = 0; i < MEM_WORDS; i++) begin
        iss_rom[i] = 32'h0;
        iss_ram[i] = 32'h0;
    end
    iss_pc = 32'h0;

    // let the memories' own initial blocks run, then load the test images
    #1;
    $readmemh(rom_file, iss_rom);
    $readmemh(ram_file, iss_ram);
    $readmemh(rom_file, dut.core1.rom1.mem_q);
    $readmemh(ram_file, dut.core1.ram1.mem_q);

    repeat (3) @(posedge clk);
    #1 rst = 0;
end

always @(posedge clk) begin
    if (!rst && !done) begin
        cycles++;
        if (`RV.u_backend.stall_id) stalls++;
        if (`RV.resolve_valid) resolves++;
        if (!`RV.fq_valid) fq_empty++;
        if (`RV.rvfi_valid) begin
            retired++;
            idle = 0;
            check_retire();
        end else begin
            idle++;
        end

        if (errors > 0) begin
            $display("FAIL: %s: lockstep mismatch after %0d instructions", rom_file, retired);
            $finish;
        end
        if (idle > 100) begin
            $display("FAIL: %s: no instruction retired for 100 cycles (pc=%08h)", rom_file, iss_pc);
            $finish;
        end
        if (cycles >= max_cycles) begin
            $display("FAIL: %s: timeout after %0d cycles", rom_file, cycles);
            $finish;
        end
    end
end

always @(posedge clk) begin
    if (done) begin
        $display("cycles=%0d retired=%0d CPI=%0.3f load-use stalls=%0d branch/jalr=%0d fq-empty=%0d",
                 cycles, retired, real'(cycles) / real'(retired), stalls, resolves, fq_empty);
        if (exit_code == 32'h1)
            $display("PASS: %s", rom_file);
        else
            $display("FAIL: %s: program reported failure code %0d", rom_file, exit_code >> 1);
        $finish;
    end
end

endmodule
