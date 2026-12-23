# RV32-CPU

## Overview

> This project is still a WIP. Gradually adding functionality...

Simple RV32 core targetted at the Xilinx Basys3 FPGA. The aim is to have a lightweight core that complies with rv32i. Following that it should be able to use custom peripherals such as a mouse driver and VGA driver. The firmware is written in C99.

## Requirements

- [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) for the open-source HDL flow

- riscv C compiler: riscv64-unknown-elf-gcc

- Some form of linux to use the riscv toolchain, if on windows use WSL or MSYS. Vivado works on either (Windows or Linux) but the firmware toolchain requires Linux to cross-compile for the core.

- Python 3.8+ 

- A lot of patience

## Quick Start

### Compile

- Create memory images (`mem/rom.mem`, `mem/ram.mem`) by compiling the firmware:

```sh
./scripts/build-fw.sh
```

The default firmware test is `vga_test`. Select another test by passing its name without the `.c` extension:

```sh
./scripts/build-fw.sh <test-name>
```

Tests are stored in `fw/test/`, while reusable firmware functions are stored in `fw/src/`.
`main`'s return value is reported to the simulator by `crt0` (0 = pass).

### FPGA

The scripts target the Basys 3's `xc7a35tcpg236-1`. Initialise submodules and
install the pinned Linux x64 OSS CAD Suite release:

```sh
git submodule update --init --recursive
./scripts/install-oss-cad-suite.sh
./scripts/check-tools.sh
```

The suite is installed outside Git tracking at `ext/oss-cad-suite`; scripts
prefer it automatically. Set `OSS_CAD_SUITE` to use a different installation.

Useful commands are:

```sh
./scripts/build-fw.sh vga_test  # firmware and memory images
./scripts/sim.sh top_tb         # Icarus simulation
./scripts/cpu-test.sh           # lockstep CPU tests (see Verification)
./scripts/formal.sh             # formal proofs of every pipeline stage
./scripts/lint.sh               # Verilator lint
./scripts/synth.sh              # Yosys synthesis, produces build/top.json
./scripts/bitstream.sh          # nextpnr-xilinx + Project X-Ray bitstream
./scripts/program.sh            # configure a connected Basys 3
```

`bitstream.sh` needs the XC7 chip database from the suite/Project X-Ray. Set
`CHIPDB` explicitly if it is not exported by your OSS CAD Suite environment.

#### Vivado (timing sign-off)

nextpnr-xilinx timing is approximate. Use Vivado for timing analysis and the
release bitstream:

```sh
./scripts/vivado.sh synth            # synthesis + post-synth reports
./scripts/vivado.sh impl             # + place/route, timing, utilisation, power
./scripts/vivado.sh bit vga_test     # + bitstream for firmware fw/test/vga_test.c
```

The flow is non-project batch Tcl (`scripts/vivado/build.tcl`). It sources the
newest `/tools/Xilinx/Vivado/*/settings64.sh` (override with
`VIVADO_SETTINGS`). Reports and checkpoints go to `build/vivado/`, and the
script prints `TIMING: WNS=… WHS=…`. Start with
`post_route_timing_summary.rpt` and `post_route_timing_paths.rpt`.



## Architecture

In-order RV32I core with a decoupled frontend and backend (`rtl/cpu.sv`).
The block diagram, [`docs/block_diagram.svg`](docs/block_diagram.svg),
shows the module hierarchy and the datapath:

- **Boxes:** each instance is a box nested inside its parent. A dashed box is
  a module's own registers and logic, such as issue's ID/EX register.
- **Arrows:** every connection between boxes, traced bit by bit through the
  hierarchy. Each arrow is labelled with the driving signals and the total
  bit count. Thickness grows with width, dashed arrows are 1-bit controls,
  and hovering shows every signal.
- **How it is made:** `scripts/gen_block_diagram.py` generates it from the
  Yosys netlist of `rtl/*.sv`. Rerun the script after changing modules,
  instances or connections. `cpu-test.sh` and `lint.sh` warn when the
  diagram is out of date.

![Module hierarchy](docs/block_diagram.svg)


```
 FRONTEND (frontend.sv)                       BACKEND (backend.sv)
 fetch ──► fetch_queue ══ fq {pc,instr} ══►  issue ─► EX ─► MEM ─► WB
   ▲         (4 entries, valid/ready)                  │
   └──────────── resolve {taken, target} ◄─────────────┘
```

| Part | Module | Notes |
|---|---|---|
| Fetch | `fetch` + `rom` | Fetches in program order with no prediction. A JAL's target is exact, so fetch redirects itself (1 bubble). After a branch or JALR it stops and waits for the backend (3 bubbles, taken or not). Nothing is ever fetched speculatively, so nothing is ever flushed. |
| Fetch queue | `fetch_queue` | 4-entry FIFO of `{pc, instr}`. Backend stalls only move its read pointer, and fetch sees a registered full flag. |
| Issue | `issue` (`control_unit`, `reg_file`) | Decode, register read (with write-through) and the load-use wait. A consumer waits 2 cycles behind a load, or 1 cycle if one instruction separates them. |
| EX | `execute` (`alu`, `alu_control`) | Forwards ALU results from the EX/MEM and MEM/WB registers. Resolves branches and JALR, and sends `{taken, target}` to fetch. |
| MEM | `mem_access` | Byte enables and store-data placement for `SB`/`SH`/`SW`. |
| WB | `write_back` | Load byte/half selection and sign/zero extension. Load data goes only to the register file and is never forwarded. |

Every signal from the backend into the frontend is registered before it is
used, and the ROM address only depends on registers and the `pc+4` adder.
Load data from the RAM goes into the register file and never reaches the EX
forwarding muxes. These rules keep the core at 100 MHz (see Known
Limitations for timing and CPI).

Memory map (`scripts/gen_reg_map.py` generates `rtl/headers/reg_map.vh` and `fw/include/reg_map.h`):

| Address | Region |
|---|---|
| `0x0000_0000` | 16 KiB ROM: code, and read-only data through a second read port |
| `0x4000_0000` | 16 KiB RAM with byte writes |
| `0x8000_0000` | unmapped (reads 0, writes ignored) |
| `0xC000_0000` | VGA pixel write (`{colour, y<<1, x<<1}`, full-word stores) |
| `0xC000_0010` | LEDs, read/write |
| `0xC000_0020` | buttons, read |
| `0xC000_0030` | cycle counter (clock cycles since reset), read |
| `0xC000_00E0` | simulation console: a stored byte is printed; the hardware ignores it |
| `0xC000_00F0` | simulation exit (1 = pass), ignored by the hardware |

Each I/O device decodes its whole 16-byte window.

## Verification

Simulation and formal share one RV32I specification,
`formal/rv32_spec_pkg.sv` (decode, the architectural effect of each
instruction, load/store formatting, and the pipeline-register contracts). All
formal checkers live in `formal/checkers.sv` and are attached to the RTL with
`bind`.

### Lockstep simulation

`sim/cpu_tb.sv` simulates the whole system (`top`) and replays every retired
instruction on the reference model (`rv32_spec_pkg::execute`). It compares the
PC, next PC, instruction, source operands, register write, store
address/mask/data and load data on every instruction.

```sh
./scripts/cpu-test.sh                 # everything below
./scripts/cpu-test.sh hazard          # one directed test from sim/tests/
./scripts/cpu-test.sh fw:alu_test     # a firmware test from fw/test/
./scripts/cpu-test.sh random:42       # a generated random program (seed 42)
./scripts/cpu-test.sh --trace jump    # print every retired instruction
./scripts/cpu-test.sh --verilator     # Verilator, with the formal checkers asserting too
```

- `sim/tests/*.S`: directed tests with self-checked expected values (ALU, branches,
  jumps, loads/stores, hazards, I/O).
- `fw:<name>`: C firmware built with `build-fw.sh`.
  `fw:vga_test` (~1.4M instructions) is not in the default set.
- `random:<seed>`: `scripts/gen_random_test.py` programs that are dense in hazards,
  branches, jumps and loads/stores, checked only by the reference model.
  `RANDOM_SEEDS=N` sets how many seeds run by default.

Icarus (the default) has no `bind`. With `--verilator` the formal checkers
are compiled in and every assertion is also checked on each simulated cycle.

### Formal

`scripts/formal.sh [task ...]` runs `formal/stages.sby` with SymbiYosys and
the yosys-slang frontend (both in OSS CAD Suite):

| Task | Mode | What is proved |
|---|---|---|
| `fetch` | prove | Pushed packets follow program order: +4, JAL target, or the resolved branch/JALR outcome. Nothing is pushed while waiting. The ROM word matches the packet's pc. No unnecessary fetch bubbles. |
| `fetch_queue` | prove | FIFO: an arbitrary pushed packet comes out unchanged and in order; no overflow |
| `issue` | prove | Load-use wait (load in EX or MEM), valid/ready and bubbles. ID/EX satisfies `id_ex_ok` (the controls the spec decode implies). |
| `reg_file` | prove | read/write/write-through for an arbitrary register, x0 |
| `execute` | prove | Forwarding, the result of every instruction (ALU and ALU control included), and branch/JALR resolve `{taken, target}`. EX/MEM satisfies `ex_mem_ok`. |
| `mem_access` | prove | byte enables, store data lanes, misaligned handling; MEM/WB satisfies `mem_wb_ok` |
| `write_back` | prove | load selection / extension, register write port |
| `<stage>_cover` | cover | the stage's cover points are reachable under its assumptions (vacuity check) |
| `cpu` | BMC, depth 10 | Any program: every retired instruction matches `rv32_spec_pkg::execute`; operands match the last value written to each register; PC chain; the core never goes 8 cycles without retiring; load data is never forwarded (`backend_chk`). |
| `cpu_cover` | cover | Taken branches, JALR, loads, stores and 6 retirements are reachable |

Stages are linked by contracts (assume-guarantee). Each stage assumes the
contract on its input register and asserts the contract on its output register.
Fetch pushes only when the queue isn't full. The backend resolves only the
branch that fetch is waiting for. That second contract is checked only by
the bounded `cpu` run.
The producing stage's unbounded proof discharges each assumption. In the `cpu` task every
checker is active at once.

The stage proofs and covers take seconds each. The `cpu` BMC takes about 3
minutes. Depth 10 covers the first ~6 retired instructions after reset, which
spans every forwarding distance, the load-use stall and branch/jump flushes.
Raise `bmc: depth` in `formal/stages.sby` for a deeper (slower) check.

The SBY script is generated from the task name, and the RTL is read as
`rtl/*.sv`, so new RTL files need no list update. yosys-slang is required
because the built-in Yosys frontend supports neither `bind` nor clocked
concurrent assertions. Checkers therefore use clocked immediate
`assert`/`assume` with `$past`. This style also runs in Verilator.

## Benchmark: CoreMark

SPEC CPU can't run on this core. It is licensed, needs an operating system
and libc, and uses working sets of hundreds of MB, while this board has
16 KiB each of ROM and RAM. The standard benchmark for a core of this size
is [EEMBC CoreMark](https://github.com/eembc/coremark):

```sh
./scripts/cpu-test.sh --verilator coremark      # 10 iterations, ~1 min, formal checkers asserting too
./scripts/cpu-test.sh coremark:1                # 1 iteration, Icarus (~2 min)
```

- `scripts/build-coremark.sh` fetches CoreMark at a pinned commit into
  `ext/coremark/` (not tracked) and builds it unmodified with the port in
  `fw/coremark/`. The image is about 14.8 KB of the 16 KB ROM.
  - `core_portme.*`: timer = the cycle counter, console = the simulation console.
  - `rv32i_rt.S`: `__mulsi3`/`__divsi3`/... and `mem*`. The toolchain has no
    RV32I libgcc.
- The run executes under full lockstep checking. It passes only if
  CoreMark's own CRCs (seed, list, matrix, state) match the reference values
  for the 2K performance run.
- **Result: 0.707 CoreMark/MHz** (GCC 15.2, `-O2 -march=rv32i`, 100 MHz core,
  CPI ≈ 1.95). For reference, a single-issue RV32IM core usually scores
  2–3 CoreMark/MHz. The gap comes from:
  - no M extension: multiplies are software loops;
  - no branch prediction: about 29% of retired instructions are branches or
    JALR, each costing 3 bubbles;
  - the 2-cycle load-use wait.
- This is a simulated run, not a reportable score. EEMBC's run rules require
  at least 10 s of execution, so CoreMark itself prints "Errors detected".

## Known Limitations

- No traps, interrupts or CSRs: `ECALL`, `EBREAK`, `CSR*` and illegal
  instructions execute as NOPs, and `FENCE` is a NOP (single hart, no caches).
- Misaligned accesses are not supported: a misaligned store is dropped, a
  misaligned load returns rotated data, and a jump or branch to an address that
  is not word-aligned fetches the containing word.
- The VGA resolution is fixed in hardware (800x600 output from a 400x300
  frame buffer, 8-bit colour). `vga_display_init` rejects any other mode.
- The register file is zeroed at FPGA configuration but not by `rst`.
- **Timing at 100 MHz:** met, but with little margin. Vivado 2024.2 gives
  WNS +0.09 ns, WHS +0.06 ns; results vary by about 0.2 ns between runs.
  The worst paths are VGA pixel stores (EX/MEM store data → frame-buffer
  bounds check → BRAM enable) and EX forwarding → ALU → EX/MEM. The earlier
  5-stage design failed by −3 to −4 ns, because RAM data → forwarding →
  branch compare → redirect → ROM address all happened in one cycle.
- **CPI is about 1.6** (random programs; 1.55 for `vga_test`), up from about
  1.2 in the 5-stage design. This is the cost of not predicting: every branch
  and JALR costs 3 bubbles, and a load-use wait is 2 cycles. The next steps
  are a static or BTB predictor in `fetch` (the backend would then need a
  flush) and loads that return data a cycle earlier.

## Notes

VGA Timings are taken from this website: [VGA Signal Timings](http://www.tinyvga.com/vga-timing)
