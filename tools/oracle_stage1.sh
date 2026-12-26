#!/usr/bin/env bash
# Generate and/or compare Stage 1 reference traces against the headless th06
# oracle (N0zoM1z0/th06-headless) built by tools/oracle_setup.sh.
#
#   tools/oracle_stage1.sh                 # run oracle + Lua traces, compare
#   tools/oracle_stage1.sh --compare-only  # reuse existing oracle traces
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

mkdir -p "$out"

if [ "$compare_only" -eq 0 ] && [ ! -x "$oracle_bin" ]; then
	echo "oracle binary missing at $oracle_bin; run tools/oracle_setup.sh first" >&2
	exit 1
fi

write_actions() {
	printf '600 stay\n' > "$out/a_idle.txt"
	printf '120 stay\n60 right\n60 right_fast\n60 up_left\n60 up_left_fast\n120 stay\n' > "$out/a_move.txt"
	printf '300 stay\n' > "$out/a_fire.txt"
	printf '4000 stay\n' > "$out/a_death.txt"
}

run_oracle() {
	local name="$1" ticks="$2" actions="$3" extra="${4:-}"
	(cd "$run_dir" && "$oracle_bin" --headless --seed 4660 --max-ticks "$ticks" \
		--practice-stage 1 --difficulty 1 --character 0 --shot-type 0 \
		--actions "$out/$actions" --trace "$out/oracle_$name.jsonl" $extra >/dev/null 2>&1)
}

run_lua() {
	local name="$1" ticks="$2" actions="$3" extra="${4:-}"
	(cd "$root" && luajit tools/lua_oracle_trace.lua --seed 4660 --max-ticks "$ticks" \
		--practice-stage 1 --difficulty 1 --actions "$out/$actions" \
		--trace "$out/lua_$name.jsonl" $extra)
	}

write_actions
if [ "$compare_only" -eq 0 ]; then
	echo "== oracle traces =="
	run_oracle idle 600 a_idle.txt
	run_oracle move 480 a_move.txt "--auto-shoot"
	run_oracle fire 300 a_fire.txt "--auto-shoot"
	run_oracle death 4000 a_death.txt
	run_oracle death_continue 2400 a_death.txt "--continue-after-hit"
fi

echo "== lua traces =="
run_lua idle 600 a_idle.txt
run_lua move 480 a_move.txt "--auto-shoot"
run_lua fire 300 a_fire.txt "--auto-shoot"
run_lua death 4000 a_death.txt
run_lua death_continue 2400 a_death.txt "--continue-after-hit"

status=0
echo "== compare idle =="
python3 "$root/tools/oracle_compare.py" "$out/oracle_idle.jsonl" "$out/lua_idle.jsonl" || status=1
echo "== compare move =="
python3 "$root/tools/oracle_compare.py" "$out/oracle_move.jsonl" "$out/lua_move.jsonl" || status=1
echo "== compare fire =="
python3 "$root/tools/oracle_compare.py" "$out/oracle_fire.jsonl" "$out/lua_fire.jsonl" || status=1
echo "== compare death =="
python3 "$root/tools/oracle_compare.py" "$out/oracle_death.jsonl" "$out/lua_death.jsonl" || status=1
echo "== compare death_continue (through tick 2358, before game-over freeze) =="
python3 "$root/tools/oracle_compare.py" "$out/oracle_death_continue.jsonl" "$out/lua_death_continue.jsonl" \
	--max-tick 2358 || status=1
if [ "$status" -ne 0 ]; then
	echo "oracle comparison FAILED" >&2
	exit 1
fi
echo "oracle comparison OK"
