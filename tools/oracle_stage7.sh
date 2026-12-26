#!/usr/bin/env bash
# Generate and/or compare Stage 7 (Extra) reference traces against the headless
# th06 oracle (N0zoM1z0/th06-headless). Mirrors tools/oracle_stage1.sh.
#
#   tools/oracle_stage7.sh                 # run oracle + Lua traces, compare
#   tools/oracle_stage7.sh --compare-only  # reuse existing oracle traces
#
# The oracle CLI takes --difficulty 1 (0..3 only); GameManager forces EXTRA
# internally for practice stage 7, matching Sim.New's stageId >= 7 rule.
# Traces are written under local/generated/oracle/ (never packaged).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
out="$root/local/generated/oracle"
run_dir="${ORACLE_RUN_DIR:-/tmp/fptouhou/th06-run}"
oracle_bin="$run_dir/th06-headless"
compare_only=0
if [ "${1:-}" = "--compare-only" ]; then compare_only=1; fi
stage=7

mkdir -p "$out"

if [ "$compare_only" -eq 0 ] && [ ! -x "$oracle_bin" ]; then
	echo "oracle binary missing at $oracle_bin; run tools/oracle_setup.sh first" >&2
	exit 1
fi

write_actions() {
	printf '600 stay\n' > "$out/a7_idle.txt"
	printf '120 stay\n60 right\n60 right_fast\n60 up_left\n60 up_left_fast\n120 stay\n' > "$out/a7_move.txt"
	printf '300 stay\n' > "$out/a7_fire.txt"
	printf '4000 stay\n' > "$out/a7_death.txt"
}

run_oracle() {
	local name="$1" ticks="$2" actions="$3" extra="${4:-}"
	(cd "$run_dir" && "$oracle_bin" --headless --seed 4660 --max-ticks "$ticks" \
		--practice-stage "$stage" --difficulty 1 --character 0 --shot-type 0 \
		--actions "$out/$actions" --trace "$out/oracle7_$name.jsonl" $extra >/dev/null 2>&1)
}

run_lua() {
	local name="$1" ticks="$2" actions="$3" extra="${4:-}"
	(cd "$root" && luajit tools/lua_oracle_trace.lua --seed 4660 --max-ticks "$ticks" \
		--practice-stage "$stage" --difficulty 1 --actions "$out/$actions" \
		--trace "$out/lua7_$name.jsonl" $extra)
}

write_actions
if [ "$compare_only" -eq 0 ]; then
	echo "== stage 7 oracle traces =="
	run_oracle idle 600 a7_idle.txt
	run_oracle move 480 a7_move.txt "--auto-shoot"
	run_oracle fire 300 a7_fire.txt "--auto-shoot"
	run_oracle death 4000 a7_death.txt
	run_oracle death_continue 2400 a7_death.txt "--continue-after-hit"
fi

echo "== stage 7 lua traces =="
run_lua idle 600 a7_idle.txt
run_lua move 480 a7_move.txt "--auto-shoot"
run_lua fire 300 a7_fire.txt "--auto-shoot"
run_lua death 4000 a7_death.txt
run_lua death_continue 2400 a7_death.txt "--continue-after-hit"

status=0
for name in idle move fire death; do
	echo "== compare stage 7 $name =="
	python3 "$root/tools/oracle_compare.py" "$out/oracle7_$name.jsonl" "$out/lua7_$name.jsonl" || status=1
done
# The oracle enters GameManager reinit at tick 1208 after the last-life death
# and freezes the stage; Lua keeps stepping, so compare through tick 1207.
echo "== compare stage 7 death_continue (through tick 1207) =="
python3 "$root/tools/oracle_compare.py" "$out/oracle7_death_continue.jsonl" "$out/lua7_death_continue.jsonl" \
	--max-tick 1207 || status=1
if [ "$status" -ne 0 ]; then
	echo "stage 7 oracle comparison FAILED" >&2
	exit 1
fi
echo "stage 7 oracle comparison OK"
