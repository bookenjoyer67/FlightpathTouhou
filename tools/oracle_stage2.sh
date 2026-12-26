#!/usr/bin/env bash
# Generate and/or compare Stage 2 reference traces against the headless th06
# oracle (N0zoM1z0/th06-headless). Mirrors tools/oracle_stage1.sh.
#
#   tools/oracle_stage2.sh                 # run oracle + Lua traces, compare
#   tools/oracle_stage2.sh --compare-only  # reuse existing oracle traces
#
# Traces are written under local/generated/oracle/ (never packaged).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
out="$root/local/generated/oracle"
run_dir="${ORACLE_RUN_DIR:-/tmp/fptouhou/th06-run}"
oracle_bin="$run_dir/th06-headless"
compare_only=0
if [ "${1:-}" = "--compare-only" ]; then compare_only=1; fi
stage=2

mkdir -p "$out"

if [ "$compare_only" -eq 0 ] && [ ! -x "$oracle_bin" ]; then
	echo "oracle binary missing at $oracle_bin; run tools/oracle_setup.sh first" >&2
	exit 1
fi

write_actions() {
	printf '600 stay\n' > "$out/a2_idle.txt"
	printf '120 stay\n60 right\n60 right_fast\n60 up_left\n60 up_left_fast\n120 stay\n' > "$out/a2_move.txt"
	printf '300 stay\n' > "$out/a2_fire.txt"
	printf '4000 stay\n' > "$out/a2_death.txt"
}

run_oracle() {
	local name="$1" ticks="$2" actions="$3" extra="${4:-}"
	(cd "$run_dir" && "$oracle_bin" --headless --seed 4660 --max-ticks "$ticks" \
		--practice-stage "$stage" --difficulty 1 --character 0 --shot-type 0 \
		--actions "$out/$actions" --trace "$out/oracle2_$name.jsonl" $extra >/dev/null 2>&1)
}

run_lua() {
	local name="$1" ticks="$2" actions="$3" extra="${4:-}"
	(cd "$root" && luajit tools/lua_oracle_trace.lua --seed 4660 --max-ticks "$ticks" \
		--practice-stage "$stage" --difficulty 1 --actions "$out/$actions" \
		--trace "$out/lua2_$name.jsonl" $extra)
}

write_actions
if [ "$compare_only" -eq 0 ]; then
	echo "== stage 2 oracle traces =="
	run_oracle idle 600 a2_idle.txt
	run_oracle move 480 a2_move.txt "--auto-shoot"
	run_oracle fire 300 a2_fire.txt "--auto-shoot"
	run_oracle death 4000 a2_death.txt
	run_oracle death_continue 2400 a2_death.txt "--continue-after-hit"
fi

echo "== stage 2 lua traces =="
run_lua idle 600 a2_idle.txt
run_lua move 480 a2_move.txt "--auto-shoot"
run_lua fire 300 a2_fire.txt "--auto-shoot"
run_lua death 4000 a2_death.txt
run_lua death_continue 2400 a2_death.txt "--continue-after-hit"

status=0
for name in idle move fire death; do
	echo "== compare stage 2 $name =="
	python3 "$root/tools/oracle_compare.py" "$out/oracle2_$name.jsonl" "$out/lua2_$name.jsonl" || status=1
done
# The oracle enters GameManager reinit at tick 1910 after the last-life death
# and freezes the stage; Lua keeps stepping, so compare through tick 1909.
echo "== compare stage 2 death_continue (through tick 1909) =="
python3 "$root/tools/oracle_compare.py" "$out/oracle2_death_continue.jsonl" "$out/lua2_death_continue.jsonl" \
	--max-tick 1909 || status=1
if [ "$status" -ne 0 ]; then
	echo "stage 2 oracle comparison FAILED" >&2
	exit 1
fi
echo "stage 2 oracle comparison OK"
