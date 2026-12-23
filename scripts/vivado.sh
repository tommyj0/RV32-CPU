#!/usr/bin/env bash
# Synthesis, implementation and timing analysis with Vivado (batch, non-project).
#
# Usage: ./scripts/vivado.sh [synth|impl|bit] [firmware-test]
#   synth  synthesis only, post-synthesis reports
#   impl   synthesis + place & route + timing reports (default)
#   bit    impl + bitstream (build/vivado/top.bit)
# The ROM is initialised from mem/rom.mem; firmware-test (default vga_test)
# is built first when mem/rom.mem is missing or a test name is given.
# Reports go to build/vivado/.  Set VIVADO_SETTINGS to use another install.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"

stage="${1:-impl}"
case "$stage" in synth|impl|bit) ;; *) echo "usage: $0 [synth|impl|bit] [firmware-test]" >&2; exit 2 ;; esac

settings="${VIVADO_SETTINGS:-$(ls -d /tools/Xilinx/Vivado/*/settings64.sh 2>/dev/null | sort -V | tail -1)}"
[[ -f "$settings" ]] || { echo "error: Vivado settings64.sh not found; set VIVADO_SETTINGS" >&2; exit 127; }
# shellcheck disable=SC1090
source "$settings"
need_tool vivado

prepare_build_dirs
if [[ -n "${2:-}" || ! -f "$MEM_DIR/rom.mem" ]]; then
    "$SCRIPT_DIR/build-fw.sh" "${2:-vga_test}"
fi

out="$BUILD_DIR/vivado"
mkdir -p "$out"
cd "$out"
vivado -mode batch -nojournal -log "$out/vivado.log" \
    -source "$SCRIPT_DIR/vivado/build.tcl" -tclargs "$ROOT_DIR" "$out" "$stage"

echo "----"
grep -E "^TIMING:" "$out/vivado.log" || true
grep -m1 -A12 "Design Timing Summary" "$out/post_$([[ $stage == synth ]] && echo synth || echo route)_timing_summary.rpt" 2>/dev/null \
    | sed -n '/WNS/,$p' | head -4 || true
echo "Reports: ${out#"$ROOT_DIR"/}/"
