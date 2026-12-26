#!/usr/bin/env bash
# Build the deterministic Stage 1 reference oracle and prepare a run directory
# with the user's own Japanese 1.02h data. Nothing here is shipped or committed:
# the oracle lives under /tmp/fptouhou and the data comes from the user's zip.
#
#   tools/oracle_setup.sh
#
# Requirements: git, g++, make, cmake, curl/tar, sdl2 + SDL2_image development
# files (SDL2_ttf is built locally if missing), python3, and the user's game zip.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
work="${ORACLE_WORK:-/tmp/fptouhou}"
repo="$work/th06-headless"
tools_dir="$work/tools"
run_dir="${ORACLE_RUN_DIR:-/tmp/fptouhou/th06-run}"
commit="008cda4f4a2a93202e8f115f4bf10e3f8cb8dd10"
zip_path="${TOUHOU_ZIP:-$HOME/Documents/downloads/Touhou 6 - The Embodiment of Scarlet Devil.zip}"

mkdir -p "$tools_dir" "$run_dir"

if [ ! -d "$repo/.git" ]; then
	echo "== clone th06-headless @ $commit =="
	mkdir -p "$repo"
	git -C "$repo" init -q
	git -C "$repo" remote add origin https://github.com/N0zoM1z0/th06-headless.git
	git -C "$repo" fetch -q --depth 1 origin "$commit"
	git -C "$repo" checkout -q FETCH_HEAD
fi

if [ ! -x "$tools_dir/premake5" ]; then
	echo "== fetch premake5 =="
	curl -sSL -o "$tools_dir/premake.tar.gz" \
		https://github.com/premake/premake-core/releases/download/v5.0.0-beta2/premake-5.0.0-beta2-linux.tar.gz
	tar -xzf "$tools_dir/premake.tar.gz" -C "$tools_dir"
fi

sdl_include=""
sdl_libdir=""
if [ -f /usr/include/SDL2/SDL_ttf.h ]; then
	:
else
	if [ ! -f /tmp/fptouhou/sdl2_ttf-install/include/SDL2/SDL_ttf.h ]; then
		echo "== build SDL2_ttf into /tmp/fptouhou/sdl2_ttf-install =="
		[ -d "$work/sdl2_ttf/.git" ] || git clone -q --depth 1 --branch release-2.24.x \
			https://github.com/libsdl-org/SDL_ttf.git "$work/sdl2_ttf"
		cmake -S "$work/sdl2_ttf" -B "$work/sdl2_ttf/build" -DCMAKE_BUILD_TYPE=Release \
			-DCMAKE_INSTALL_PREFIX=/tmp/fptouhou/sdl2_ttf-install \
			-DSDL2TTF_VENDORED=OFF -DSDL2TTF_SAMPLES=OFF -DSDL2TTF_TESTS=OFF >/dev/null
		cmake --build "$work/sdl2_ttf/build" -j4 >/dev/null
		cmake --install "$work/sdl2_ttf/build" >/dev/null
	fi
	sdl_include="-I/tmp/fptouhou/sdl2_ttf-install/include"
	sdl_libdir="-L/tmp/fptouhou/sdl2_ttf-install/lib -Wl,-rpath,/tmp/fptouhou/sdl2_ttf-install/lib"
fi

if [ ! -x "$repo/th06" ]; then
	echo "== build th06-headless =="
	(cd "$repo" && PATH="$tools_dir:$PATH" premake5 gmake --no-asoundlib >/dev/null)
	PKG_CONFIG_PATH=/tmp/fptouhou/sdl2_ttf-install/lib/pkgconfig \
		CFLAGS="$sdl_include" CXXFLAGS="$sdl_include" LDFLAGS="$sdl_libdir" \
		make -C "$repo/build" config=release -j4 >/dev/null
fi

echo "== prepare run directory $run_dir =="
python3 - "$zip_path" "$run_dir" <<'PY'
import os
import sys
import zipfile

zip_path, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(os.path.expanduser(zip_path)) as z:
    wanted = [n for n in z.namelist() if n.upper().endswith(".DAT")]
    if len(wanted) < 6:
        raise SystemExit("expected six Japanese .DAT archives in %s" % zip_path)
    for name in wanted:
        base = name.rsplit("/", 1)[-1]
        with open(os.path.join(out, base), "wb") as f:
            f.write(z.read(name))
print("  DAT archives:", len(wanted))
PY

if [ ! -f "$run_dir/msgothic.ttc" ]; then
	font="$(find "$HOME/.local/share/Steam" /usr/share/fonts -name 'msgothic.ttc' 2>/dev/null | head -1 || true)"
	if [ -z "$font" ]; then
		echo "msgothic.ttc not found; place a Japanese font at $run_dir/msgothic.ttc" >&2
		exit 1
	fi
	cp "$font" "$run_dir/msgothic.ttc"
fi
ln -sf "$repo/th06" "$run_dir/th06-headless"
echo "oracle ready: $run_dir/th06-headless"
