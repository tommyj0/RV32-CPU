# Restructuring RV32-CPU into a Frontend / Backend Microarchitecture

> **Status (implemented):** the core now has this split, in a simpler form than
> the one proposed below. It has no branch prediction (fetch stops at every
> branch/JALR), no `uop_t` package, and no subdirectories. See `rtl/frontend.sv`,
> `rtl/fetch.sv`, `rtl/fetch_queue.sv`, `rtl/backend.sv`, `rtl/issue.sv` and the
> README's Architecture section. The predictor (§2 BPU, phase 4) and the
> redirect/flush path it needs are what remain.

This note shows how the current 5-stage core (`rtl/cpu.sv`) could be reorganised
into the **decoupled frontend / backend** split that modern cores use (Rocket,
BOOM, CVA6, Ibex to a lesser degree, and every Arm/x86 core): a frontend that
*predicts and delivers instructions*, a backend that *decodes, schedules,
executes and retires them*, and a narrow, well-defined interface between them.

It stays realistic for the Basys 3 (`xc7a35t`, ~20k LUTs, 50 BRAM36): the
recommended end-state is an in-order, decoupled, branch-predicting core. An
out-of-order backend is sketched as an optional last phase.

---

## 1. Where the design is today

```
          rom (sync BRAM)
             │
  instr_fetch ──► decode ─────────► execute ──► mem_access ──► write_back
   (PC only)      (regfile, ctrl,   (ALU,        (pipe regs)     (mux)
                   imm gen, ALL      branch
                   hazard logic)     target)
                     ▲                                           │
                     └───────────── regfile write ───────────────┘
```

Properties that the new structure needs to change:

| Today | Consequence |
|---|---|
| Fetch is just a PC register; the instruction arrives from `rom` one cycle later with no PC/valid travelling with it | The PC seen by decode (`PC_if_id_q`) and the instruction (`rom_rdata_i`) belong to different cycles; stalls/flushes can't kill an in-flight fetch |
| All hazard handling lives in `decode.sv` as history shift-registers (`written_regs_q`, `jumps_q`) | Stalls up to 4 cycles on *any* RAW dependency and 6 cycles after *every* branch/jump; no forwarding |
| Control signals are a loose bundle of ~10 `ctrl_*` wires hand-threaded through each stage module | Adding an instruction means editing 4–5 port lists; easy to drop one (e.g. `PC_branch_mem_if_i = 0`) |
| Branch target is computed in EX but taken in MEM, and is hard-wired to 0 | Branches and jumps don't actually redirect |
| Memories are single-cycle fixed latency (`ram_access` mux, TODO in `core.sv`) | No way to stall on a slow bus / VGA / future cache |

### Bugs found while reading

> **Status:** all nine are fixed in the current RTL. The table above describes the
> design *before* those fixes: forwarding, the one-cycle load-use stall, EX-stage
> branch resolution and fetch/ROM alignment are in place now, and are covered by
> `scripts/cpu-test.sh` and `scripts/formal.sh` (see the README).


1. `cpu.sv:22` — `PC_branch_mem_if_i` is tied to 0; branch target never reaches fetch.
2. `execute.sv` — `Next_PC_sum = PC + (imm << 1)`; the B/J immediates already have bit 0 = 0, so the target is doubled.
3. `decode.sv` — `stall_out_q = Next_stall;` is a blocking assignment in a clocked block.
4. `decode.sv` — `Next_jumps[j+1]` loop runs `j < JUMPS_BUF_LEN`, writing one past the array.
5. `control_unit.sv` sets `alu_op = 2'b11` for `MATHI`, but `alu_control.sv` only decodes `2'b10` (`ALU_OP_MATH`) → I-type ALU ops produce `X`.
6. `alu_control.sv` only uses `funct7[5]` for shifts, so R-type `SUB` executes as `ADD`.
7. `alu.sv` — `SLT` and `SLTU` are both unsigned compares.
8. Branches only look at `zero` → only `BEQ` works; `funct3` is ignored. JAL/JALR never write `PC+4`; AUIPC/LUI use `rs1`/`x0` via the ALU rather than PC/0.
9. Loads/stores ignore `funct3` (no byte/half, no sign-extension).

---

## 2. Target structure

```
 ┌──────────────────────── FRONTEND ─────────────────────────┐        ┌─────────────────────────── BACKEND ─────────────────────────────┐
 │                                                           │        │                                                                 │
 │  ┌────────┐   ┌──────────┐   ┌─────────┐   ┌───────────┐  │ fetch  │  ┌────────┐  ┌──────────────┐  ┌───────────┐  ┌──────┐  ┌────┐  │
 │  │ PC gen │──►│  IMEM    │──►│predecode│──►│  Fetch    │──┼─packet─┼─►│ Decode │─►│ Issue        │─►│ Execute   │─►│ LSU  │─►│ WB │  │
 │  │ (F0)   │   │ (F1,BRAM)│   │ (F2)    │   │  Queue    │  │valid/  │  │ → uop  │  │ scoreboard + │  │ ALU / BRU │  │      │  │    │  │
 │  └───▲────┘   └──────────┘   └─────────┘   │ (FIFO x4) │  │ready   │  └────────┘  │ regfile read │  │ / AGU     │  └──────┘  └─┬──┘  │
 │      │  ▲                                  └───────────┘  │        │              └──────▲───────┘  └─────┬─────┘              │     │
 │      │  │ ┌──────────────┐                                │        │                     └── bypass ───────┴──────────────────┘     │
 │      │  └─│ BTB + BHT    │◄───── predictor update ────────┼────────┼──────────────────────────────── BRU                            │
 │      │    └──────────────┘                                │        │                                                                 │
 │      └───────────────────────── redirect {valid, pc} ◄────┼────────┼──────────────────────────────── BRU (mispredict / jump)         │
 └───────────────────────────────────────────────────────────┘        └─────────────────────────────────────────────────────────────────┘
```

**Frontend job:** produce a stream of `{pc, instr, predicted_next_pc}` as fast as
possible, guessing control flow. It knows nothing about registers.

**Backend job:** consume that stream, turn each instruction into a *micro-op*
(`uop_t`), resolve hazards, execute, and tell the frontend when it guessed wrong.

**The contract between them** is just two things:

- a **fetch packet** channel, frontend → backend, with `valid`/`ready` back-pressure;
- a **redirect** channel, backend → frontend: `{valid, target_pc}` plus a
  predictor-update record.

Everything else — BRAM latency, branch prediction, forwarding, stalls on slow I/O —
becomes a local concern of one side.

---

## 3. Proposed file layout

```
rtl/
  pkg/
    rv32_pkg.sv          # opcodes, enums, fetch_pkt_t, uop_t, redirect_t  (replaces headers/*.vh)
  frontend/
    frontend.sv          # wraps the below
    pc_gen.sv            # next-PC select: redirect > prediction > pc+4       (from instr_fetch.sv)
    bpu.sv               # BTB + 2-bit BHT (phase 4)
    fetch_queue.sv       # small FIFO, decouples frontend from backend stalls
  backend/
    backend.sv           # wraps the below
    decoder.sv           # instr -> uop_t                                    (from decode.sv + control_unit.sv + alu_control.sv)
    issue.sv             # scoreboard, operand read, stall/flush             (replaces history buffers in decode.sv)
    reg_file.sv          # unchanged, + write-through bypass
    alu.sv               # unchanged (fix SLT)
    bru.sv               # branch compare + target + mispredict detect       (new; out of execute.sv)
    lsu.sv               # AGU, byte enables, sign-ext, req/rsp to dmem       (from mem_access.sv)
    writeback.sv         #                                                    (from write_back.sv)
  mem/
    imem.sv  dmem.sv     # rom.sv / ram.sv with req/valid/ready ports
  soc/
    core.sv              # frontend + backend + memories + bus decode
    top.sv               # unchanged
```

Existing modules map almost 1:1, so this can be done incrementally (§6).

---

## 4. Interfaces (the important part)

A single package replaces the `ctrl_*` wire bundles. Every pipeline register in
the backend becomes `uop_t` + a `valid` bit, so adding an instruction touches only
the decoder and the unit that executes it.

```systemverilog
package rv32_pkg;

  // ---------- frontend -> backend ----------
  typedef struct packed {
    logic [31:0] pc;
    logic [31:0] instr;
    logic        pred_taken;
    logic [31:0] pred_target;   // what the frontend fetched next
  } fetch_pkt_t;

  // ---------- backend -> frontend ----------
  typedef struct packed {
    logic        valid;         // flush frontend and restart at `pc`
    logic [31:0] pc;
  } redirect_t;

  typedef struct packed {
    logic        valid;         // a branch/jump resolved this cycle
    logic [31:0] pc;            // address of the branch
    logic        taken;
    logic [31:0] target;
    logic        is_jump;
  } bpu_update_t;

  // ---------- backend internal ----------
  typedef enum logic [1:0] { FU_ALU, FU_BRU, FU_LSU } fu_e;
  typedef enum logic [1:0] { A_RS1, A_PC, A_ZERO }    src_a_e;
  typedef enum logic [1:0] { B_RS2, B_IMM, B_FOUR }   src_b_e;
  typedef enum logic [3:0] { ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU,
                             ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR,  ALU_AND } alu_op_e;
  typedef enum logic [2:0] { BR_EQ, BR_NE, BR_LT, BR_GE, BR_LTU, BR_GEU,
                             BR_JAL, BR_JALR } br_op_e;
  typedef enum logic [3:0] { MEM_NONE, MEM_LB, MEM_LH, MEM_LW, MEM_LBU, MEM_LHU,
                             MEM_SB,   MEM_SH, MEM_SW } mem_op_e;

  typedef struct packed {
    logic [31:0] pc;
    logic [4:0]  rs1, rs2, rd;
    logic        rs1_en, rs2_en, rd_en;
    logic [31:0] imm;
    fu_e         fu;
    src_a_e      src_a;
    src_b_e      src_b;
    alu_op_e     alu_op;
    br_op_e      br_op;
    mem_op_e     mem_op;
    logic        pred_taken;
    logic [31:0] pred_target;
    logic        illegal;
  } uop_t;

endpackage
```

The `src_a`/`src_b` selectors make the awkward instructions fall out naturally,
which fixes bug 8 for free:

| Instr | `src_a` | `src_b` | `alu_op` | notes |
|---|---|---|---|---|
| `LUI`   | `A_ZERO` | `B_IMM`  | ADD | |
| `AUIPC` | `A_PC`   | `B_IMM`  | ADD | |
| `JAL`   | `A_PC`   | `B_FOUR` | ADD | rd = pc+4; BRU computes `pc+imm` |
| `JALR`  | `A_PC`   | `B_FOUR` | ADD | rd = pc+4; BRU computes `(rs1+imm)&~1` |
| `Bxx`   | —        | —        | —   | `rd_en=0`; BRU compares rs1/rs2 by `br_op` |

### core.sv becomes a wiring diagram

```systemverilog
fetch_pkt_t  fq_pkt;
logic        fq_valid, fq_ready;
redirect_t   redirect;
bpu_update_t bpu_upd;

frontend u_fe (
  .clk, .rst,
  .imem_req_o, .imem_addr_o, .imem_rvalid_i, .imem_rdata_i,
  .pkt_o(fq_pkt), .pkt_valid_o(fq_valid), .pkt_ready_i(fq_ready),
  .redirect_i(redirect), .bpu_update_i(bpu_upd)
);

backend u_be (
  .clk, .rst,
  .pkt_i(fq_pkt), .pkt_valid_i(fq_valid), .pkt_ready_o(fq_ready),
  .redirect_o(redirect), .bpu_update_o(bpu_upd),
  .dmem_req_o, .dmem_we_o, .dmem_be_o, .dmem_addr_o, .dmem_wdata_o,
  .dmem_rvalid_i, .dmem_rdata_i
);
```

---

## 5. What each side does internally

### Frontend

```
cycle   F0 (pc_gen)          F1 (BRAM read)            F2 (queue write)
        pc_q ──► imem.addr   f1_pc_q, f1_valid_q        rdata + f1_pc ──► fetch_queue
                 bpu lookup  f1_pred_q
```

- **PC travels with the request.** `F1` registers `{pc, valid, prediction}` in the
  same cycle the BRAM registers its read, so they reach `F2` together. This fixes
  the PC/instruction misalignment in today's `instr_fetch` + `rom`.
- **Next-PC priority:** `redirect.valid ? redirect.pc : bpu_hit ? bpu_target : pc+4`.
- **Flush:** on `redirect.valid`, clear `f1_valid_q` and the fetch queue. No
  history counters needed — killing is just clearing valid bits.
- **Back-pressure:** stop advancing `pc_q` when the queue is (almost) full.
  The backend never stalls the PC directly any more; it just deasserts `ready`.

Fetch queue (the decoupling buffer — 4 entries is plenty here, LUTRAM-cheap):

```systemverilog
module fetch_queue #(parameter int DEPTH = 4) (
  input  logic clk, rst, flush_i,
  input  rv32_pkg::fetch_pkt_t in_pkt_i,  input  logic in_valid_i,  output logic in_ready_o,
  output rv32_pkg::fetch_pkt_t out_pkt_o, output logic out_valid_o, input  logic out_ready_i
);
  localparam int AW = $clog2(DEPTH);
  rv32_pkg::fetch_pkt_t mem_q [DEPTH];
  logic [AW:0] wr_q, rd_q;

  wire full  = (wr_q[AW] != rd_q[AW]) && (wr_q[AW-1:0] == rd_q[AW-1:0]);
  wire empty = (wr_q == rd_q);

  assign in_ready_o  = !full;
  assign out_valid_o = !empty;
  assign out_pkt_o   = mem_q[rd_q[AW-1:0]];

  always_ff @(posedge clk) begin
    if (rst || flush_i) begin
      wr_q <= '0; rd_q <= '0;
    end else begin
      if (in_valid_i  && in_ready_o)  begin mem_q[wr_q[AW-1:0]] <= in_pkt_i; wr_q <= wr_q + 1; end
      if (out_valid_o && out_ready_i) rd_q <= rd_q + 1;
    end
  end
endmodule
```

Branch prediction (phase 4): a 32–64 entry direct-mapped BTB (tag, target,
`is_jump`) plus a 2-bit counter table indexed by `pc[7:2]`. Updated from
`bpu_update_t`. Costs a few hundred LUTs or one BRAM.

### Backend

```
  ID (decoder)  →  IS (issue: scoreboard + regfile read)  →  EX (ALU|BRU|AGU)  →  MEM (LSU)  →  WB
```

- **Decoder** is pure combinational `instr → uop_t`; it absorbs
  `control_unit.sv`, `alu_control.sv` and the immediate generator from `decode.sv`.
- **Issue** replaces `written_regs_q`/`jumps_q` with a **scoreboard**: one
  pending bit per architectural register, set when a writer issues, cleared at
  writeback. Combined with a **bypass network** (EX→IS, MEM→IS, WB→IS) the only
  remaining data stall is load-use (1 cycle):

  ```systemverilog
  logic [31:1] busy_q;   // register has an in-flight writer not yet bypassable

  wire rs1_hazard = is_uop.rs1_en && busy_q[is_uop.rs1] && !bypass_hit_rs1;
  wire rs2_hazard = is_uop.rs2_en && busy_q[is_uop.rs2] && !bypass_hit_rs2;
  wire is_stall   = is_valid && (rs1_hazard || rs2_hazard || !fu_ready[is_uop.fu]);
  ```

  (For a strictly in-order single-issue pipe you can equivalently compare
  `rs1/rs2` against `rd` of the EX/MEM/WB uops; the scoreboard form is what
  scales to multi-cycle units like a MUL/DIV and to dual issue.)
- **BRU** resolves *all* control flow in EX: computes the real next PC, compares
  it with `uop.pred_target`, and on mismatch asserts `redirect` and flushes the
  younger uops in ID/IS. Mispredict penalty ≈ 3 cycles; correctly predicted
  branches cost 0. Today every branch costs 6.
- **LSU** takes `mem_op`, generates byte enables / alignment / sign extension,
  and talks to `dmem` and the I/O bus through `req`/`rvalid`. If the response is
  late (VGA memory, a future cache) it just holds the MEM stage — which also
  resolves the `ram_access` "should be delayed by a cycle" TODO in `core.sv`.
- **Pipeline registers** are uniform: `{valid, uop_t, operands, result}` with a
  `stall`/`flush` per stage. Flush = clear `valid`; there is no NOP injection
  (`STALL_INSTRUCTION`) any more.

---

## 6. Migration plan (each step keeps the core runnable)

| Phase | Change | Deletes | Gate before moving on |
|---|---|---|---|
| **0** | ~~Fix bugs 1–9; add a self-checking test suite and fill in `sim/cpu_tb.sv`~~ (done: lockstep tests and per-stage formal) | — | — |
| **1** | Add `rv32_pkg.sv`; write `decoder.sv` producing `uop_t`; thread `uop_t` through EX/MEM/WB in place of `ctrl_*` wires | `control_unit.sv`, `alu_control.sv`, imm-gen in `decode.sv`, `headers/*.vh` | same tests |
| **2** | Split frontend: `pc_gen` + `F1` valid/PC register + `fetch_queue`; static not-taken; BRU in EX drives `redirect` | `instr_fetch.sv`, `jumps_q` buffer | same tests, branch penalty now 3 cycles |
| **3** | `issue.sv` with scoreboard + bypass | `written_regs_q`, NOP-injection stall | same tests; CPI on a loop benchmark drops sharply |
| **4** | `bpu.sv` (BTB + BHT), `bpu_update_t` from BRU | — | measure mispredict rate with a perf counter |
| **5** | `req`/`rvalid` handshakes on `imem`/`dmem`/bus; LSU stalls on wait-states | `ram_access` mux hack | VGA/IO accesses with wait states work |
| **6** *(optional)* | Add `mcycle`/`minstret` CSRs; M extension as a multi-cycle FU in the scoreboard | — | rv32um |
| **7** *(optional, learning)* | Out-of-order backend: rename table + free list, 8–16 entry ROB, 4–8 entry issue queue, ROB-ordered commit. Frontend is unchanged — that is the payoff of the split | — | — |

Phases 1–3 are the core of the transformation; 4–5 are where the split starts
paying for itself. Phase 7 fits on the 35T for a small configuration but will
roughly 3–5× the LUT count — only worth it as a learning exercise.

### Tooling notes

- `scripts/sim.sh` already passes `-g2012` to Icarus; packed structs, enums and
  packages work there in recent versions, but keep `uop_t` **packed** and avoid
  unpacked arrays of structs in ports. Verilator (`lint.sh`) and Yosys handle
  all of the above.
- Add `rtl/pkg/rv32_pkg.sv` **first** on every tool's file list (Icarus and
  Yosys need packages compiled before their users).
- Keep the per-unit testbenches: `instr_fetch_tb` → `frontend_tb` (drive
  `redirect`, check packet stream), and a `backend_tb` that feeds a hand-built
  `fetch_pkt_t` stream with no memories at all — another payoff of the clean
  interface.
