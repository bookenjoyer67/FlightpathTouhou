#!/usr/bin/env bash
# Build the separate GitHub-release launchers asset zip deterministically from
# tracked repo files. The normal addon zip must not contain these executable
# launchers (CurseForge rejects them in mod packages).
#
# Usage: tools/build_launchers_zip.sh <version> <output-zip>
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

launchers=(
    "Install FlightpathTouhou Data.command"
    "Install FlightpathTouhou Data.bat"
    "install_data.sh"
)
tools_to_ship=(
    "tools/install_data.py"
    "tools/extract_data.py"
)

# Only known tracked repo files may enter the asset.
for rel in "${launchers[@]}" "${tools_to_ship[@]}"; do
    if ! git ls-files --error-unmatch -- "$rel" >/dev/null 2>&1; then
        echo "required launcher asset file is not tracked: $rel" >&2
        exit 1
    fi
done

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/$name/tools"
for rel in "${launchers[@]}" "${tools_to_ship[@]}"; do
    cp "$root/$rel" "$stage/$name/$rel"
done
chmod +x \
    "$stage/$name/Install FlightpathTouhou Data.command" \
    "$stage/$name/install_data.sh" \
    "$stage/$name/tools/install_data.py" \
    "$stage/$name/tools/extract_data.py"

cat > "$stage/$name/LAUNCHERS.txt" <<EOF
$name $version - one-click data-pack installer launchers
==============================================================

These files are not part of the normal $name addon zip (CurseForge
rejects executable launcher files in mod packages). They are a separate
GitHub release asset.

Install:
1. Install the normal $name addon into
   World of Warcraft/_forever_/Interface/AddOns/$name/
   (unzip $name-<version>.zip there, or install it through CurseForge).
2. Extract this launchers zip over that same Interface/AddOns/ folder so it
   merges into the existing Interface/AddOns/$name/ folder: it adds the
   launchers at the addon root, LAUNCHERS.txt, tools/install_data.py and
   tools/extract_data.py.
3. Run the launcher for your system inside Interface/AddOns/$name/:
   - Windows: Install FlightpathTouhou Data.bat
   - macOS:   Install FlightpathTouhou Data.command
   - Linux:   install_data.sh

The launcher finds your Touhou 6 zip/folder and WoW AddOns folder, builds
the private FlightpathTouhou_Data pack from your own game copy, and copies
it into Interface/AddOns/. Manual command-line use of tools/extract_data.py
is unchanged; see README.md in the addon folder.
EOF
chmod 644 "$stage/$name/LAUNCHERS.txt"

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

bash "$root/.github/scripts/verify-package.sh" --launchers "$out" "$version"
