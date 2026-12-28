#!/usr/bin/env python3
"""One-click installer for the FlightpathTouhou_Data addon pack.

This is the friendly, non-technical entry point.  It finds your own Japanese
Touhou 6 1.02h zip/folder, finds World of Warcraft's Interface/AddOns folder,
picks a CJK font and the helper tools automatically, builds the private data
pack with the normal extract_data.py code, and copies the finished folder into
AddOns.

The manual command line (tools/extract_data.py --zip ... --out ... --thtk ...)
is unchanged.  Everything in this file is additive and only runs from the easy
installer/launchers.  Requirements that used to need manual setup on this path
are handled automatically:
  * Pillow is installed to the user site if it is missing.
  * thtk is used when available; otherwise a pure-Python TH06 DAT extractor
    (the DAT/ANM/MSG parsers in extract_data.py are already pure Python) is
    used instead.
  * ffmpeg is used when available; otherwise a pinned static build is
    downloaded for this OS/architecture and verified against a pinned SHA-256
    before it is ever used.

No game data is downloaded or redistributed by this installer.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib
import importlib.util
import io
import os
import platform
import shutil
import site
import stat
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

PACK_NAME = "FlightpathTouhou_Data"
EXE_NAME = "東方紅魔郷.exe"
DAT_NAMES = [
    "紅魔郷CM.DAT",
    "紅魔郷ED.DAT",
    "紅魔郷IN.DAT",
    "紅魔郷MD.DAT",
    "紅魔郷ST.DAT",
    "紅魔郷TL.DAT",
]
DEFAULT_STAGES = "1,2,3,4,5,6,7"
TOOLS_DIR = Path(__file__).resolve().parent
EXTRACT_SCRIPT = TOOLS_DIR / "extract_data.py"

# --------------------------------------------------------------------------- pinned ffmpeg downloads
# Every entry is a release asset pinned to an immutable release/tag and its
# GitHub-published SHA-256 digest.  Nothing is downloaded on the manual path.
# BtbN GPL static builds cover Windows/Linux (x64 + arm64); the macOS builds
# are the pinned ffmpeg-static 6.1.1 assets (built from static evermeet/osxexperts
# binaries, x64 and Apple Silicon).
FFMPEG_BUILDS = {
    "windows-amd64": {
        "url": "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/"
               "autobuild-2026-12-27-12-42/ffmpeg-N-130976-g4bb3912254-win64-gpl.zip",
        "sha256": "ae909812df796c5df57ada303423e672dae82475b28d04a63663f03925b14a71",
        "archive": "zip",
        "exe": "ffmpeg.exe",
    },
    "windows-arm64": {
        "url": "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/"
               "autobuild-2026-12-27-12-42/ffmpeg-N-130976-g4bb3912254-winarm64-gpl.zip",
        "sha256": "66c09d1db9120a17b5f11d168fc80f8c001f6a51dc87581c212bce58b564ad68",
        "archive": "zip",
        "exe": "ffmpeg.exe",
    },
    "linux-amd64": {
        "url": "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/"
               "autobuild-2026-12-27-12-42/ffmpeg-N-130976-g4bb3912254-linux64-gpl.tar.xz",
        "sha256": "95a1cd3a8ea5310c43d83781424a65857a9db4b9a31f1233ce3a7e64c159c8b4",
        "archive": "tar.xz",
        "exe": "ffmpeg",
    },
    "linux-arm64": {
        "url": "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/"
               "autobuild-2026-12-27-12-42/ffmpeg-N-130976-g4bb3912254-linuxarm64-gpl.tar.xz",
        "sha256": "9ce476506487b2879b8c84a07be0f0fa55440fe104eb3e2e6b94f17b97e903a4",
        "archive": "tar.xz",
        "exe": "ffmpeg",
    },
    "macos-amd64": {
        "url": "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/ffmpeg-darwin-x64",
        "sha256": "ebdddc936f61e14049a2d4b549a412b8a40deeff6540e58a9f2a2da9e6b18894",
        "archive": None,
        "exe": "ffmpeg",
    },
    "macos-arm64": {
        "url": "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/ffmpeg-darwin-arm64",
        "sha256": "a90e3db6a3fd35f6074b013f948b1aa45b31c6375489d39e572bea3f18336584",
        "archive": None,
        "exe": "ffmpeg",
    },
}
FFMPEG_DOWNLOAD_PAGE = "https://ffmpeg.org/download.html"


class EasyInstallError(RuntimeError):
    """A friendly, user-facing installer error."""


class FFmpegDownloadError(EasyInstallError):
    """Raised when ffmpeg could not be downloaded or failed verification."""


# --------------------------------------------------------------------------- pure-Python TH06 DAT (thtk thdat)
class _BitReader:
    """MSB-first bit reader matching thtk's bits.c bitstream_read."""

    __slots__ = ("data", "pos", "byte", "bits")

    def __init__(self, data, pos=0):
        self.data = data
        self.pos = pos
        self.byte = 0
        self.bits = 0

    def read(self, count):
        if count > 25:
            high = self.read(24)
            rest = count - 24
            return (high << rest) | self.read(rest)
        while count > self.bits:
            c = self.data[self.pos] if self.pos < len(self.data) else 0
            self.pos += 1
            self.byte = (self.byte << 8) | c
            self.bits += 8
        self.bits -= count
        return (self.byte >> self.bits) & ((1 << count) - 1)


def _read_th06_uint32(reader):
    size = reader.read(2)
    return reader.read((size + 1) * 8)


def _read_th06_string(reader, max_len=255):
    out = bytearray()
    for _ in range(max_len):
        c = reader.read(8)
        if c == 0:
            break
        out.append(c)
    try:
        return out.decode("cp932")
    except UnicodeDecodeError:
        return out.decode("utf-8", "replace")


def _lzss_decompress(data, output_size):
    """Port of thtk's th_unlzss for TH06 archives (13-bit offset, 4-bit length)."""
    out = bytearray(output_size + 64)
    dict_buf = bytearray(0x2000)
    dict_head = 1
    pos = 0
    data_len = len(data)
    bitbuf = 0
    nbits = 0
    written = 0
    while written < output_size:
        # Read one flag bit.
        if nbits < 1:
            c = data[pos] if pos < data_len else 0
            pos += 1
            bitbuf = ((bitbuf << 8) | c) & 0xFFFFFFFF
            nbits += 8
        nbits -= 1
        flag = (bitbuf >> nbits) & 1
        if flag:
            if nbits < 8:
                while nbits < 8:
                    c = data[pos] if pos < data_len else 0
                    pos += 1
                    bitbuf = ((bitbuf << 8) | c) & 0xFFFFFFFF
                    nbits += 8
            nbits -= 8
            c = (bitbuf >> nbits) & 0xFF
            out[written] = c
            written += 1
            dict_buf[dict_head] = c
            dict_head = (dict_head + 1) & 0x1FFF
        else:
            while nbits < 17:
                c = data[pos] if pos < data_len else 0
                pos += 1
                bitbuf = ((bitbuf << 8) | c) & 0xFFFFFFFF
                nbits += 8
            nbits -= 17
            value = (bitbuf >> nbits) & 0x1FFFF
            match_offset = value >> 4
            if not match_offset:
                break
            match_len = (value & 0xF) + 3
            if written + match_len > len(out):
                out.extend(bytes(written + match_len - len(out)))
            for i in range(match_len):
                c = dict_buf[(match_offset + i) & 0x1FFF]
                out[written] = c
                written += 1
                dict_buf[dict_head] = c
                dict_head = (dict_head + 1) & 0x1FFF
    return bytes(out[:written])


def parse_th06_dat(data):
    """Parse a TH06 PBG3 archive, returning [(name, offset, size, zsize)]."""
    if len(data) < 4:
        raise ValueError("archive too short")
    if data[:4] != b"PBG3":
        raise ValueError("not a TH06 PBG3 archive (bad magic)")
    reader = _BitReader(data, 4)
    entry_count = _read_th06_uint32(reader)
    header_offset = _read_th06_uint32(reader)
    if entry_count > 100000 or header_offset >= len(data):
        raise ValueError("invalid TH06 archive header")
    reader = _BitReader(data, header_offset)
    entries = []
    for _ in range(entry_count):
        _unknown1 = _read_th06_uint32(reader)
        _unknown2 = _read_th06_uint32(reader)
        _extra = _read_th06_uint32(reader)
        offset = _read_th06_uint32(reader)
        size = _read_th06_uint32(reader)
        name = _read_th06_string(reader, 255)
        entries.append((name, offset, size, 0))
    # zsize is the distance to the next entry's offset (matching thdat th06_open).
    with_z = []
    for i, (name, offset, size, _zsize) in enumerate(entries):
        if i + 1 < len(entries):
            zsize = entries[i + 1][1] - offset
        else:
            zsize = len(data) - offset
        if offset < 0 or offset > len(data) or zsize < 0:
            raise ValueError("invalid TH06 archive entry offset")
        with_z.append((name, offset, size, zsize))
    return with_z


def extract_th06_dat(dat_path, dest_dir):
    """Pure-Python replacement for ``thdat -C dest -x 6 dat``.

    Writes every member byte-for-byte identical to thtk's thdat extraction and
    returns the list of extracted entry names.
    """
    dat_path = Path(dat_path)
    dest_dir = Path(dest_dir)
    data = dat_path.read_bytes()
    entries = parse_th06_dat(data)
    dest_dir.mkdir(parents=True, exist_ok=True)
    names = []
    for name, offset, size, zsize in entries:
        raw = _lzss_decompress(data[offset:offset + zsize], size)
        rel = name.replace("\\", "/").lstrip("/")
        if not rel or any(part in ("", ".", "..") for part in rel.split("/")):
            raise ValueError("unsafe entry name in archive: %r" % (name,))
        out = dest_dir / rel
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(raw)
        names.append(name)
    return names


# --------------------------------------------------------------------------- Pillow
def ensure_pillow(out=print, find_spec=None, run=None, python=None):
    """Make sure Pillow is importable, installing it to the user site if needed."""
    find_spec = find_spec or importlib.util.find_spec
    run = run or subprocess.run
    python = python or sys.executable
    if find_spec("PIL") is not None:
        return True
    out("Pillow (the Python image library) is needed to build the data pack.")
    out("Installing Pillow for your user account now (this only needs to happen once)...")
    try:
        proc = run([python, "-m", "pip", "install", "--user", "pillow"])
    except Exception as exc:
        raise EasyInstallError(
            "Pillow is missing and could not be installed automatically (%s).\n"
            "Install Python 3 from https://www.python.org/downloads/ and run:\n"
            "  python3 -m pip install --user pillow\n"
            "Then run this installer again." % (exc,)
        ) from exc
    rc = getattr(proc, "returncode", 0)
    if rc != 0:
        raise EasyInstallError(
            "Pillow is missing and automatic installation failed (pip exit code %s).\n"
            "Install it manually with:\n"
            "  python3 -m pip install --user pillow\n"
            "Or install Python 3 from https://www.python.org/downloads/" % (rc,)
        )
    try:
        user_site = site.getusersitepackages()
        if user_site and user_site not in sys.path:
            site.addsitedir(user_site)
    except Exception:
        pass
    importlib.invalidate_caches()
    if find_spec("PIL") is None:
        raise EasyInstallError(
            "Pillow was installed but Python still cannot import it.\n"
            "Try closing and rerunning this installer, or run:\n"
            "  python3 -m pip install --user pillow"
        )
    out("Pillow installed.")
    return True


# --------------------------------------------------------------------------- ffmpeg auto-download
def _sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _default_urlopen(url, timeout=60):
    req = urllib.request.Request(url, headers={"User-Agent": "FlightpathTouhou-installer/1.0"})
    return urllib.request.urlopen(req, timeout=timeout)


def download_verified(url, expected_sha256, dest, opener=None, out=print):
    """Download ``url`` to ``dest`` and verify its pinned SHA-256.

    On any failure the partial file is removed and FFmpegDownloadError (with
    the URL and help text) is raised.  It never runs the downloaded file.
    """
    dest = Path(dest)
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(dest.name + ".part")
    try:
        if tmp.exists():
            tmp.unlink()
    except OSError:
        pass
    opener = opener or _default_urlopen
    out("Downloading ffmpeg (needed once to convert music):")
    out("  " + url)
    try:
        resp = opener(url)
        try:
            with open(tmp, "wb") as f:
                while True:
                    chunk = resp.read(1 << 20)
                    if not chunk:
                        break
                    f.write(chunk)
        finally:
            closer = getattr(resp, "close", None)
            if closer:
                closer()
    except Exception as exc:
        try:
            if tmp.exists():
                tmp.unlink()
        except OSError:
            pass
        raise FFmpegDownloadError(
            "Could not download ffmpeg automatically from:\n"
            "  %s\n"
            "Reason: %s\n"
            "You can install ffmpeg yourself from %s and run the installer again."
            % (url, exc, FFMPEG_DOWNLOAD_PAGE)
        ) from exc
    actual = _sha256_file(tmp)
    if actual.lower() != expected_sha256.lower():
        try:
            tmp.unlink()
        except OSError:
            pass
        raise FFmpegDownloadError(
            "The downloaded ffmpeg failed its security check (SHA-256 mismatch).\n"
            "  URL:      %s\n"
            "  Expected: %s\n"
            "  Got:      %s\n"
            "Nothing was extracted or run. You can install ffmpeg manually from %s "
            "and run the installer again."
            % (url, expected_sha256, actual, FFMPEG_DOWNLOAD_PAGE)
        )
    os.replace(tmp, dest)
    return dest


def _normalize_platform(system=None, machine=None):
    system = (system or platform.system()).lower()
    if system.startswith("win"):
        system = "windows"
    elif system == "darwin" or system.startswith("mac"):
        system = "macos"
    elif system.startswith("linux"):
        system = "linux"
    machine = (machine or platform.machine()).lower()
    if machine in ("x86_64", "x64", "amd64"):
        machine = "amd64"
    elif machine in ("aarch64", "arm64"):
        machine = "arm64"
    return system, machine


def _find_ffmpeg_member(archive_path, kind, exe_name, out):
    """Extract the ffmpeg executable bytes from a verified zip/tar archive."""
    base = os.path.basename(exe_name).lower()
    if kind == "zip":
        with zipfile.ZipFile(archive_path) as zf:
            candidates = [i for i in zf.infolist()
                          if not i.is_dir() and os.path.basename(i.filename).lower() in (base, "ffmpeg", "ffmpeg.exe")]
            if not candidates:
                raise FFmpegDownloadError("The downloaded ffmpeg archive did not contain ffmpeg.")
            info = candidates[0]
            return zf.read(info)
    with tarfile.open(archive_path, "r:*") as tf:
        for member in tf.getmembers():
            if member.isfile() and os.path.basename(member.name).lower() in (base, "ffmpeg", "ffmpeg.exe"):
                f = tf.extractfile(member)
                if f is not None:
                    return f.read()
    raise FFmpegDownloadError("The downloaded ffmpeg archive did not contain ffmpeg.")


def ensure_ffmpeg(cache_dir=None, system=None, machine=None, which=None, opener=None,
                  builds=None, out=print):
    """Return a path to ffmpeg, downloading/verifying a pinned static build if absent."""
    which = which or shutil.which
    found = which("ffmpeg")
    if found:
        return found
    builds = FFMPEG_BUILDS if builds is None else builds
    system, machine = _normalize_platform(system, machine)
    key = "%s-%s" % (system, machine)
    spec = builds.get(key)
    if spec is None:
        supported = ", ".join(sorted(builds))
        raise FFmpegDownloadError(
            "ffmpeg was not found and there is no automatic download for %s/%s.\n"
            "Install ffmpeg yourself from %s and run the installer again.\n"
            "(Automatic downloads are available for: %s)"
            % (system, machine, FFMPEG_DOWNLOAD_PAGE, supported)
        )
    if cache_dir is None:
        xdg = os.environ.get("XDG_CACHE_HOME")
        base = Path(xdg) if xdg else Path.home() / ".cache"
        cache_dir = base / "flightpath-touhou" / "ffmpeg" / key
    cache_dir = Path(cache_dir)
    exe_path = cache_dir / spec["exe"]
    sidecar = cache_dir / (spec["exe"] + ".sha256")
    if exe_path.is_file() and sidecar.is_file():
        try:
            recorded = sidecar.read_text(encoding="utf-8").strip()
            if recorded and _sha256_file(exe_path) == recorded:
                if os.name != "nt":
                    try:
                        exe_path.chmod(exe_path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
                    except OSError:
                        pass
                return str(exe_path)
        except OSError:
            pass
        try:
            exe_path.unlink()
            sidecar.unlink()
        except OSError:
            pass
    archive_suffix = ".zip" if spec.get("archive") == "zip" else ".tar.xz"
    if spec.get("archive") is None:
        archive_suffix = ""
    download_path = cache_dir / ("download" + archive_suffix)
    verified = download_verified(spec["url"], spec["sha256"], download_path, opener=opener, out=out)
    if spec.get("archive"):
        binary = _find_ffmpeg_member(verified, spec["archive"], spec["exe"], out)
        exe_path.parent.mkdir(parents=True, exist_ok=True)
        exe_path.write_bytes(binary)
        try:
            verified.unlink()
        except OSError:
            pass
    else:
        os.replace(verified, exe_path)
    # The archive/download was hash-verified above; record the extracted binary
    # hash so future runs never execute a tampered cached binary either.
    binary_hash = _sha256_file(exe_path)
    sidecar.write_text(binary_hash + "\n", encoding="utf-8")
    if os.name != "nt":
        try:
            exe_path.chmod(exe_path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        except OSError:
            pass
    return str(exe_path)


# --------------------------------------------------------------------------- detection
def _strip_dropped_path(raw):
    s = str(raw).strip()
    if len(s) >= 2 and s[0] == s[-1] and s[0] in ("'", '"'):
        s = s[1:-1]
    if s.startswith("file://"):
        parsed = urllib.parse.urlparse(s)
        s = urllib.request.url2pathname(parsed.path)
    return Path(os.path.expanduser(s))


def _looks_like_game_name(name):
    low = name.lower()
    return any(k in low for k in ("touhou 6", "touhou6", "th06", "embodiment of scarlet", "eosd", "紅魔郷"))


def is_game_folder(path):
    path = Path(path)
    if not path.is_dir():
        return False
    if (path / EXE_NAME).is_file() and all((path / n).is_file() for n in DAT_NAMES):
        return True
    # Tolerate a partially copied folder for detection; the builder validates
    # the full archive contents and reports any missing files.
    if (path / EXE_NAME).is_file():
        return True
    if any((path / n).is_file() for n in DAT_NAMES):
        return True
    return _looks_like_game_name(path.name) and any(path.iterdir())


def is_game_zip(path):
    path = Path(path)
    if not path.is_file() or path.suffix.lower() != ".zip":
        return False
    try:
        with zipfile.ZipFile(path) as zf:
            names = [i.filename for i in zf.infolist() if not i.is_dir() and "/thcrap/" not in i.filename]
        bases = {n.rsplit("/", 1)[-1] for n in names}
        if EXE_NAME in bases or any(n in bases for n in DAT_NAMES):
            return True
    except Exception:
        pass
    return _looks_like_game_name(path.name)


def default_game_search_dirs(home=None):
    home = Path(home) if home is not None else Path.home()
    return [
        home / "Downloads",
        home / "Desktop",
        home / "Documents",
        home / "Documents" / "downloads",
    ]


def find_game_candidates(search_dirs=None, home=None):
    """Scan common user folders for Touhou 6 zips or extracted game folders."""
    dirs = list(search_dirs) if search_dirs is not None else default_game_search_dirs(home)
    seen = set()
    found = []
    for root in dirs:
        root = Path(root)
        if not root.is_dir():
            continue
        try:
            children = sorted(root.iterdir(), key=lambda p: p.name.lower())
        except OSError:
            continue
        for child in children:
            try:
                if child.is_dir():
                    ok = is_game_folder(child)
                else:
                    ok = is_game_zip(child)
            except OSError:
                ok = False
            if not ok:
                continue
            key = str(child.resolve())
            if key not in seen:
                seen.add(key)
                found.append(child)
    return found


def _wow_install_locations(home=None, env=None, system=None):
    home = Path(home) if home is not None else Path.home()
    env = os.environ if env is None else env
    system = (system or platform.system()).lower()
    candidates = []
    if system.startswith("win"):
        roots = []
        for var in ("ProgramFiles(x86)", "ProgramFiles", "ProgramW6432"):
            value = env.get(var)
            if value:
                roots.append(Path(value))
        if not roots:
            roots = [Path("C:/Program Files (x86)"), Path("C:/Program Files")]
        for root in roots:
            candidates.append(root / "World of Warcraft" / "_forever_")
            candidates.append(root / "World of Warcraft" / "_forever_")
            candidates.append(root / "World of Warcraft")
        local = env.get("LOCALAPPDATA")
        if local:
            candidates.append(Path(local) / "World of Warcraft" / "_forever_")
    elif system.startswith("darwin") or system.startswith("mac"):
        candidates.extend([
            Path("/Applications/World of Warcraft/_forever_"),
            home / "Applications" / "World of Warcraft" / "_forever_",
            Path("/Applications/World of Warcraft"),
        ])
    else:
        candidates.extend([
            home / ".wine" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
            home / ".wine" / "drive_c" / "Program Files" / "World of Warcraft" / "_forever_",
            home / "Games" / "battlenet" / "pfx" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
            home / "Games" / "battlenet" / "pfx" / "drive_c" / "Program Files" / "World of Warcraft" / "_forever_",
        ])
        patterns = [
            home / "Games" / "*" / "pfx" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
            home / "Games" / "*" / "pfx" / "drive_c" / "Program Files" / "World of Warcraft" / "_forever_",
            home / ".local" / "share" / "Steam" / "steamapps" / "compatdata" / "*" / "pfx" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
            home / ".local" / "share" / "Steam" / "steamapps" / "compatdata" / "*" / "pfx" / "drive_c" / "Program Files" / "World of Warcraft" / "_forever_",
            home / ".local" / "share" / "lutris" / "*" / "*" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
            home / ".var" / "app" / "*" / "*" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_",
        ]
        for pattern in patterns:
            try:
                candidates.extend(sorted(Path(home).glob(str(pattern.relative_to(home)))))
            except Exception:
                pass
    # Also handle being run directly from Interface/AddOns/FlightpathTouhou/tools.
    here = Path(__file__).resolve()
    if here.parent.parent.name == "FlightpathTouhou" and here.parent.parent.parent.name.lower() == "addons":
        candidates.insert(0, here.parent.parent.parent.parent)
    return candidates


def _addons_from_install(install_dir):
    install_dir = Path(install_dir)
    if install_dir.name.lower() == "addons" and install_dir.parent.name.lower() == "interface":
        return install_dir if install_dir.is_dir() else None
    if install_dir.name.lower() == "interface":
        candidate = install_dir / "AddOns"
        return candidate if candidate.is_dir() else None
    if install_dir.name == "_forever_":
        candidate = install_dir / "Interface" / "AddOns"
        return candidate if candidate.is_dir() else None
    candidate = install_dir / "_forever_" / "Interface" / "AddOns"
    if candidate.is_dir():
        return candidate
    candidate = install_dir / "Interface" / "AddOns"
    if candidate.is_dir():
        return candidate
    return None


def find_wow_addons(home=None, env=None, system=None, candidates=None):
    """Return detected World of Warcraft Interface/AddOns directories."""
    if candidates is None:
        candidates = _wow_install_locations(home=home, env=env, system=system)
    seen = set()
    found = []
    for cand in candidates:
        cand = Path(cand)
        addons = cand if (cand.name.lower() == "addons" and cand.parent.name.lower() == "interface") else _addons_from_install(cand)
        if addons is None or not addons.is_dir():
            continue
        key = str(addons.resolve())
        if key not in seen:
            seen.add(key)
            found.append(addons)
    return found


def normalize_addons_path(raw, create=True):
    """Turn a user-supplied WoW/AddOns path into the Interface/AddOns folder."""
    path = _strip_dropped_path(raw)
    if path.name.lower() == "addons" and path.parent.name.lower() == "interface":
        addons = path
    elif path.name.lower() == "interface":
        addons = path / "AddOns"
    elif (path / "Interface").is_dir() or path.name.lower() == "interface":
        addons = path / "Interface" / "AddOns"
    elif (path / "_forever_").is_dir():
        addons = path / "_forever_" / "Interface" / "AddOns"
    elif path.name == "_forever_":
        addons = path / "Interface" / "AddOns"
    else:
        addons = path / "Interface" / "AddOns"
    if create:
        addons.mkdir(parents=True, exist_ok=True)
    return addons


def default_addons_hint(home=None, env=None, system=None):
    locations = _wow_install_locations(home=home, env=env, system=system)
    for loc in locations:
        return Path(loc) / "Interface" / "AddOns"
    return None


# --------------------------------------------------------------------------- fonts
def font_candidates(home=None, env=None, system=None):
    home = Path(home) if home is not None else Path.home()
    env = os.environ if env is None else env
    system = (system or platform.system()).lower()
    out = []
    if env.get("FLIGHTPATH_FONT"):
        out.append(Path(env["FLIGHTPATH_FONT"]))
    # Same built-in candidates extract_data.py uses.
    out.extend([
        Path("/tmp/fptouhou/th06-run/msgothic.ttc"),
        Path("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"),
        Path("/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc"),
        Path("/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc"),
        Path("/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc"),
        Path("/usr/share/fonts/truetype/msgothic.ttc"),
        Path("msgothic.ttc"),
    ])
    out.extend([
        Path("/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc"),
        Path("/usr/share/fonts/wenquanyi/wqy-zenhei/wqy-zenhei.ttc"),
        Path("/usr/share/fonts/opentype/noto/NotoSansCJK-JP-Regular.otf"),
    ])
    if system.startswith("win"):
        windir = env.get("WINDIR") or env.get("SystemRoot") or "C:\\Windows"
        fonts = Path(windir) / "Fonts"
        out.extend([
            fonts / "msgothic.ttc",
            fonts / "msgothic.ttf",
            fonts / "meiryo.ttc",
            fonts / "YuGothM.ttc",
            fonts / "msyh.ttc",
            fonts / "simsun.ttc",
            home / "AppData" / "Local" / "Microsoft" / "Windows" / "Fonts" / "msgothic.ttc",
        ])
    elif system.startswith("darwin") or system.startswith("mac"):
        out.extend([
            Path("/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc"),
            Path("/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc"),
            Path("/System/Library/Fonts/Hiragino Sans GB.ttc"),
            Path("/System/Library/Fonts/Supplemental/Arial Unicode.ttf"),
            Path("/Library/Fonts/Arial Unicode.ttf"),
            Path("/Library/Fonts/msgothic.ttc"),
            home / "Library" / "Fonts" / "msgothic.ttc",
            home / "Library" / "Fonts" / "NotoSansCJKjp-Regular.otf",
            home / "Library" / "Fonts" / "NotoSansCJK-Regular.ttc",
        ])
    else:
        out.extend([
            home / ".local" / "share" / "fonts" / "msgothic.ttc",
            home / ".fonts" / "msgothic.ttc",
            home / ".wine" / "drive_c" / "windows" / "Fonts" / "msgothic.ttc",
        ])
        linux_patterns = [
            ".local/share/Steam/compatibilitytools.d/*/files/share/fonts/msgothic.ttc",
            ".local/share/Steam/steamapps/common/Proton*/files/share/fonts/msgothic.ttc",
            ".local/share/Steam/steamapps/compatdata/*/pfx/drive_c/windows/Fonts/msgothic.ttc",
            "Games/*/pfx/drive_c/windows/Fonts/msgothic.ttc",
            ".local/share/fonts/*Noto*CJK*",
            ".fonts/*Noto*CJK*",
        ]
        for pat in linux_patterns:
            try:
                out.extend(sorted(home.glob(pat)))
            except Exception:
                pass
    return out


def find_font_path(home=None, env=None, system=None):
    for path in font_candidates(home=home, env=env, system=system):
        try:
            if path.is_file():
                return path
        except OSError:
            pass
    return None


# --------------------------------------------------------------------------- thtk
def find_thtk_dir():
    """Find a built thtk directory if one exists; None means use pure Python."""
    for var in ("FLIGHTPATH_THTK", "THTK_DIR", "THTK"):
        value = os.environ.get(var)
        if value:
            p = Path(os.path.expanduser(value))
            if (p / "thdat" / "thdat").is_file() or (p / "thdat").is_file() or (p / "thdat.exe").is_file():
                return str(p)
    candidates = [
        Path("/tmp/fptouhou/thtk/build"),
        Path.home() / ".local" / "share" / "thtk" / "build",
        TOOLS_DIR / "thtk" / "build",
    ]
    for p in candidates:
        if (p / "thdat" / "thdat").is_file() or (p / "thdat").is_file() or (p / "thdat.exe").is_file():
            return str(p)
    found = shutil.which("thdat")
    if found:
        return str(Path(found).resolve().parent)
    return None


# --------------------------------------------------------------------------- prompts
def prompt_numbered(title, options, default=1, input_fn=input, out=print):
    options = list(options)
    if not options:
        raise EasyInstallError("nothing to choose from")
    if default < 1 or default > len(options):
        default = 1
    out(title)
    for i, opt in enumerate(options, start=1):
        out("  [%d] %s" % (i, opt))
    while True:
        try:
            raw = input_fn("Choose 1-%d [Enter = %d]: " % (len(options), default))
        except EOFError:
            return options[default - 1]
        text = str(raw).strip()
        if text == "":
            return options[default - 1]
        if text.isdigit():
            n = int(text)
            if 1 <= n <= len(options):
                return options[n - 1]
        out("Please enter a number from 1 to %d, or just press Enter." % len(options))


def prompt_path(message, default=None, input_fn=input, out=print, validate=None):
    default_path = _strip_dropped_path(default) if default is not None else None
    suffix = "\n[Enter = %s]" % default_path if default_path is not None else ""
    while True:
        try:
            raw = input_fn("%s%s\nPath: " % (message, suffix))
        except EOFError:
            if default_path is not None:
                return default_path
            raise EasyInstallError("No path was entered.\n" + message)
        text = str(raw).strip()
        if text == "":
            if default_path is not None:
                path = default_path
            else:
                out("Please enter a path.")
                continue
        else:
            path = _strip_dropped_path(text)
        if validate is not None and not validate(path):
            out("That path does not look right: %s" % path)
            out("Please try again (or drag the file/folder into this window).")
            continue
        return path


# --------------------------------------------------------------------------- build / copy
def load_extract_module():
    if str(TOOLS_DIR) not in sys.path:
        sys.path.insert(0, str(TOOLS_DIR))
    import extract_data  # noqa: F401  (imported only after Pillow is ensured)
    return extract_data


def copy_pack_to_addons(pack_dir, addons_dir, pack_name=PACK_NAME, out=print):
    """Replace AddOns/FlightpathTouhou_Data with the freshly built pack."""
    pack_dir = Path(pack_dir)
    addons_dir = Path(addons_dir)
    if not (pack_dir / "data.lua").is_file():
        raise EasyInstallError("The built data pack is incomplete (missing data.lua): %s" % pack_dir)
    addons_dir.mkdir(parents=True, exist_ok=True)
    dest = addons_dir / pack_name
    staging = addons_dir / (pack_name + ".installing")
    if staging.exists():
        shutil.rmtree(staging)
    shutil.copytree(pack_dir, staging)
    backup = addons_dir / (pack_name + ".old")
    if backup.exists():
        shutil.rmtree(backup)
    if dest.exists():
        if dest.is_dir():
            os.replace(dest, backup)
        else:
            dest.unlink()
    os.replace(staging, dest)
    if backup.exists():
        shutil.rmtree(backup)
    out("  Installed: %s" % dest)
    return dest


def run_easy_install(argv=None, input_fn=input, out=print):
    args = parse_args(argv)
    extract_data = load_extract_module()

    out("------------------------------------------------------------")
    out(" FlightpathTouhou Data Pack - Easy Installer")
    out("------------------------------------------------------------")
    out("This reads your own Japanese Touhou 6 (1.02h) game files and")
    out("installs the data pack into World of Warcraft. It does not")
    out("download the game. Just press Enter to accept each default.")
    out("")

    out("[1/7] Checking Pillow (image library)...")
    ensure_pillow(out=out)

    out("")
    out("[2/7] Looking for your Touhou 6 game zip or folder...")
    if args.source:
        source = _strip_dropped_path(args.source)
        if not source.exists():
            raise EasyInstallError("The game path you gave does not exist:\n  %s" % source)
    else:
        candidates = find_game_candidates()
        if len(candidates) == 1:
            source = candidates[0]
        elif len(candidates) > 1:
            out("  Found several possible Touhou 6 copies:")
            source = prompt_numbered("Which one should I use?", candidates, default=1,
                                     input_fn=input_fn, out=out)
        else:
            out("  I could not find it in Downloads, Desktop, Documents or Documents/downloads.")
            source = prompt_path(
                "Enter the Touhou 6 zip file or extracted game folder path\n"
                "(you can drag the zip/folder into this window):",
                default=None, input_fn=input_fn, out=out,
                validate=lambda p: p.exists(),
            )
    source = source.expanduser().resolve()
    if not source.exists():
        raise EasyInstallError("The game path does not exist:\n  %s" % source)
    out("  Using: %s" % source)

    out("")
    out("[3/7] Looking for World of Warcraft Interface/AddOns...")
    if args.wow_dir:
        addons_dir = normalize_addons_path(args.wow_dir)
    else:
        wow_cands = find_wow_addons()
        if len(wow_cands) == 1:
            addons_dir = wow_cands[0]
        elif len(wow_cands) > 1:
            out("  Found several WoW AddOns folders:")
            addons_dir = prompt_numbered("Which WoW install should I use?", wow_cands, default=1,
                                         input_fn=input_fn, out=out)
        else:
            out("  I could not find your World of Warcraft _forever_ AddOns folder automatically.")
            hint = default_addons_hint()
            raw = prompt_path(
                "Enter your World of Warcraft folder or its Interface/AddOns folder",
                default=str(hint) if hint else None, input_fn=input_fn, out=out,
            )
            addons_dir = normalize_addons_path(raw)
    out("  Using: %s" % addons_dir)

    out("")
    out("[4/7] Finding a Japanese/CJK font for text...")
    if args.font:
        font = Path(os.path.expanduser(args.font))
        if not font.is_file():
            raise EasyInstallError("The font file does not exist:\n  %s" % font)
    else:
        font = find_font_path()
        if font is None:
            out("  No CJK font was found automatically.")
            font = prompt_path(
                "Enter the path to msgothic.ttc or a Noto Sans CJK font\n"
                "(on Windows this is usually C:\\Windows\\Fonts\\msgothic.ttc):",
                default=None, input_fn=input_fn, out=out,
                validate=lambda p: p.is_file(),
            )
    out("  Using: %s" % font)

    out("")
    out("[5/7] Checking tools (thtk, ffmpeg)...")
    thtk = args.thtk if args.thtk else find_thtk_dir()
    if thtk:
        out("  thtk: %s" % thtk)
    else:
        out("  thtk: not found - using the built-in pure-Python decoder.")
    if args.ffmpeg:
        ffmpeg = args.ffmpeg
    else:
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            out("  ffmpeg: not found - downloading a verified copy automatically...")
            ffmpeg = ensure_ffmpeg(out=out)
    out("  ffmpeg: %s" % ffmpeg)

    out("")
    out("[6/7] Building the data pack (this can take a minute or two)...")
    if source.is_file():
        if source.suffix.lower() != ".zip":
            raise EasyInstallError("The game source must be a .zip file or a folder:\n  %s" % source)
        zip_arg, dir_arg = str(source), None
    else:
        zip_arg, dir_arg = None, str(source)
    with tempfile.TemporaryDirectory(prefix="fpt-easy-") as tmp_name:
        out_pack = Path(tmp_name) / PACK_NAME
        build_args = argparse.Namespace(
            zip=zip_arg,
            game_dir=dir_arg,
            out=str(out_pack),
            thtk=str(thtk) if thtk else None,
            ffmpeg=str(ffmpeg),
            font=str(font),
            stages=args.stages or DEFAULT_STAGES,
            easy_mode=True,
            pure_dat_extractor=extract_th06_dat,
        )
        extract_data.build_pack(build_args)

        out("")
        out("[7/7] Copying FlightpathTouhou_Data into World of Warcraft AddOns...")
        installed = copy_pack_to_addons(out_pack, addons_dir, out=out)

    out("")
    out("Success! FlightpathTouhou_Data is installed at:")
    out("  %s" % installed)
    out("")
    out("Start WoW and enable FlightpathTouhou_Data in the AddOns list")
    out("(also enable FlightpathTouhou if it is not already enabled).")
    out("If WoW is already open, restart it first so the new addon loads.")
    return installed


def parse_args(argv=None):
    parser = argparse.ArgumentParser(
        description="Easy one-click installer for the FlightpathTouhou_Data addon pack. "
                    "Just run it and press Enter to accept the defaults. You can also drag "
                    "your Touhou 6 zip or game folder onto the launcher or pass its path as "
                    "the first argument.")
    parser.add_argument("source", nargs="?", help="Touhou 6 zip file or extracted game folder (optional; auto-detected)")
    parser.add_argument("--wow-dir", help="World of Warcraft install folder or Interface/AddOns folder")
    parser.add_argument("--font", help="CJK font file (default: auto-detected)")
    parser.add_argument("--thtk", help="thtk build folder (default: auto-detected, or pure Python)")
    parser.add_argument("--ffmpeg", help="ffmpeg executable (default: auto-detected/downloaded)")
    parser.add_argument("--stages", default=DEFAULT_STAGES, help="stages to import (default 1,2,3,4,5,6,7)")
    return parser.parse_args(argv)


def main(argv=None):
    try:
        run_easy_install(argv=argv)
        return 0
    except KeyboardInterrupt:
        print("\nCancelled.")
        return 130
    except EasyInstallError as exc:
        print("\nERROR: %s" % exc, file=sys.stderr)
        return 1
    except SystemExit as exc:
        code = exc.code
        if isinstance(code, str):
            print("\nERROR: %s" % code, file=sys.stderr)
            return 1
        return code if isinstance(code, int) else 1
    except Exception as exc:
        print("\nERROR: The installer did not finish: %s" % exc, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
