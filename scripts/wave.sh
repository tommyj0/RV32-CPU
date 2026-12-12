#!/usr/bin/env bash
# Backwards-compatible launcher for the top-level waveform.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec "$SCRIPT_DIR/sim.sh" --wave top_tb "$@"
