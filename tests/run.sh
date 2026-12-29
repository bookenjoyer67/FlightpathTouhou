#!/usr/bin/env bash
# Static checks and the offline test suite for Flightpath Touhou.
#   ./tests/run.sh                 full suite (parallel tests + asset regen check)
#   ./tests/run.sh stage7 memory   only matching test files (substring or glob
#                                  matched against test_*.lua names; skips the
#                                  slow manifest/asset checks)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
cd "$root"

LUAJIT="${LUAJIT:-luajit}"
LUAC="${LUAC:-luac5.1}"

if ! command -v "$LUAJIT" >/dev/null 2>&1; then
	echo "luajit is required to run the tests" >&2
	exit 1
fi
if ! command -v "$LUAC" >/dev/null 2>&1; then
	echo "luac5.1 is required for Lua 5.1 syntax checks" >&2
	exit 1
fi

filters=("$@")
all_tests=("$here"/test_*.lua)
test_files=()

matches_filter() {
	local name="$1"
	shift
	local base="${name%.lua}"
	local pat tpat
	for pat in "$@"; do
		tpat="${pat%.lua}"
		tpat="${tpat#test_}"
		# Glob patterns (e.g. 'stage7*', 'render_slice?') match the file name
		# with or without the test_ prefix / .lua suffix.
		if [[ "$tpat" == *[\*\?\[]* ]]; then
			# shellcheck disable=SC2053
			if [[ "$name" == "$tpat" || "$base" == "$tpat" || "$name" == "test_$tpat" || "$base" == "test_$tpat" ]]; then
				return 0
			fi
		else
			# Plain arguments are substring matches against the test file name.
			if [[ "$name" == *"$tpat"* ]]; then
				return 0
			fi
		fi
	done
	return 1
}

if [ "${#filters[@]}" -gt 0 ]; then
	for f in "${all_tests[@]}"; do
		if matches_filter "$(basename "$f")" "${filters[@]}"; then
			test_files+=("$f")
		fi
	done
	if [ "${#test_files[@]}" -eq 0 ]; then
		echo "No test files match: ${filters[*]}" >&2
		echo "Available:" >&2
		for f in "${all_tests[@]}"; do
			echo "  $(basename "$f" .lua)" >&2
		done
		exit 1
	fi
	echo "== Lua 5.1 syntax checks (filtered) =="
	count=0
	while IFS= read -r -d '' f; do
		"$LUAC" -p "$f"
		count=$((count + 1))
	done < <(find src -name '*.lua' -print0 | sort -z)
	for f in "${test_files[@]}"; do
		"$LUAC" -p "$f"
		count=$((count + 1))
	done
	echo "  $count Lua files OK"
else
	test_files=("${all_tests[@]}")
	echo "== Lua 5.1 syntax checks =="
	count=0
	while IFS= read -r -d '' f; do
		"$LUAC" -p "$f"
		count=$((count + 1))
	done < <(find src tests -name '*.lua' -print0 | sort -z)
	"$LUAC" -p tests/mock_wow.lua
	echo "  $count Lua files OK"

	echo "== Manifest and asset checks =="
	python3 - <<'PY'
from pathlib import Path
import struct
import sys

root = Path.cwd()
name = "FlightpathTouhou"
toc = root / f"{name}.toc"
assert toc.is_file(), f"missing {toc}"
lines = toc.read_text(encoding="utf-8").splitlines()
entries = [l.strip() for l in lines if l.strip() and not l.lstrip().startswith("#")]
assert entries, "TOC has no Lua files"
for entry in entries:
    rel = Path(entry.replace("\\", "/"))
    assert (root / rel).is_file(), f"TOC entry missing: {entry}"
    assert rel.suffix == ".lua", f"unexpected TOC entry: {entry}"
for required in ("Interface: 16001", "SavedVariables: FlightpathTouhouDB", "Version: 1.2.0"):
    assert any(l.startswith("## " + required) for l in lines), f"TOC missing {required}"

# WoW TGA textures should be power-of-two. Check size, dimensions, uncompressed
# true-colour type, and bit depth from the 18-byte TGA header.
for path in sorted((root / "tex").glob("*.tga")):
    data = path.read_bytes()
    assert len(data) > 18, f"{path.name}: truncated"
    id_len, cmap, img_type = struct.unpack_from("<BBB", data, 0)
    width, height, bpp, desc = struct.unpack_from("<HHBB", data, 12)
    assert img_type == 2, f"{path.name}: expected uncompressed true-colour TGA, got type {img_type}"
    assert cmap == 0 and id_len == 0, f"{path.name}: unexpected palette or ID field"
    assert bpp in (24, 32), f"{path.name}: unexpected bit depth {bpp}"
    assert width in (64, 128, 256, 512, 1024) and height in (64, 128, 256, 512, 1024), \
        f"{path.name}: non-power-of-two or unsupported size {width}x{height}"
    expected = 18 + width * height * (bpp // 8)
    footer = data[expected:]
    assert len(footer) in (0, 26), f"{path.name}: size {len(data)} != {expected} (+ optional 26-byte TGA 2.0 footer)"
    if footer:
        assert footer.endswith(b"TRUEVISION-XFILE.\x00"), f"{path.name}: unknown trailing bytes"
    print(f"  tex/{path.name}: {width}x{height}, {bpp}-bit, {len(data)} bytes OK")

assert (root / "tex" / "icon.tga").is_file(), "missing icon texture"
assert "src\\core.lua" in entries and "src\\bench.lua" in entries and "src\\main.lua" in entries
print(f"  {toc.name}: {len(entries)} Lua files OK")
PY
fi

echo "== Offline tests =="
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

jobs="${TEST_JOBS:-$(nproc 2>/dev/null || echo 4)}"
if [ "$jobs" -lt 1 ]; then jobs=1; fi
# Keep memory/CPU bounded: cap default parallelism at 8 (override with TEST_JOBS).
if [ -z "${TEST_JOBS:-}" ] && [ "$jobs" -gt 8 ]; then jobs=8; fi
if [ "$jobs" -gt "${#test_files[@]}" ]; then jobs="${#test_files[@]}"; fi

export TEST_OUT="$tmp"
export TEST_LUA="$LUAJIT"
printf '%s\0' "${test_files[@]}" | xargs -0 -n 1 -P "$jobs" bash -c '
f="$1"
name="$(basename "$f" .lua)"
rc=0
out="$("$TEST_LUA" "$f" 2>&1)" || rc=$?
printf "%s\n" "$out" > "$TEST_OUT/$name.out"
if [ "$rc" -eq 0 ] && printf "%s\n" "$out" | tail -n 1 | grep -q "^ALL OK:"; then
	echo pass > "$TEST_OUT/$name.status"
else
	echo fail > "$TEST_OUT/$name.status"
	echo "$rc" > "$TEST_OUT/$name.rc"
fi
' _

failed=0
for f in "${test_files[@]}"; do
	name="$(basename "$f" .lua)"
	out="$tmp/$name.out"
	if [ -f "$out" ] && [ "$(cat "$tmp/$name.status" 2>/dev/null || true)" = "pass" ]; then
		echo "  PASS $name ($(tail -n 1 "$out"))"
	elif [ -f "$out" ] && [ "$(cat "$tmp/$name.rc" 2>/dev/null || echo 0)" = "0" ]; then
		echo "  FAIL $name (no ALL OK marker)"
		tail -n 20 "$out"
		failed=1
	else
		echo "  FAIL $name"
		if [ -f "$out" ]; then
			grep -E 'FAIL|luajit:|stack traceback' "$out" | head -n 8 || true
			tail -n 5 "$out"
		else
			echo "  (no output captured)"
		fi
		failed=1
	fi
done
if [ "$failed" -ne 0 ]; then
	echo "Test suite FAILED" >&2
	exit 1
fi

# Easy-installer Python unit tests (auto-detection, prompts, pure-Python
# decoders vs thtk, ffmpeg hash rejection, launchers, original CLI regression).
run_easy_install_test=0
if [ "${#filters[@]}" -eq 0 ]; then
	run_easy_install_test=1
else
	for pat in "${filters[@]}"; do
		tpat="${pat%.lua}"
		tpat="${tpat#test_}"
		if [[ "test_easy_install.py" == *"$tpat"* || "test_easy_install" == *"$tpat"* ]]; then
			run_easy_install_test=1
		fi
	done
fi
if [ "$run_easy_install_test" -eq 1 ]; then
	echo "== Easy installer tests =="
	easy_out="$tmp/test_easy_install.out"
	easy_rc=0
	python3 "$here/test_easy_install.py" > "$easy_out" 2>&1 || easy_rc=$?
	if [ "$easy_rc" -eq 0 ] && tail -n 1 "$easy_out" | grep -q "^ALL OK: easy_install"; then
		echo "  PASS test_easy_install ($(tail -n 1 "$easy_out"))"
	else
		echo "  FAIL test_easy_install"
		tail -n 40 "$easy_out"
		echo "Test suite FAILED" >&2
		exit 1
	fi
else
	echo "  (easy installer tests skipped for filtered run)"
fi

# Standalone FPTR1 replay inspection tool tests (valid Lua-encoded fixtures,
# checksum/timestamp/payload/oversize rejection, CLI + --json + stdin).
run_inspect_replay_test=0
if [ "${#filters[@]}" -eq 0 ]; then
	run_inspect_replay_test=1
else
	for pat in "${filters[@]}"; do
		tpat="${pat%.lua}"
		tpat="${tpat#test_}"
		if [[ "test_inspect_replay.py" == *"$tpat"* || "test_inspect_replay" == *"$tpat"* ]]; then
			run_inspect_replay_test=1
		fi
	done
fi
if [ "$run_inspect_replay_test" -eq 1 ]; then
	echo "== Replay inspection tool tests =="
	inspect_out="$tmp/test_inspect_replay.out"
	inspect_rc=0
	python3 "$here/test_inspect_replay.py" > "$inspect_out" 2>&1 || inspect_rc=$?
	if [ "$inspect_rc" -eq 0 ] && tail -n 1 "$inspect_out" | grep -q "^ALL OK: inspect_replay"; then
		echo "  PASS test_inspect_replay ($(tail -n 1 "$inspect_out"))"
	else
		echo "  FAIL test_inspect_replay"
		tail -n 40 "$inspect_out"
		echo "Test suite FAILED" >&2
		exit 1
	fi
else
	echo "  (replay inspection tool tests skipped for filtered run)"
fi

# Browser replay player tool tests (bundle builder TGA/PNG + static ship
# checks; runs the Node/wasmoon engine parity test when available).
run_replay_web_test=0
if [ "${#filters[@]}" -eq 0 ]; then
	run_replay_web_test=1
else
	for pat in "${filters[@]}"; do
		tpat="${pat%.lua}"
		tpat="${tpat#test_}"
		if [[ "test_replay_web.py" == *"$tpat"* || "test_replay_web" == *"$tpat"* ]]; then
			run_replay_web_test=1
		fi
	done
fi
if [ "$run_replay_web_test" -eq 1 ]; then
	echo "== Replay web player tests =="
	rw_out="$tmp/test_replay_web.out"
	rw_rc=0
	python3 "$here/test_replay_web.py" > "$rw_out" 2>&1 || rw_rc=$?
	if [ "$rw_rc" -eq 0 ] && tail -n 1 "$rw_out" | grep -q "^ALL OK: replay_web"; then
		echo "  PASS test_replay_web ($(tail -n 1 "$rw_out"))"
	else
		echo "  FAIL test_replay_web"
		tail -n 40 "$rw_out"
		echo "Test suite FAILED" >&2
		exit 1
	fi
else
	echo "  (replay web player tests skipped for filtered run)"
fi

if [ "${#filters[@]}" -eq 0 ]; then
	echo "== Asset regeneration check =="
	if command -v python3 >/dev/null 2>&1 && python3 -c 'import PIL, numpy' >/dev/null 2>&1; then
		regen_tmp="$(mktemp -d)"
		mkdir -p "$regen_tmp/tools" "$regen_tmp/tex"
		cp tools/make_bench_assets.py "$regen_tmp/tools/make_bench_assets.py"
		(cd "$regen_tmp" && python3 tools/make_bench_assets.py >/dev/null)
		for f in atlas backdrop pattern icon; do
			if ! cmp -s "$regen_tmp/tex/$f.tga" "tex/$f.tga"; then
				rm -rf "$regen_tmp"
				echo "  FAIL tex/$f.tga differs from tools/make_bench_assets.py output" >&2
				exit 1
			fi
		done
		rm -rf "$regen_tmp"
		echo "  procedural textures reproduce byte-for-byte"
	else
		echo "  skipped (Pillow/numpy not installed)"
	fi
else
	echo "  (asset regeneration check skipped for filtered run)"
fi

echo "ALL TESTS PASSED"
