#!/usr/bin/env bash
# Place, route, and generate a Basys 3 bitstream with OSS CAD Suite.
# Environment overrides: CHIPDB, XRAY_FASM2FRAMES, XRAY_FRAMES2BIT.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"
for tool in nextpnr-xilinx fasm2frames xc7frames2bit; do need_tool "$tool"; done
prepare_build_dirs
"$SCRIPT_DIR/synth.sh"

part="${PART:-xc7a35tcpg236-1}"
chipdb="${CHIPDB:-${CHIPDB_DIR:-}/$part.bin}"
[[ -f "$chipdb" ]] || { echo "error: set CHIPDB to the $part nextpnr chip database." >&2; exit 2; }

nextpnr-xilinx --chipdb "$chipdb" --xdc "$ROOT_DIR/constr/constraints.xdc" \
    --json "$BUILD_DIR/top.json" --write "$BUILD_DIR/top_routed.json" \
    --fasm "$BUILD_DIR/top.fasm"

fasm2frames --part "$part" --db-root "${XRAY_DATABASE_DIR:?set XRAY_DATABASE_DIR}" \
    "$BUILD_DIR/top.fasm" > "$BUILD_DIR/top.frames"
xc7frames2bit --part_file "${XRAY_FASM2FRAMES:?set XRAY_FASM2FRAMES}" \
    --part_name "$part" --frm_file "$BUILD_DIR/top.frames" --output_file "$BUILD_DIR/top.bit"
echo "Bitstream written to $BUILD_DIR/top.bit"
