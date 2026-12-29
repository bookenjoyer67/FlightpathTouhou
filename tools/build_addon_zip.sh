#!/usr/bin/env bash
# Build the installable addon zip deterministically from tracked repo files.
# The zip must not contain the three one-click launchers; those ship separately
# via tools/build_launchers_zip.sh.
#
# Usage: tools/build_addon_zip.sh <version> <output-zip>
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "usage: $0 <version> <output-zip>" >&2
    exit 2
fi
version="$1"
out="$2"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

name="FlightpathTouhou"
toc_version="$(sed -n 's/^## Version: *//p' "$name.toc" | tr -d '\r')"
if [ -z "$toc_version" ] || [ "$toc_version" != "$version" ]; then
    echo "version '$version' does not match FlightpathTouhou.toc version '$toc_version'" >&2
    exit 1
fi

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/$name/tools"

for item in "$name.toc" LICENSE.txt NOTICE.md README.md CHANGELOG.md src tex docs; do
    cp -R "$root/$item" "$stage/$name/"
done
cp "$root/tools/extract_data.py" "$stage/$name/tools/extract_data.py"
cp "$root/tools/install_data.py" "$stage/$name/tools/install_data.py"
cp "$root/tools/inspect_replay.py" "$stage/$name/tools/inspect_replay.py"
chmod +x "$stage/$name/tools/extract_data.py" "$stage/$name/tools/install_data.py" "$stage/$name/tools/inspect_replay.py"

# Self-contained browser replay player static files (HTML + player JS + vendored
# wasmoon runtime + build/serve scripts).  Dev-only files (node_modules,
# webdata.js, shots, test/dev scripts, package manifests, fixture replay) are
# deliberately not copied; verify-package.sh enforces the exact file set.
rw_src="$root/tools/replay_web"
rw_dst="$stage/$name/tools/replay_web"
mkdir -p "$rw_dst/vendor"
for rel in \
    index.html style.css player.js renderer.js engine.js \
    build_bundle.py serve.py README.md wow_mock.lua web_bridge.lua \
    vendor/wasmoon.js vendor/wasmoon-glue.js vendor/WASMOON-LICENSE.txt; do
    cp "$rw_src/$rel" "$rw_dst/$rel"
done

# Never ship editor or OS junk.
find "$stage" \( -name '.DS_Store' -o -name '*~' -o -name '*.swp' -o -name '__pycache__' -o -name '*.pyc' \) -prune -exec rm -rf {} +

# Verify every staged file comes from a tracked repo file (relative to the
# addon root); no untracked helper, private data or local pack can slip in.
while IFS= read -r rel; do
    [[ -z "$rel" ]] && continue
    if ! git ls-files --error-unmatch -- "$rel" >/dev/null 2>&1; then
        echo "staged file is not tracked in the repo: $rel" >&2
        exit 1
    fi
done < <(cd "$stage/$name" && find . -type f | sed 's#^\./##' | LC_ALL=C sort)

python3 - "$stage" "$name" "$out" <<'PY'
import os
import sys
import zipfile

stage, name, out = sys.argv[1], sys.argv[2], sys.argv[3]
base = os.path.join(stage, name)
files = []
for dirpath, dirnames, filenames in os.walk(base):
    dirnames.sort()
    for fn in sorted(filenames):
        full = os.path.join(dirpath, fn)
        rel = os.path.relpath(full, base).replace(os.sep, "/")
        files.append((rel, full))
files.sort()
out_dir = os.path.dirname(os.path.abspath(out))
os.makedirs(out_dir, exist_ok=True)
tmp = out + ".tmp"
with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED) as zf:
    for rel, full in files:
        st = os.stat(full)
        info = zipfile.ZipInfo(name + "/" + rel, date_time=(1980, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.create_system = 3
        mode = 0o755 if st.st_mode & 0o111 else 0o644
        info.external_attr = (0o100000 | mode) << 16
        with open(full, "rb") as fh:
            zf.writestr(info, fh.read())
os.replace(tmp, out)
PY

bash "$root/.github/scripts/verify-package.sh" "$out" "$version"
