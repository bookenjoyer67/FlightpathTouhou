#!/usr/bin/env bash
# Mechanically bump the addon version across the repo's version-sync
# locations. Only updates current-version markers (not CHANGELOG history or
# historical release notes). Fails loudly without writing if any required
# pattern is missing or the old->new occurrence counts do not verify.
#
#   ./tools/bump_version.sh <newversion>     e.g. ./tools/bump_version.sh 0.53.0
#
# A re-run with the current version is a verified no-op.
set -euo pipefail

if [ "$#" -ne 1 ]; then
	echo "usage: $0 <newversion>" >&2
	exit 2
fi
if ! command -v python3 >/dev/null 2>&1; then
	echo "bump_version.sh: python3 is required" >&2
	exit 1
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
exec python3 - "$1" "$root" <<'PY'
import glob
import os
import re
import sys

new_version = sys.argv[1]
root = sys.argv[2]

if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", new_version):
    sys.stderr.write("bump_version.sh: version must be X.Y.Z, got %r\n" % new_version)
    sys.exit(2)

toc_path = "FlightpathTouhou.toc"
toc_src = open(toc_path, encoding="utf-8").read()
m = re.search(r"^## Version: *([0-9]+\.[0-9]+\.[0-9]+)\r?$", toc_src, re.M)
if not m:
    sys.stderr.write("bump_version.sh: could not find '## Version: X.Y.Z' in %s\n" % toc_path)
    sys.exit(1)
old_version = m.group(1)
esc_old = re.escape(old_version)
esc_new = re.escape(new_version)

# (file, pattern, replacement, required_count, label, flags)
# Missing patterns are hard errors. AGENTS.md and HANDOFF.md are gitignored
# local notes that may be absent in CI checkouts, so their files are optional.
specs = []

OPTIONAL_FILES = ("AGENTS.md", "HANDOFF.md")


def add(path, pattern, repl, count, label, optional=False):
    if path in OPTIONAL_FILES and not os.path.exists(path):
        return
    specs.append((path, pattern, repl, count, label, optional))


add(toc_path,
    r"^(## Version: *)" + esc_old + r"(\r?)$",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "toc Version line", re.M)

add("src/core.lua",
    r'(T\.VERSION = ")' + esc_old + r'(")',
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "T.VERSION")

add("tests/run.sh",
    r'("Version: )' + esc_old + r'(")',
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "manifest assertion")

add("README.md",
    r"(\*\*Current status: )" + esc_old,
    lambda mm: mm.group(1) + new_version,
    1, "current status marker")

add("README.md",
    r"(- Or unzip `dist/FlightpathTouhou-)" + esc_old + r"(\.zip` there\.)",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "manual install zip example")

add("NOTICE.md",
    r"(\bVersion )" + esc_old + r"( ships\b)",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "release provenance version")

add("NOTICE.md",
    r"(the )" + esc_old + r"( [A-Za-z])",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "provenance version reference")

add("AGENTS.md",
    r"(currently at \*\*)" + esc_old + r"(\*\*)",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "project status version")

add("HANDOFF.md",
    r"(addon \*\*)" + esc_old + r"(\*\*)",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "snapshot version")

add("HANDOFF.md",
    r"(latest release `\.\./dist/FlightpathTouhou-)" + esc_old + r"(\.zip`)",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "snapshot release zip")

add("HANDOFF.md",
    r"(Working today \()" + esc_old + r"(;)",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "working-today version")

add("HANDOFF.md",
    r"(\(addon )" + esc_old + r"(, private data pack\b)",
    lambda mm: mm.group(1) + new_version + mm.group(2),
    1, "start-prompt addon version")

# Test files: all expected VERSION strings and bench export headers.
test_files = sorted(glob.glob("tests/test_*.lua"))
if not test_files:
    sys.stderr.write("bump_version.sh: no tests/test_*.lua files found\n")
    sys.exit(1)

contents = {}


def get_content(path):
    if path not in contents:
        contents[path] = open(path, encoding="utf-8").read()
        return contents[path]
    return contents[path]


def apply_required(path, pattern, repl, expected_count, label, flags=0):
    """Apply a regex substitution that must match exactly expected_count."""
    src = get_content(path)
    ms = list(re.finditer(pattern, src, flags))
    if len(ms) != expected_count:
        sys.stderr.write(
            "bump_version.sh: %s (%s): expected %d match(es) of %r for %s, found %d\n"
            % (path, label, expected_count, pattern, old_version, len(ms)))
        sys.exit(1)
    if callable(repl):
        out = re.sub(pattern, repl, src, flags=flags)
    else:
        out = re.sub(pattern, repl, src, flags=flags)
    contents[path] = out
    return len(ms)


def check_or_noop():
    """When target == current, verify the same sync locations are consistent."""
    errors = []

    def expect(path, pattern, label):
        if path in OPTIONAL_FILES and not os.path.exists(path):
            return
        src = open(path, encoding="utf-8").read()
        if not re.search(pattern, src):
            errors.append("%s: missing %s (%s)" % (path, label, pattern))

    expect(toc_path, r"(?m)^## Version: *" + esc_new + r"\r?$", "toc Version line")
    expect("src/core.lua", r'T\.VERSION = "' + esc_new + r'"', "T.VERSION")
    expect("tests/run.sh", r'"Version: ' + esc_new + r'"', "manifest assertion")
    expect("README.md", r"\*\*Current status: " + esc_new, "current status marker")
    expect("README.md", r"dist/FlightpathTouhou-" + esc_new + r"\.zip", "manual install zip example")
    expect("NOTICE.md", r"\bVersion " + esc_new + r" ships\b", "release provenance version")
    expect("AGENTS.md", r"currently at \*\*" + esc_new + r"\*\*", "project status version")
    expect("HANDOFF.md", r"addon \*\*" + esc_new + r"\*\*", "snapshot version")
    expect("HANDOFF.md", r"Working today \(" + esc_new + r";", "working-today version")
    expect("HANDOFF.md", r"\(addon " + esc_new + r", private data pack\b", "start-prompt addon version")
    # Test expectations must all name the current version.
    for path in test_files:
        src = open(path, encoding="utf-8").read()
        for mm in re.finditer(r'H\.eq\(T\.VERSION, "([^"]+)"', src):
            if mm.group(1) != new_version:
                errors.append("%s: T.VERSION expectation is %s, expected %s"
                              % (path, mm.group(1), new_version))
        for mm in re.finditer(r"addon=([^|]+)\|", src):
            if mm.group(1) != new_version and "FPTBENCH" in src:
                # Only FPTBENCH export headers carry the addon version.
                errors.append("%s: bench addon version is %s, expected %s"
                              % (path, mm.group(1), new_version))
    if errors:
        sys.stderr.write("bump_version.sh: current version %s is not in sync:\n" % old_version)
        for e in errors:
            sys.stderr.write("  - %s\n" % e)
        sys.exit(1)
    print("bump_version: already at %s; all version-sync locations verified (no changes)" % old_version)
    sys.exit(0)


if new_version == old_version:
    check_or_noop()

# Apply all required static patterns first.
replacements = []
for path, pattern, repl, count, label, flags in specs:
    n = apply_required(path, pattern, repl, count, label, flags)
    replacements.append((path, label, n))

# tests/test_*.lua expected VERSION strings and FPTBENCH addon headers.
version_re = re.compile(r'(H\.eq\(T\.VERSION, ")' + esc_old + r'(")')
bench_re = re.compile(r'(\|addon=)' + esc_old + r'(\|)')
test_files_changed = 0
test_replacements = 0
for path in test_files:
    src = open(path, encoding="utf-8").read()
    n1 = len(version_re.findall(src))
    n2 = len(bench_re.findall(src))
    if n1 + n2 == 0:
        continue
    out = version_re.sub(lambda mm: mm.group(1) + new_version + mm.group(2), src)
    out = bench_re.sub(lambda mm: mm.group(1) + new_version + mm.group(2), out)
    contents[path] = out
    replacements.append((path, "test expected version", n1 + n2))
    test_files_changed += 1
    test_replacements += n1 + n2

# Must have updated at least one test expectation (boot test etc.).
if test_replacements == 0:
    sys.stderr.write("bump_version.sh: no tests/test_*.lua expected VERSION strings matched %s\n" % old_version)
    sys.exit(1)

# Optional: FlightpathTouhou.toc ## Notes version prefix ("v0.52.0:").
toc_now = contents[toc_path]
toc_lines = toc_now.splitlines(keepends=True)
notes_re = re.compile(r"(## Notes:.*?\bv)" + esc_old + r"(:)", re.S)
notes_line = None
for i, line in enumerate(toc_lines):
    if line.startswith("## Notes:"):
        notes_line = i
        break
if notes_line is not None:
    pat = re.compile(r"(\bv)" + esc_old + r"(:)")
    ms = list(pat.finditer(toc_lines[notes_line]))
    if ms:
        line_new, nsub = pat.subn(lambda mm: mm.group(1) + new_version + mm.group(2),
                                  toc_lines[notes_line], count=1)
        toc_lines[notes_line] = line_new
        contents[toc_path] = "".join(toc_lines)
        replacements.append((toc_path, "## Notes version prefix", 1))

# Optional: handoff.sh if it embeds the current version in the NEXT TASK line.
handoff_src = get_content("handoff.sh")
task_re = re.compile(r"(real-client confirmation of )" + esc_old + r"( )")
all_task_re = re.compile(r"real-client confirmation of ([0-9]+\.[0-9]+\.[0-9]+) ")
if task_re.search(handoff_src):
    contents["handoff.sh"], nsub = task_re.subn(
        lambda mm: mm.group(1) + new_version + mm.group(2), handoff_src, count=1)
    replacements.append(("handoff.sh", "NEXT TASK version", nsub))
elif all_task_re.search(handoff_src):
    sys.stderr.write("bump_version.sh: handoff.sh NEXT TASK line names %s, expected %s\n"
                     % (all_task_re.search(handoff_src).group(1), old_version))
    sys.exit(1)

# Verify old->new occurrence deltas per modified file before writing.
total_repl = 0
for path, label, n in replacements:
    total_repl += n
modified = sorted(set(path for path, _, _ in replacements))
if "FlightpathTouhou.toc" not in modified or "src/core.lua" not in modified:
    sys.stderr.write("bump_version.sh: core sync files unexpectedly unmodified\n")
    sys.exit(1)

errors = []
for path in modified:
    src = open(path, encoding="utf-8").read()
    out = contents[path]
    old_before, old_after = src.count(old_version), out.count(old_version)
    new_before, new_after = src.count(new_version), out.count(new_version)
    file_expected = sum(n for p, _, n in replacements if p == path)
    if old_after != old_before - file_expected:
        errors.append("%s: old occurrences %d -> %d, expected decrease by %d"
                      % (path, old_before, old_after, file_expected))
    if old_version in new_version:
        pass
    elif new_after != new_before + file_expected:
        errors.append("%s: new occurrences %d -> %d, expected increase by %d"
                      % (path, new_before, new_after, file_expected))

# Post-check: no expected test version strings retain the old version.
for path in modified:
    if path.startswith("tests/test_") and path.endswith(".lua"):
        out = contents[path]
        if re.search(r'H\.eq\(T\.VERSION, "' + esc_old + r'"', out):
            errors.append("%s: old T.VERSION expectation remains" % path)
        if re.search(r'\|addon=' + esc_old + r'\|', out):
            errors.append("%s: old bench addon header remains" % path)

if errors:
    sys.stderr.write("bump_version.sh: verification failed; no files written:\n")
    for e in errors:
        sys.stderr.write("  - %s\n" % e)
    sys.exit(1)

for path in modified:
    with open(path, "w", encoding="utf-8") as f:
        f.write(contents[path])

print("bump_version: %s -> %s (%d replacement(s) in %d file(s))"
      % (old_version, new_version, total_repl, len(modified)))
for path, label, n in replacements:
    print("  %-36s %-28s %d" % (path, label, n))
remaining = []
for path in modified:
    src = open(path, encoding="utf-8").read()
    c = src.count(old_version)
    if c:
        remaining.append("%s:%d" % (path, c))
if remaining:
    print("  historical/other occurrences of %s left untouched: %s"
          % (old_version, ", ".join(remaining)))
PY
