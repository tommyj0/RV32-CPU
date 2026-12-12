# RV32-CPU

## Overview

> This project is still a WIP. Gradually adding functionality...

Simple RV32 core targetted for the Xilinx Basys3 FPGA. The aim is to have a lightweight core that complies with rv32i. Following that it should be able to use custom peripherals such as a mouse driver and VGA driver. The firmware is written in C99.

## Requirements

- [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) for the open-source HDL flow

- riscv C compiler: riscv64-unknown-elf-gcc

- Some form of linux to use the riscv toolchain, if on windows use WSL or MSYS. Vivado works on either (Windows or Linux) but the firmware toolchain requires Linux to cross-compile for the core.

- Python 3.8+ 

- A lot of patience

## Quick Start

### Compile 

- Create memory files by compiling the firmware:

```sh
./scripts/compile.sh
```

The default firmware test is `vga_test`. Select another test by passing its name without the `.c` extension:

```sh
./scripts/compile.sh <test-name>
```

Tests are stored in `fw/test/`, while reusable firmware functions are stored in `fw/src/`.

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
./scripts/lint.sh               # Verilator lint
./scripts/synth.sh              # Yosys synthesis, produces build/top.json
./scripts/bitstream.sh          # nextpnr-xilinx + Project X-Ray bitstream
./scripts/program.sh            # configure a connected Basys 3
```

`bitstream.sh` needs the XC7 chip database from the suite/Project X-Ray. Set
`CHIPDB` explicitly if it is not exported by your OSS CAD Suite environment.



## Notes

VGA Timings are taken from this website: [VGA Signal Timings](http://www.tinyvga.com/vga-timing)
