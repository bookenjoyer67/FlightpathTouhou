#!/usr/bin/env bash
# Validate a release tag, extract its changelog section, stamp the build, and
# create packager metadata that uses that section as the release notes.
set -euo pipefail

version="${1:-}"
if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "Release tags must be plain major.minor.patch without a 'v' prefix, got: '$version'" >&2
    exit 1
fi

if [[ -n "${GITHUB_REF_NAME:-}" && "$GITHUB_REF_NAME" != "$version" ]]; then
    echo "Version '$version' does not match ref '$GITHUB_REF_NAME'" >&2
    exit 1
fi

cd "$(git rev-parse --show-toplevel)"

tag_ref="refs/tags/$version"
if ! git rev-parse -q --verify "$tag_ref" >/dev/null; then
    echo "Missing tag '$version'" >&2
    exit 1
fi
if [[ "$(git cat-file -t "$tag_ref")" != "tag" ]]; then
    echo "Tag '$version' must be annotated (git tag -a $version -m \"...\")" >&2
    exit 1
fi

tag_commit="$(git rev-parse --verify "$tag_ref^{commit}")"
git fetch --no-tags --quiet origin "+refs/heads/main:refs/remotes/origin/main"
if ! git merge-base --is-ancestor "$tag_commit" refs/remotes/origin/main; then
    echo "Tag '$version' ($tag_commit) is not reachable from origin/main; refusing to publish" >&2
    exit 1
fi

heading_prefix="## $version"
heading_count="$(awk -v prefix="$heading_prefix" '
    index($0, prefix) == 1 {
        rest = substr($0, length(prefix) + 1)
        if (rest == "" || rest ~ /^[[:space:]]/) n++
    }
    END { print n + 0 }
' CHANGELOG.md)"
if [[ "$heading_count" -ne 1 ]]; then
    echo "CHANGELOG.md must contain exactly one '## $version - <date>' section (found $heading_count)" >&2
    exit 1
fi

heading_line="$(awk -v prefix="$heading_prefix" '
    index($0, prefix) == 1 {
        rest = substr($0, length(prefix) + 1)
        if (rest == "" || rest ~ /^[[:space:]]/) { print; exit }
    }
' CHANGELOG.md | tr -d '\r')"
heading_re="^## ${version//./\\.} - [0-9]{4}-[0-9]{2}-[0-9]{2}$"
if [[ ! "$heading_line" =~ $heading_re ]]; then
    echo "CHANGELOG.md section for $version must use heading format '## $version - YYYY-MM-DD', got: '$heading_line'" >&2
    exit 1
fi

notes_tmp="$(mktemp)"
trap 'rm -f "$notes_tmp"' EXIT
awk -v prefix="## $version - " '
    index($0, prefix) == 1 && !capture { capture = 1; next }
    capture && /^## / { exit }
    capture { print }
' CHANGELOG.md | tr -d '\r' | sed '/./,$!d' > "$notes_tmp"

if ! grep -q '[^[:space:]]' "$notes_tmp"; then
    echo "The '$heading_prefix' section in CHANGELOG.md is empty" >&2
    exit 1
fi

{
    printf '# FlightpathTouhou %s\n\n' "$version"
    cat "$notes_tmp"
} > .release-notes.md

if [[ ! -f .pkgmeta ]]; then
    echo "Missing .pkgmeta" >&2
    exit 1
fi
add_notes=1
add_meta=1
if grep -Eq '^[[:space:]]+-[[:space:]]+\.release-notes\.md[[:space:]]*$' .pkgmeta; then
    add_notes=0
fi
if grep -Eq '^[[:space:]]+-[[:space:]]+\.release-pkgmeta\.yaml[[:space:]]*$' .pkgmeta; then
    add_meta=0
fi

awk -v add_notes="$add_notes" -v add_meta="$add_meta" '
    function add_missing() {
        if (add_notes) print "  - .release-notes.md"
        if (add_meta) print "  - .release-pkgmeta.yaml"
        add_notes = 0
        add_meta = 0
    }
    /^ignore:/ { in_ignore = 1; print; next }
    in_ignore && /^[[:space:]]+-[[:space:]]/ { print; next }
    {
        if (in_ignore) {
            add_missing()
            in_ignore = 0
        }
        print
    }
    END {
        if (in_ignore) add_missing()
    }
' .pkgmeta > .release-pkgmeta.yaml

for required_easy in \
    "tools/extract_data.py" \
    "tools/install_data.py" \
    "tools/inspect_replay.py" \
    "tools/replay_web/index.html" \
    "tools/replay_web/player.js" \
    "tools/replay_web/engine.js" \
    "tools/replay_web/renderer.js" \
    "tools/replay_web/vendor/wasmoon.js" \
    "tools/replay_web/vendor/wasmoon-glue.js"; do
    if grep -Fxq "  - $required_easy" .release-pkgmeta.yaml; then
        echo ".release-pkgmeta.yaml must not ignore required shipped tool: $required_easy" >&2
        exit 1
    fi
done
for excluded_rw in \
    "tools/replay_web/node_modules" \
    "tools/replay_web/webdata.js" \
    "tools/replay_web/shots"; do
    if ! grep -Fxq "  - $excluded_rw" .release-pkgmeta.yaml; then
        echo ".release-pkgmeta.yaml must ignore replay_web dev artifact: $excluded_rw" >&2
        exit 1
    fi
done

# The addon zip must never ship runnable launchers (CurseForge rejects them);
# tools/build_launchers_zip.sh packages them separately for the GitHub release.
for excluded_launcher in \
    "Install FlightpathTouhou Data.command" \
    "Install FlightpathTouhou Data.bat" \
    "install_data.sh"; do
    if ! grep -Fxq "  - $excluded_launcher" .release-pkgmeta.yaml; then
        echo ".release-pkgmeta.yaml must ignore one-click launcher (separate GitHub asset): $excluded_launcher" >&2
        exit 1
    fi
done
for excluded_tool in \
    "tools/build_addon_zip.sh" \
    "tools/build_launchers_zip.sh"; do
    if ! grep -Fxq "  - $excluded_tool" .release-pkgmeta.yaml; then
        echo ".release-pkgmeta.yaml must ignore non-shipping tool: $excluded_tool" >&2
        exit 1
    fi
done

cat >> .release-pkgmeta.yaml <<'YAML'

manual-changelog:
  filename: .release-notes.md
  markup-type: markdown
changelog-title: FlightpathTouhou
YAML

bash .github/scripts/stamp-version.sh "$version"
echo "Prepared release notes and packager metadata for FlightpathTouhou ${version}"
