#!/usr/bin/env bash
# Install the pinned Linux x64 OSS CAD Suite release under ext/.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
EXT_DIR="$ROOT_DIR/ext"
INSTALL_DIR="$EXT_DIR/oss-cad-suite"
RELEASE_DATE="20261211"
ARCHIVE="oss-cad-suite-linux-x64-${RELEASE_DATE}.tgz"
ARCHIVE_URL="https://github.com/YosysHQ/oss-cad-suite-build/releases/download/2026-12-11/$ARCHIVE"
ARCHIVE_SHA256="3785d19e74ea2fece2366f6778c313aef08910e5097d9f685ace2b5ab90dcfa9"

[[ "$(uname -s)" == "Linux" && "$(uname -m)" == "x86_64" ]] || {
    echo "error: this installer only supports Linux x86_64" >&2
    exit 1
}

for tool in curl sha256sum tar; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "error: '$tool' is required to install OSS CAD Suite" >&2
        exit 127
    }
done

[[ ! -e "$INSTALL_DIR" ]] || {
    echo "error: OSS CAD Suite already exists at $INSTALL_DIR" >&2
    exit 1
}

mkdir -p "$EXT_DIR"
archive_file="$(mktemp "$EXT_DIR/.${ARCHIVE}.XXXXXX")"
trap 'rm -f "$archive_file"' EXIT

echo "Downloading OSS CAD Suite Linux x64 release $RELEASE_DATE..."
curl --fail --location --progress-bar "$ARCHIVE_URL" --output "$archive_file"
echo "$ARCHIVE_SHA256  $archive_file" | sha256sum --check --status
tar -xzf "$archive_file" -C "$EXT_DIR"
[[ -f "$INSTALL_DIR/environment" ]] || {
    echo "error: archive did not contain $INSTALL_DIR/environment" >&2
    exit 1
}
echo "OSS CAD Suite installed at $INSTALL_DIR"
