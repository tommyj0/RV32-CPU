#!/usr/bin/env bash
# Build firmware and create the ROM/RAM memory images consumed by the RTL.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"

test_name="${1:-vga_test}"
for tool in riscv64-unknown-elf-objcopy riscv64-unknown-elf-objdump xxd python3 cmake; do
    need_tool "$tool"
done

prepare_build_dirs
firmware_build="$BUILD_DIR/firmware"
cmake -S "$ROOT_DIR/fw" -B "$firmware_build" -DTEST_NAME="$test_name"
cmake --build "$firmware_build"

elf="$firmware_build/rvcpu"
riscv64-unknown-elf-objdump -d "$elf" > "$BUILD_DIR/rom.dis"
riscv64-unknown-elf-objcopy -O binary "$elf" "$BUILD_DIR/rom.bin"
xxd -p "$BUILD_DIR/rom.bin" > "$MEM_DIR/rom.mem"
python3 "$SCRIPT_DIR/line_break.py" --depth 256 "$MEM_DIR/rom.mem"

# The core currently exposes a 1 KiB-word RAM.  Give it a deterministic image.
printf '00000000\n%.0s' {1..256} > "$MEM_DIR/ram.mem"
echo "Firmware '$test_name' built; memory images are in $MEM_DIR"
