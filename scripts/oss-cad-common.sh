#!/usr/bin/env bash
# Shared paths and helpers for the OSS CAD Suite build scripts.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/build}"
MEM_DIR="$ROOT_DIR/mem"

# Prefer the repository-local Linux release, while permitting an explicit
# installation path and the conventional local and /opt installations.
if [[ -z "${OSS_CAD_SUITE_SOURCED:-}" ]]; then
    for candidate in "$ROOT_DIR/ext/oss-cad-suite" "${OSS_CAD_SUITE:-}" "$HOME/oss-cad-suite" /opt/oss-cad-suite; do
        if [[ -n "$candidate" && -f "$candidate/environment" ]]; then
            # shellcheck disable=SC1090
            source "$candidate/environment"
            export OSS_CAD_SUITE_SOURCED=1
            break
        fi
    done
fi

rtl_sources() {
    find "$ROOT_DIR/rtl" -maxdepth 1 -type f -name '*.sv' -print | sort
}

need_tool() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "error: '$1' was not found." >&2
        echo "Source OSS CAD Suite first, or set OSS_CAD_SUITE to its installation directory." >&2
        exit 127
    fi
}

prepare_build_dirs() {
    mkdir -p "$BUILD_DIR" "$MEM_DIR"
}
