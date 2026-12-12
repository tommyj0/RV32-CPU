#!/usr/bin/env bash
# Lint the synthesizable RTL with Verilator.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"
need_tool verilator
prepare_build_dirs
mapfile -t sources < <(rtl_sources)

verilator --lint-only --sv --top-module top -Wall -Wno-fatal \
    -I"$ROOT_DIR/rtl/headers" -I"$MEM_DIR" "${sources[@]}" >> lint.log
