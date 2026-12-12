#!/usr/bin/env bash
# Compile and run a SystemVerilog testbench with Icarus Verilog.
# Usage: ./scripts/sim.sh [--wave] [top_tb|alu_tb|...] [optional vvp arguments]

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"

tb=""
wave=0
vvp_args=()

while (($#)); do
    case "$1" in
        --wave)
            wave=1
            ;;
        --help|-h)
            echo "Usage: $0 [--wave] [top_tb|alu_tb|...] [optional vvp arguments]"
            exit 0
            ;;
        *)
            if [[ -z "$tb" ]]; then
                tb="$1"
            else
                vvp_args+=("$1")
            fi
            ;;
    esac
    shift
done

tb="${tb:-top_tb}"
tb_file="$ROOT_DIR/sim/$tb.sv"
[[ -f "$tb_file" ]] || { echo "error: testbench not found: $tb_file" >&2; exit 2; }
need_tool iverilog
need_tool vvp
if ((wave)); then
    need_tool gtkwave
fi
prepare_build_dirs

# The top-level bench reads rom.mem and ram.mem.  Generate defaults when absent.
if [[ "$tb" == top_tb && (! -f "$MEM_DIR/rom.mem" || ! -f "$MEM_DIR/ram.mem") ]]; then
    "$SCRIPT_DIR/build-fw.sh"
fi

mapfile -t sources < <(rtl_sources)
output="$BUILD_DIR/${tb}.vvp"
iverilog -g2012 -Wall -s "$tb" -I "$ROOT_DIR/rtl/headers" -I "$MEM_DIR" \
    -o "$output" "${sources[@]}" "$tb_file"
(cd "$MEM_DIR" && vvp "$output" "${vvp_args[@]}")

if ((wave)); then
    vcd_file="$MEM_DIR/${tb}.vcd"
    wave_config="$ROOT_DIR/sim/${tb}.gtkw"
    [[ -s "$vcd_file" ]] || { echo "error: simulation did not produce $vcd_file" >&2; exit 1; }
    if [[ -f "$wave_config" ]]; then
        exec gtkwave "$vcd_file" "$wave_config"
    fi
    exec gtkwave "$vcd_file"
fi
