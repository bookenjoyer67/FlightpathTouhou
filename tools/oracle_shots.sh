#!/usr/bin/env bash
# Reference-oracle comparison for all four shot types (ReimuA/ReimuB/
# MarisaA/MarisaB) on Stage 1 Normal: 2000 ticks of held fire in god mode.
# Exercises main shots, option shots, needles, accelerating missiles, orb
# lasers, collisions/damage, enemy deaths/drops/score and the RNG stream.
#
#   tools/oracle_shots.sh                 # run oracle + Lua traces, compare
#   tools/oracle_shots.sh --compare-only  # reuse existing oracle traces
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

printf '2000 stay\n' > "$out/a_stay2000.txt"

run_oracle() {
	local name="$1" char="$2" shot="$3"
	(cd "$run_dir" && "$oracle_bin" --headless --seed 4660 --max-ticks 2000 \
		--practice-stage 1 --difficulty 1 --character "$char" --shot-type "$shot" \
		--actions "$out/a_stay2000.txt" --trace "$out/oracle_shots_${name}.jsonl" \
		--auto-shoot --god-mode >/dev/null 2>&1)
}

run_lua() {
	local name="$1" char="$2" shot="$3"
	(cd "$root" && luajit tools/lua_oracle_trace.lua --seed 4660 --max-ticks 2000 \
		--practice-stage 1 --difficulty 1 --character "$char" --shot-type "$shot" \
		--actions "$out/a_stay2000.txt" --trace "$out/lua_shots_${name}.jsonl" \
		--auto-shoot --god-mode)
}

if [ "$compare_only" -eq 0 ]; then
	echo "== oracle shot traces =="
	run_oracle reimua 0 0
	run_oracle reimub 0 1
	run_oracle marisaa 1 0
	run_oracle marisab 1 1
fi

echo "== lua shot traces =="
run_lua reimua 0 0
run_lua reimub 0 1
run_lua marisaa 1 0
run_lua marisab 1 1

status=0
for name in reimua reimub marisaa marisab; do
	echo "== compare $name =="
	if [ ! -f "$out/oracle_shots_${name}.jsonl" ]; then
		echo "missing oracle trace for $name" >&2
		status=1
	else
		python3 "$root/tools/oracle_compare.py" \
			"$out/oracle_shots_${name}.jsonl" "$out/lua_shots_${name}.jsonl" || status=1
	fi
done
if [ "$status" -ne 0 ]; then
	echo "shot oracle comparison FAILED" >&2
	exit 1
fi
echo "shot oracle comparison OK"
