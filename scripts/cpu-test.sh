#!/usr/bin/env bash
# Run CPU programs in lockstep simulation (sim/cpu_tb.sv).
#
# Usage: ./scripts/cpu-test.sh [options] [test ...]
#   test          a directed test in sim/tests (alu, branch, ...),
#                 fw:<name> for a firmware test in fw/test (e.g. fw:alu_test),
#                 random:<seed> for a generated random program, or
#                 coremark[:N] for EEMBC CoreMark with N iterations (default 10;
#                 checks CoreMark's CRCs and prints CoreMark/MHz).
#   (no tests)    all directed tests, all firmware tests except vga_test,
#                 and random seeds 1..RANDOM_SEEDS (default 20)
# Options:
#   --trace       print every retired instruction
#   --vcd         dump build/tests/<name>/cpu_tb.vcd
#   --cycles N    timeout in cycles (default 2000000)
#   --verilator   simulate with Verilator instead of Icarus, with the formal
#                 checkers (formal/checkers.sv) bound and asserting as well

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"

TEST_DIR="$ROOT_DIR/sim/tests"
OUT_DIR="$BUILD_DIR/tests"
RANDOM_SEEDS="${RANDOM_SEEDS:-20}"
CC=riscv64-unknown-elf-gcc
OBJCOPY=riscv64-unknown-elf-objcopy
OBJDUMP=riscv64-unknown-elf-objdump

trace=0
vcd=0
cycles=2000000
sim=icarus
tests=()
while (($#)); do
    case "$1" in
        --trace) trace=1 ;;
        --vcd) vcd=1 ;;
        --cycles) shift; cycles="$1" ;;
        --verilator) sim=verilator ;;
        -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
        *) tests+=("$1") ;;
    esac
    shift
done

if [[ $sim == verilator ]]; then need_tool verilator; else need_tool iverilog; need_tool vvp; fi
need_tool "$CC"
python3 "$SCRIPT_DIR/gen_block_diagram.py" --check \
    || echo "warning: docs/block_diagram.svg does not match rtl/ (run scripts/gen_block_diagram.py)" >&2
need_tool xxd
prepare_build_dirs
mkdir -p "$OUT_DIR"

if ((${#tests[@]} == 0)); then
    for f in "$TEST_DIR"/*.S; do tests+=("$(basename "$f" .S)"); done
    for f in "$ROOT_DIR"/fw/test/*.c; do
        name="$(basename "$f" .c)"
        [[ "$name" == vga_test ]] && continue    # ~1M instructions; run explicitly
        tests+=("fw:$name")
    done
    for ((s = 1; s <= RANDOM_SEEDS; s++)); do tests+=("random:$s"); done
fi

# ------------------------------------------------------------------ compile
mapfile -t sources < <(rtl_sources)
spec="$ROOT_DIR/formal/rv32_spec_pkg.sv"        # reference model, shared with formal
if [[ $sim == verilator ]]; then
    # Icarus has no `bind`; Verilator elaborates the formal checkers too
    sim_cmd=("$BUILD_DIR/verilator/cpu_tb")
    verilator --binary --timing --assert -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
        -I"$ROOT_DIR/rtl/headers" --top-module cpu_tb -Mdir "$BUILD_DIR/verilator" -o cpu_tb \
        -j "$(nproc)" "$spec" "${sources[@]}" "$ROOT_DIR/formal/checkers.sv" \
        "$ROOT_DIR/sim/cpu_tb.sv" > "$BUILD_DIR/verilator.log" 2>&1 \
        || { tail -20 "$BUILD_DIR/verilator.log"; exit 1; }
else
    sim_cmd=(vvp -n "$BUILD_DIR/cpu_tb.vvp")
    iverilog -g2012 -Wall -Wno-timescale -s cpu_tb -I "$ROOT_DIR/rtl/headers" \
        -o "$BUILD_DIR/cpu_tb.vvp" "$spec" "${sources[@]}" "$ROOT_DIR/sim/cpu_tb.sv"
fi

zero_ram="$OUT_DIR/ram.mem"
[[ -f "$zero_ram" ]] || printf '00000000\n%.0s' {1..4096} > "$zero_ram"

# elf -> rom.mem (4096 words)
elf_to_mem() {
    local elf="$1" dir="$2"
    "$OBJDUMP" -d "$elf" > "$dir/prog.dis"
    "$OBJCOPY" -O binary "$elf" "$dir/prog.bin"
    xxd -p "$dir/prog.bin" > "$dir/rom.mem"
    python3 "$SCRIPT_DIR/line_break.py" --depth 4096 "$dir/rom.mem"
}

build_asm() {
    local src="$1" dir="$2"
    "$CC" -march=rv32i -mabi=ilp32 -nostdlib -nostartfiles -T "$TEST_DIR/link.ld" \
        -I "$TEST_DIR" -o "$dir/prog.elf" "$src"
    elf_to_mem "$dir/prog.elf" "$dir"
    cp "$zero_ram" "$dir/ram.mem"
}

# CoreMark validates itself: its CRCs for the 2K performance run must match the
# reference values.  Prints the score (CoreMark/MHz = iterations / Mcycles).
coremark_check() {
    local log="$1" ok=0
    grep -qE "ERROR! (list|matrix|state) crc" "$log" && ok=1
    for want in "seedcrc          : 0xe9f5" "\[0\]crclist       : 0xe714" \
                "\[0\]crcmatrix     : 0x1fd7" "\[0\]crcstate      : 0x8e3a"; do
        grep -q "^$want" "$log" || { echo "      missing: $want"; ok=1; }
    done
    local ticks iters
    ticks=$(sed -n 's/^Total ticks *: *//p' "$log")
    iters=$(sed -n 's/^Iterations *: *//p' "$log")
    if [[ -n $ticks && -n $iters && $ticks -gt 0 ]]; then
        python3 -c "print(f'      CoreMark/MHz = {$iters * 1e6 / $ticks:.3f}  ($iters iterations, $ticks cycles; simulated, not an EEMBC-certified score)')" \
            | tee -a "$log"
    else
        ok=1
    fi
    return $ok
}

# ------------------------------------------------------------------ run
pass=0
failed=()
for t in "${tests[@]}"; do
    name="${t//:/_}"
    dir="$OUT_DIR/$name"
    mkdir -p "$dir"
    extra=()
    max_cycles=$cycles
    case "$t" in
        fw:*)
            "$SCRIPT_DIR/build-fw.sh" "${t#fw:}" > "$dir/build.log" 2>&1 \
                || { echo "FAIL: $t (firmware build, see $dir/build.log)"; failed+=("$t"); continue; }
            cp "$MEM_DIR/rom.mem" "$MEM_DIR/ram.mem" "$dir/"
            cp "$BUILD_DIR/rom.dis" "$dir/prog.dis"
            ;;
        random:*)
            python3 "$SCRIPT_DIR/gen_random_test.py" --seed "${t#random:}" -o "$dir/prog.S"
            build_asm "$dir/prog.S" "$dir"
            ;;
        coremark|coremark:*)
            iters="${t#coremark}"; iters="${iters#:}"; iters="${iters:-10}"
            "$SCRIPT_DIR/build-coremark.sh" "$iters" "$dir" > "$dir/build.log" 2>&1 \
                || { echo "FAIL: $t (build, see $dir/build.log)"; failed+=("$t"); continue; }
            # about 0.5M cycles per iteration; leave a wide margin
            max_cycles=$(( (iters + 2) * 2000000 ))
            ;;
        *)
            [[ -f "$TEST_DIR/$t.S" ]] || { echo "error: no test $TEST_DIR/$t.S" >&2; exit 2; }
            build_asm "$TEST_DIR/$t.S" "$dir"
            ;;
    esac
    [[ "$t" == io ]] && extra+=("+BTNS=15")
    ((trace)) && extra+=("+TRACE")
    ((vcd)) && extra+=("+VCD=$dir/cpu_tb.vcd")

    log="$dir/sim.log"
    "${sim_cmd[@]}" "+ROM=$dir/rom.mem" "+RAM=$dir/ram.mem" "+MAX_CYCLES=$max_cycles" \
        "${extra[@]}" > "$log" 2>&1 || true
    if [[ $t == coremark* ]] && grep -q "^PASS:" "$log"; then
        coremark_check "$log" || sed -i 's/^PASS:/FAIL (CoreMark CRC):/' "$log"
    fi
    if grep -q "^PASS:" "$log"; then
        pass=$((pass + 1))
        printf 'PASS  %-14s %s\n' "$t" "$(grep -m1 '^cycles=' "$log")"
    else
        failed+=("$t")
        printf 'FAIL  %-14s (log: %s)\n' "$t" "${log#"$ROOT_DIR"/}"
        grep -E "MISMATCH|^FAIL|Assertion failed" "$log" | head -5 | sed 's/^/      /'
    fi
    ((trace)) && grep -vE "^(VCD|PASS|FAIL)" "$log" | head -200
done

echo "----"
echo "$pass passed, ${#failed[@]} failed"
((${#failed[@]} == 0)) || { printf '  %s\n' "${failed[@]}"; exit 1; }
