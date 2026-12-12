#!/usr/bin/env bash
# Synthesize the Basys 3 design to a nextpnr-xilinx JSON netlist.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"
need_tool yosys
prepare_build_dirs
[[ -f "$MEM_DIR/rom.mem" && -f "$MEM_DIR/ram.mem" ]] || "$SCRIPT_DIR/build-fw.sh"
mapfile -t sources < <(rtl_sources)

read_cmd="read_verilog -sv -I$ROOT_DIR/rtl/headers -I$MEM_DIR"
for source in "${sources[@]}"; do read_cmd+=" $source"; done

yosys -p "$read_cmd; synth_xilinx -family xc7 -top top; write_json $BUILD_DIR/top.json"
