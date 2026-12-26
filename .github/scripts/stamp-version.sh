#!/usr/bin/env bash
# Write a release version into FlightpathTouhou.toc, src/core.lua, and every
# version-synced location via tools/bump_version.sh, then verify the TOC and
# runtime versions match the requested version.
set -euo pipefail

version="${1:-}"
if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "Version must be a plain major.minor.patch tag without a 'v' prefix, got: '$version'" >&2
    exit 1
fi

cd "$(git rev-parse --show-toplevel)"

if [[ ! -f tools/bump_version.sh ]]; then
    echo "Missing tools/bump_version.sh" >&2
    exit 1
fi
if [[ ! -f FlightpathTouhou.toc || ! -f src/core.lua ]]; then
    echo "Missing FlightpathTouhou.toc or src/core.lua" >&2
    exit 1
fi

bash tools/bump_version.sh "$version"

toc_file="$(tr -d '\r' < FlightpathTouhou.toc)"
toc_count="$(grep -Ec "^## Version:[[:space:]]*${version//./\\.}$" <<< "$toc_file" || true)"
toc_version="$(sed -n -E 's/^## Version:[[:space:]]*//p' <<< "$toc_file")"
if [[ "$toc_count" -ne 1 || "$toc_version" != "$version" ]]; then
    echo "FlightpathTouhou.toc version check failed: expected '$version', got '$toc_version' (matching lines: $toc_count)" >&2
    exit 1
fi

core_file="$(tr -d '\r' < src/core.lua)"
core_count="$(grep -Ec "^T\\.VERSION = \"${version//./\\.}\"$" <<< "$core_file" || true)"
core_version="$(sed -n -E 's/^T\.VERSION = "([^"]+)"$/\1/p' <<< "$core_file")"
if [[ "$core_count" -ne 1 || "$core_version" != "$version" ]]; then
    echo "src/core.lua version check failed: expected '$version', got '$core_version' (matching lines: $core_count)" >&2
    exit 1
fi

echo "Stamped FlightpathTouhou ${version} into FlightpathTouhou.toc, src/core.lua, and version-synced locations"
