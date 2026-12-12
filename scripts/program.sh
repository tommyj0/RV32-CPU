#!/usr/bin/env bash
# Configure a connected Digilent Basys 3 over JTAG.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"
need_tool openFPGALoader
bitstream="${1:-$BUILD_DIR/top.bit}"
[[ -f "$bitstream" ]] || { echo "error: bitstream not found: $bitstream" >&2; exit 2; }
openFPGALoader -b basys3 "$bitstream"
