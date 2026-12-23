#!/usr/bin/env bash
# Lint the synthesizable RTL with Verilator.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"
need_tool verilator
prepare_build_dirs
mapfile -t sources < <(rtl_sources)
python3 "$SCRIPT_DIR/gen_block_diagram.py" --check \
    || echo "warning: docs/block_diagram.svg does not match rtl/ (run scripts/gen_block_diagram.py)" >&2

verilator --lint-only --sv --top-module top -Wall -Wno-fatal \
    -I"$ROOT_DIR/rtl/headers" -I"$MEM_DIR" "${sources[@]}" >> lint.log
