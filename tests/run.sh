#!/usr/bin/env bash
# Static checks and the full offline test suite for Flightpath Touhou.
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
for required in ("Interface: 16001", "SavedVariables: FlightpathTouhouDB", "Version: 0.41.0"):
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

echo "== Offline tests =="
failed=0
for f in "$here"/test_*.lua; do
	name="$(basename "$f" .lua)"
	if out="$("$LUAJIT" "$f" 2>&1)"; then
		if printf '%s\n' "$out" | tail -n 1 | grep -q '^ALL OK:'; then
			echo "  PASS $name ($(printf '%s\n' "$out" | tail -n 1))"
		else
			echo "  FAIL $name (no ALL OK marker)"
			printf '%s\n' "$out" | tail -n 20
			failed=1
		fi
	else
		echo "  FAIL $name"
		printf '%s\n' "$out" | grep -E 'FAIL|luajit:|stack traceback' | head -n 8
		printf '%s\n' "$out" | tail -n 5
		failed=1
	fi
done
if [ "$failed" -ne 0 ]; then
	echo "Test suite FAILED" >&2
	exit 1
fi

echo "== Asset regeneration check =="
if command -v python3 >/dev/null 2>&1 && python3 -c 'import PIL, numpy' >/dev/null 2>&1; then
	tmp="$(mktemp -d)"
	trap 'rm -rf "$tmp"' EXIT
	mkdir -p "$tmp/tools" "$tmp/tex"
	cp tools/make_bench_assets.py "$tmp/tools/make_bench_assets.py"
	(cd "$tmp" && python3 tools/make_bench_assets.py >/dev/null)
	for f in atlas backdrop pattern icon; do
		if ! cmp -s "$tmp/tex/$f.tga" "tex/$f.tga"; then
			echo "  FAIL tex/$f.tga differs from tools/make_bench_assets.py output" >&2
			exit 1
		fi
	done
	echo "  procedural textures reproduce byte-for-byte"
else
	echo "  skipped (Pillow/numpy not installed)"
fi

echo "ALL TESTS PASSED"
