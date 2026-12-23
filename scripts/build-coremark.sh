#!/usr/bin/env bash
# Build EEMBC CoreMark for the core and write ROM/RAM images.
#
# Usage: ./scripts/build-coremark.sh [iterations] [output dir]
#   iterations  CoreMark ITERATIONS (default 10)
#   output dir  default build/coremark
#
# The CoreMark sources are fetched (pinned commit) into ext/coremark, which is
# not tracked by git, and used unmodified.  The port layer is fw/coremark/.
# Run it with: ./scripts/cpu-test.sh coremark[:iterations]

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"

COREMARK_URL="https://github.com/eembc/coremark.git"
COREMARK_REV="96a71e474305e2ba177bcc5427a46f5429582bc8"
CM_DIR="$ROOT_DIR/ext/coremark"
PORT_DIR="$ROOT_DIR/fw/coremark"

iterations="${1:-10}"
out="${2:-$BUILD_DIR/coremark}"
CC=riscv64-unknown-elf-gcc
for tool in "$CC" riscv64-unknown-elf-objcopy riscv64-unknown-elf-objdump riscv64-unknown-elf-size xxd git; do
    need_tool "$tool"
done

if [[ ! -f "$CM_DIR/core_main.c" ]]; then
    echo "Fetching CoreMark ($COREMARK_REV) into ext/coremark"
    git clone -q "$COREMARK_URL" "$CM_DIR"
fi
if [[ "$(git -C "$CM_DIR" rev-parse HEAD)" != "$COREMARK_REV" ]]; then
    git -C "$CM_DIR" fetch -q origin
    git -C "$CM_DIR" checkout -q "$COREMARK_REV"
fi

mkdir -p "$out"
arch=(-march=rv32i -mabi=ilp32)
opt="-O2"
cflags=("${arch[@]}" "$opt" -ffreestanding -g -Wall
        -I"$PORT_DIR" -I"$CM_DIR" -I"$ROOT_DIR/fw/include"
        -DITERATIONS="$iterations" -DPERFORMANCE_RUN=1
        "-DFLAGS_STR=\"$opt ${arch[*]} -ffreestanding\"")

# crt0 must be first in .text (fw/utils/boot.ld matches *crt0.s.o)
"$CC" "${arch[@]}" -c "$ROOT_DIR/fw/utils/crt0.s" -o "$out/crt0.s.o"
"$CC" "${arch[@]}" -c "$PORT_DIR/rv32i_rt.S" -o "$out/rv32i_rt.o"
objs=("$out/crt0.s.o" "$out/rv32i_rt.o")
for src in "$CM_DIR"/core_list_join.c "$CM_DIR"/core_main.c "$CM_DIR"/core_matrix.c \
           "$CM_DIR"/core_state.c "$CM_DIR"/core_util.c "$PORT_DIR"/core_portme.c; do
    obj="$out/$(basename "$src" .c).o"
    "$CC" "${cflags[@]}" -c "$src" -o "$obj"
    objs+=("$obj")
done
"$CC" "${arch[@]}" -nostdlib -T "$ROOT_DIR/fw/utils/boot.ld" -o "$out/prog.elf" "${objs[@]}"

riscv64-unknown-elf-size "$out/prog.elf"
riscv64-unknown-elf-objdump -d "$out/prog.elf" > "$out/prog.dis"
riscv64-unknown-elf-objcopy -O binary "$out/prog.elf" "$out/prog.bin"
xxd -p "$out/prog.bin" > "$out/rom.mem"
python3 "$SCRIPT_DIR/line_break.py" --depth 4096 "$out/rom.mem"
printf '00000000\n%.0s' {1..4096} > "$out/ram.mem"
echo "CoreMark ($iterations iterations) built in ${out#"$ROOT_DIR"/}"
