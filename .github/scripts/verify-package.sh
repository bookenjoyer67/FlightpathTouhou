#!/usr/bin/env bash
# Verify a packaged FlightpathTouhou addon zip or launchers asset zip.
#
# Usage:
#   verify-package.sh <zip> [expected-version]
#       Addon zip: addon files + tools/extract_data.py + tools/install_data.py
#       + tools/inspect_replay.py, and no dev/CI/private files or one-click
#       launchers.
#   verify-package.sh --launchers <zip> [expected-version]
#       Launchers asset zip: exactly the three launchers, both tools and
#       LAUNCHERS.txt under a single top-level FlightpathTouhou/ folder.
set -euo pipefail

mode="addon"
if [[ "${1:-}" == "--launchers" ]]; then
    mode="launchers"
    shift
fi

zipfile="${1:-}"
expected_version="${2:-}"
if [[ -z "$zipfile" || ! -f "$zipfile" ]]; then
    if [[ "$mode" == "launchers" ]]; then
        echo "Usage: $0 --launchers <zip> [expected-version]" >&2
    else
        echo "Usage: $0 <zip> [expected-version]" >&2
    fi
    exit 1
fi

entries="$(unzip -Z1 "$zipfile")"
if [[ -z "$entries" ]]; then
    echo "Package is empty: $zipfile" >&2
    exit 1
fi

if grep -Eq '(^/|(^|/)\.\.(/|$))' <<< "$entries"; then
    echo "Package contains an absolute or parent-relative path" >&2
    exit 1
fi

top_levels="$(awk -F/ 'NF { print $1 }' <<< "$entries" | sort -u)"
if [[ "$top_levels" != "FlightpathTouhou" ]]; then
    echo "Package must contain a single top-level FlightpathTouhou/ folder, got:" >&2
    printf '%s\n' "$top_levels" >&2
    exit 1
fi

if [[ "$mode" == "launchers" ]]; then
    expected_files="$(
        printf '%s\n' \
            "FlightpathTouhou/Install FlightpathTouhou Data.command" \
            "FlightpathTouhou/Install FlightpathTouhou Data.bat" \
            "FlightpathTouhou/install_data.sh" \
            "FlightpathTouhou/tools/install_data.py" \
            "FlightpathTouhou/tools/extract_data.py" \
            "FlightpathTouhou/LAUNCHERS.txt" | sort
    )"
    actual_files="$(grep -v '/$' <<< "$entries" | sort)"
    if [[ "$actual_files" != "$expected_files" ]]; then
        echo "Launchers package must contain exactly the expected launcher asset files" >&2
        diff -u <(printf '%s\n' "$expected_files") <(printf '%s\n' "$actual_files") >&2 || true
        exit 1
    fi
    while IFS= read -r entry; do
        [[ -z "$entry" ]] && continue
        if [[ "$entry" == */ ]]; then
            case "$entry" in
                FlightpathTouhou/|FlightpathTouhou/tools/) ;;
                *)
                    echo "Launchers package contains an unexpected directory entry: $entry" >&2
                    exit 1
                    ;;
            esac
        else
            case "$entry" in
                "FlightpathTouhou/Install FlightpathTouhou Data.command"|\
                "FlightpathTouhou/Install FlightpathTouhou Data.bat"|\
                "FlightpathTouhou/install_data.sh"|\
                "FlightpathTouhou/tools/install_data.py"|\
                "FlightpathTouhou/tools/extract_data.py"|\
                "FlightpathTouhou/LAUNCHERS.txt") ;;
                *)
                    echo "Launchers package contains an unexpected file: $entry" >&2
                    exit 1
                    ;;
            esac
        fi
    done <<< "$entries"
    if [[ -n "$expected_version" ]]; then
        if ! unzip -p "$zipfile" FlightpathTouhou/LAUNCHERS.txt | grep -Fq "FlightpathTouhou $expected_version "; then
            echo "Launchers package LAUNCHERS.txt does not name expected version '$expected_version'" >&2
            exit 1
        fi
    fi
    echo "Verified launchers asset $zipfile: FlightpathTouhou ${expected_version:-version not checked}, 6 expected files"
    exit 0
fi

for required in \
    FlightpathTouhou/FlightpathTouhou.toc \
    FlightpathTouhou/src/core.lua \
    FlightpathTouhou/src/main.lua \
    FlightpathTouhou/tex/icon.tga \
    FlightpathTouhou/LICENSE.txt \
    FlightpathTouhou/NOTICE.md \
    FlightpathTouhou/README.md \
    FlightpathTouhou/CHANGELOG.md \
    FlightpathTouhou/tools/extract_data.py \
    FlightpathTouhou/tools/install_data.py \
    FlightpathTouhou/tools/inspect_replay.py \
    FlightpathTouhou/tools/replay_web/index.html \
    FlightpathTouhou/tools/replay_web/player.js \
    FlightpathTouhou/tools/replay_web/engine.js \
    FlightpathTouhou/tools/replay_web/renderer.js \
    FlightpathTouhou/tools/replay_web/build_bundle.py \
    FlightpathTouhou/tools/replay_web/serve.py \
    FlightpathTouhou/tools/replay_web/vendor/wasmoon.js \
    FlightpathTouhou/tools/replay_web/vendor/wasmoon-glue.js; do
    if ! grep -Fxq "$required" <<< "$entries"; then
        echo "Package is missing required file: $required" >&2
        exit 1
    fi
done

# tools/ ships the standalone data-pack extractor, easy installer, replay
# inspection tool and the static browser replay player files (HTML/JS/vendor
# runtime/build+serve scripts).  Dev-only replay_web files never ship.
while IFS= read -r entry; do
    [[ -z "$entry" ]] && continue
    case "$entry" in
        FlightpathTouhou/tools|FlightpathTouhou/tools/|FlightpathTouhou/tools/extract_data.py|FlightpathTouhou/tools/install_data.py|FlightpathTouhou/tools/inspect_replay.py) ;;
        FlightpathTouhou/tools/replay_web|FlightpathTouhou/tools/replay_web/|FlightpathTouhou/tools/replay_web/vendor|FlightpathTouhou/tools/replay_web/vendor/) ;;
        FlightpathTouhou/tools/replay_web/index.html|\
        FlightpathTouhou/tools/replay_web/style.css|\
        FlightpathTouhou/tools/replay_web/player.js|\
        FlightpathTouhou/tools/replay_web/renderer.js|\
        FlightpathTouhou/tools/replay_web/engine.js|\
        FlightpathTouhou/tools/replay_web/build_bundle.py|\
        FlightpathTouhou/tools/replay_web/serve.py|\
        FlightpathTouhou/tools/replay_web/README.md|\
        FlightpathTouhou/tools/replay_web/wow_mock.lua|\
        FlightpathTouhou/tools/replay_web/web_bridge.lua|\
        FlightpathTouhou/tools/replay_web/vendor/wasmoon.js|\
        FlightpathTouhou/tools/replay_web/vendor/wasmoon-glue.js|\
        FlightpathTouhou/tools/replay_web/vendor/WASMOON-LICENSE.txt) ;;
        FlightpathTouhou/tools/*)
            echo "Package contains a tools file that must not ship: $entry" >&2
            exit 1
            ;;
    esac
done <<< "$entries"

# One-click launchers are shipped only in the separate launchers asset zip,
# never in the addon zip (CurseForge rejects executable launchers).
for launcher in \
    "FlightpathTouhou/Install FlightpathTouhou Data.command" \
    "FlightpathTouhou/Install FlightpathTouhou Data.bat" \
    "FlightpathTouhou/install_data.sh"; do
    if grep -Fxq "$launcher" <<< "$entries"; then
        echo "Package must not contain one-click launcher (separate GitHub asset): $launcher" >&2
        exit 1
    fi
done

forbidden='(^|/)\.git(/|$)|(^|/)\.github(/|$)|(^|/)\.pkgmeta$|(^|/)\.gitignore$|(^|/)\.release[^/]*(/|$)|(^|/)tests(/|$)|(^|/)local(/|$)|(^|/)AGENTS\.md$|(^|/)HANDOFF\.md$|(^|/)handoff\.sh$|(^|/)release\.sh$|(^|/)tools/[^/]+\.(sh|lua|pyc)$|(^|/)tools/(bump_version\.sh|lua_oracle_trace\.lua|make_bench_assets\.py|oracle[^/]*|render_bench\.lua|build_addon_zip\.sh|build_launchers_zip\.sh|__pycache__)(/|$)|(^|/)tools/__pycache__/|(^|/)tools/replay_web/(node_modules|shots|__pycache__)(/|$)|(^|/)tools/replay_web/(webdata\.js|fixture\.txt|package(-lock)?\.json|test_[^/]*\.js|dev_[^/]*\.(js|lua))$|(^|/)Install FlightpathTouhou Data\.(bat|command)$|(^|/)install_data\.sh$|(^|/)LAUNCHERS\.txt$|\.(zip|sha256|ogg|dat|exe)$'
if grep -Eiq "$forbidden" <<< "$entries"; then
    echo "Package contains files that must not ship:" >&2
    grep -Ei "$forbidden" <<< "$entries" >&2
    exit 1
fi

toc="$(unzip -p "$zipfile" FlightpathTouhou/FlightpathTouhou.toc | tr -d '\r')"
toc_files=()
while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    if [[ "$line" == *" "* || "$line" == *$'\t'* ]]; then
        echo "Unsupported TOC entry with inline arguments in FlightpathTouhou.toc: $line" >&2
        exit 1
    fi
    rel="${line//\\//}"
    if [[ "$rel" == /* || "$rel" == *..* ]]; then
        echo "Unsupported TOC entry path in FlightpathTouhou.toc: $line" >&2
        exit 1
    fi
    toc_files+=("$rel")
    if ! grep -Fxq "FlightpathTouhou/$rel" <<< "$entries"; then
        echo "TOC FlightpathTouhou.toc lists a file missing from the package: $line" >&2
        exit 1
    fi
done <<< "$toc"

if [[ "${#toc_files[@]}" -eq 0 ]]; then
    echo "FlightpathTouhou.toc has no Lua entries" >&2
    exit 1
fi

toc_lua="$(printf '%s\n' "${toc_files[@]}" | sort)"
# The browser replay player ships its own Lua bridge/mock files under
# tools/replay_web/ (not WoW TOC modules); every other packaged .lua file is a TOC entry.
zip_lua="$(grep '^FlightpathTouhou/.*\.lua$' <<< "$entries" | grep -v '^FlightpathTouhou/tools/replay_web/' | sed 's#^FlightpathTouhou/##' | sort)"
if [[ "$toc_lua" != "$zip_lua" ]]; then
    echo "Packaged Lua files and TOC entries do not match for FlightpathTouhou" >&2
    diff -u <(printf '%s\n' "$toc_lua") <(printf '%s\n' "$zip_lua") >&2 || true
    exit 1
fi

toc_version_count="$(grep -c '^## Version:' <<< "$toc" || true)"
toc_version="$(sed -n -E 's/^## Version:[[:space:]]*//p' <<< "$toc")"
if [[ "$toc_version_count" -ne 1 || -z "$toc_version" ]]; then
    echo "Expected exactly one '## Version:' line in FlightpathTouhou/FlightpathTouhou.toc, got: '$toc_version' ($toc_version_count lines)" >&2
    exit 1
fi

core_src="$(unzip -p "$zipfile" FlightpathTouhou/src/core.lua | tr -d '\r')"
core_version_count="$(grep -c '^T\.VERSION = ' <<< "$core_src" || true)"
core_version="$(sed -n -E 's/^T\.VERSION = "([^"]+)"$/\1/p' <<< "$core_src")"
if [[ "$core_version_count" -ne 1 || -z "$core_version" ]]; then
    echo "Expected exactly one 'T.VERSION = \"...\"' line in FlightpathTouhou/src/core.lua, got: '$core_version' ($core_version_count lines)" >&2
    exit 1
fi
if [[ "$toc_version" != "$core_version" ]]; then
    echo "Version mismatch in FlightpathTouhou: TOC='$toc_version', Core.lua='$core_version'" >&2
    exit 1
fi
if [[ -n "$expected_version" && "$toc_version" != "$expected_version" ]]; then
    echo "Packaged version '$toc_version' does not match expected '$expected_version'" >&2
    exit 1
fi

cf_project="$(sed -n -E 's/^## X-Curse-Project-ID:[[:space:]]*//p' <<< "$toc")"
if [[ "$cf_project" != "1906649" ]]; then
    echo "Unexpected CurseForge project ID in TOC: '$cf_project' (expected 1906649)" >&2
    exit 1
fi

echo "Verified $zipfile: FlightpathTouhou ${toc_version}, ${#toc_files[@]} TOC entries, CurseForge project ${cf_project}"
