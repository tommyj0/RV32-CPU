#!/usr/bin/env bash
# Formal verification of every pipeline stage with SymbiYosys + yosys-slang.
#
# Usage: ./scripts/formal.sh [task ...]
#   (no tasks)  every stage proof, then the whole-CPU BMC and cover
#   task        <stage> (proof), <stage>_cover, cpu (BMC), cpu_cover
#
# The checkers in formal/checkers.sv are attached to each RTL module with
# `bind`; see formal/stages.sby.  Results go to build/formal/<task>/.

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/oss-cad-common.sh"
need_tool sby
need_tool yosys
prepare_build_dirs

all_tasks=(fetch fetch_queue issue reg_file execute mem_access write_back
           fetch_cover fetch_queue_cover issue_cover reg_file_cover execute_cover mem_access_cover write_back_cover
           cpu cpu_cover)
tasks=("$@")
((${#tasks[@]})) || tasks=("${all_tasks[@]}")

out="$BUILD_DIR/formal"
mkdir -p "$out"

pass=0
failed=()
for t in "${tasks[@]}"; do
    start=$SECONDS
    rm -rf "${out:?}/$t"
    if (cd "$ROOT_DIR/formal" && sby -d "$out/$t" -f stages.sby "$t") > "$out/$t.log" 2>&1; then
        status=PASS
        pass=$((pass + 1))
    else
        status=FAIL
        failed+=("$t")
    fi
    printf '%-5s %-12s %4ds  %s\n' "$status" "$t" $((SECONDS - start)) \
        "$(grep -m1 -oE 'DONE \([A-Z]+, rc=[0-9]+\)' "$out/$t.log" || echo 'no result')"
    if [[ $status == FAIL ]]; then
        grep -E "Assert failed|Unreached cover|ERROR" "$out/$t.log" | head -5 | sed 's/^/      /'
        trace="$(grep -m1 -oE '[^ ]+trace[^ ]*\.vcd' "$out/$t.log" || true)"
        [[ -n "$trace" ]] && echo "      counterexample: $trace"
    fi
done

echo "----"
echo "$pass passed, ${#failed[@]} failed"
((${#failed[@]} == 0)) || { printf '  %s\n' "${failed[@]}"; exit 1; }
