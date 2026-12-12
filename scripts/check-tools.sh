#!/usr/bin/env bash
# Report the OSS CAD Suite tools required by this project.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"

tools=(yosys iverilog vvp verilator gtkwave nextpnr-xilinx fasm2frames xc7frames2bit openFPGALoader)
missing=0
for tool in "${tools[@]}"; do
    if command -v "$tool" >/dev/null 2>&1; then
        printf '%-20s %s\n' "$tool" "$(command -v "$tool")"
    else
        printf '%-20s %s\n' "$tool" 'MISSING'
        missing=1
    fi
done

if ((missing)); then
    echo "Set OSS_CAD_SUITE=/path/to/oss-cad-suite or source its environment file." >&2
    exit 1
fi
