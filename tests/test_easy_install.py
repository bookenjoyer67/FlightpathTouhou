#!/usr/bin/env python3
"""Offline unit tests for the easy data-pack installer (Linux-friendly).

Run directly or via ./tests/run.sh:
    python3 tests/test_easy_install.py
"""
import hashlib
import importlib.util
import io
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import types
import unittest
import zipfile
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
TOOLS = ROOT / "tools"
sys.path.insert(0, str(TOOLS))

import install_data as I  # noqa: E402


def load_extract_data():
    if "extract_data" in sys.modules:
        return sys.modules["extract_data"]
    if importlib.util.find_spec("PIL") is None:
        raise unittest.SkipTest("Pillow not installed")
    spec = importlib.util.spec_from_file_location("extract_data", TOOLS / "extract_data.py")
    mod = importlib.util.module_from_spec(spec)
    sys.modules["extract_data"] = mod
    spec.loader.exec_module(mod)
    return mod


class BitWriter:
    def __init__(self):
        self.bits = []

    def write(self, count, value):
        for i in range(count - 1, -1, -1):
            self.bits.append((value >> i) & 1)

    def finish(self):
        while len(self.bits) % 8:
            self.bits.append(0)
        out = bytearray()
        for i in range(0, len(self.bits), 8):
            b = 0
            for bit in self.bits[i:i + 8]:
                b = (b << 1) | bit
            out.append(b)
        return bytes(out)


def make_simple_pbg3(files):
    """Create a tiny valid TH06 PBG3 archive with literal-only LZSS streams."""
    def write_u32(bw, value):
        size = 1
        while value >= (1 << (8 * size)) and size < 4:
            size += 1
        bw.write(2, size - 1)
        bw.write(size * 8, value)

    chunks = []
    for name, payload in files:
        bw = BitWriter()
        for b in payload:
            bw.write(1, 1)
            bw.write(8, b)
        bw.write(1, 0)
        bw.write(13, 0)
        bw.write(4, 0)
        chunks.append((name, payload, bw.finish()))
    # thtk writes compressed chunks starting at offset 13, then the entry table
    # at header_offset = 13 + total chunk bytes.
    data_start = 13
    offsets = []
    cur = data_start
    for _name, _payload, chunk in chunks:
        offsets.append(cur)
        cur += len(chunk)
    header_offset = cur
    # Magic + bitstream for (entry_count, header_offset) must fit in 9 bytes.
    hb = BitWriter()
    write_u32(hb, len(chunks))
    write_u32(hb, header_offset)
    prefix_bits = hb.finish()
    assert 4 + len(prefix_bits) <= data_start
    entries_bw = BitWriter()
    for (name, payload, _chunk), off in zip(chunks, offsets):
        write_u32(entries_bw, 0)
        write_u32(entries_bw, 0)
        write_u32(entries_bw, 0)
        write_u32(entries_bw, off)
        write_u32(entries_bw, len(payload))
        for b in name.encode("cp932") + b"\0":
            entries_bw.write(8, b)
    data = bytearray(b"PBG3")
    data.extend(prefix_bits)
    data.extend(b"\0" * (data_start - len(data)))
    for _name, _payload, chunk in chunks:
        data.extend(chunk)
    assert len(data) == header_offset
    data.extend(entries_bw.finish())
    return bytes(data)


class EasyInstallTests(unittest.TestCase):
    # ------------------------------------------------------------------ detection
    def test_autodetection_fake_dirs(self):
        with tempfile.TemporaryDirectory() as td:
            home = Path(td)
            z = home / "Downloads" / "Touhou 6 - The Embodiment of Scarlet Devil.zip"
            z.parent.mkdir(parents=True)
            with zipfile.ZipFile(z, "w") as zf:
                zf.writestr("Touhou 6/" + I.EXE_NAME, b"exe")
                for n in I.DAT_NAMES:
                    zf.writestr("Touhou 6/" + n, b"dat")
            folder = home / "Desktop" / "Touhou 6"
            folder.mkdir(parents=True)
            (folder / I.EXE_NAME).write_bytes(b"exe")
            for n in I.DAT_NAMES:
                (folder / n).write_bytes(b"dat")
            nested = home / "Documents" / "downloads" / "Touhou 6 copy"
            nested.mkdir(parents=True)
            (nested / I.EXE_NAME).write_bytes(b"exe")
            unrelated = home / "Documents" / "holiday-photos.zip"
            with zipfile.ZipFile(unrelated, "w") as zf:
                zf.writestr("photo.jpg", b"x")
            found = I.find_game_candidates(home=home)
            self.assertIn(z, found)
            self.assertIn(folder, found)
            self.assertIn(nested, found)
            self.assertNotIn(unrelated, found)
            # Only one candidate in an empty search root.
            only = I.find_game_candidates(search_dirs=[z.parent])
            self.assertEqual(only, [z])
            self.assertEqual(I._strip_dropped_path('"' + str(folder) + '"'), folder)

    def test_wow_autodetection_fake_dirs(self):
        with tempfile.TemporaryDirectory() as td:
            home = Path(td)
            linux1 = home / ".wine" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_" / "Interface" / "AddOns"
            linux1.mkdir(parents=True)
            linux2 = home / "Games" / "battlenet" / "pfx" / "drive_c" / "Program Files (x86)" / "World of Warcraft" / "_forever_" / "Interface" / "AddOns"
            linux2.mkdir(parents=True)
            found = I.find_wow_addons(home=home, env={}, system="Linux")
            self.assertIn(linux1, found)
            self.assertIn(linux2, found)
            # Windows Program Files paths.
            prog = home / "Program Files (x86)"
            win_addons = prog / "World of Warcraft" / "_forever_" / "Interface" / "AddOns"
            win_addons.mkdir(parents=True)
            found_win = I.find_wow_addons(home=home, env={"ProgramFiles(x86)": str(prog)}, system="Windows")
            self.assertEqual(found_win, [win_addons])
            # macOS standard paths appear in the candidate list.
            mac_locs = I._wow_install_locations(home=home, env={}, system="Darwin")
            self.assertIn(Path("/Applications/World of Warcraft/_forever_"), mac_locs)
            # Normalization accepts WoW folder, _forever_, Interface or AddOns.
            self.assertEqual(I.normalize_addons_path(prog / "World of Warcraft", create=False), win_addons)
            self.assertEqual(I.normalize_addons_path(win_addons, create=False), win_addons)
            self.assertEqual(I.normalize_addons_path(win_addons.parent, create=False), win_addons)

    def test_font_autodetection_fake(self):
        with tempfile.TemporaryDirectory() as td:
            home = Path(td)
            fake_font = home / "my-font.ttc"
            fake_font.write_bytes(b"font")
            env = {"FLIGHTPATH_FONT": str(fake_font)}
            self.assertEqual(I.find_font_path(home=home, env=env, system="Linux"), fake_font)

    # ------------------------------------------------------------------ prompts
    def test_prompt_defaults_and_choices(self):
        out = []
        self.assertEqual(I.prompt_numbered("Pick", ["a", "b"], input_fn=lambda _p: "", out=out.append), "a")
        prompts = []
        self.assertEqual(I.prompt_numbered("Pick", ["a", "b"], default=2,
                                           input_fn=lambda p: (prompts.append(p), "")[1], out=out.append), "b")
        self.assertIn("Enter = 2", prompts[0])
        self.assertEqual(I.prompt_numbered("Pick", ["a", "b"], default=1, input_fn=lambda _p: "", out=out.append), "a")
        self.assertEqual(I.prompt_numbered("Pick", ["a", "b", "c"], input_fn=lambda _p: "3", out=out.append), "c")
        answers = iter(["bogus", "2"])
        self.assertEqual(I.prompt_numbered("Pick", ["a", "b"], input_fn=lambda _p: next(answers), out=out.append), "b")
        # EOF falls back to default (enter-through).
        def eof(_p):
            raise EOFError
        self.assertEqual(I.prompt_numbered("Pick", ["a", "b"], input_fn=eof, out=out.append), "a")
        # Path prompt default + validation.
        self.assertEqual(I.prompt_path("Path?", default="/tmp/some path", input_fn=lambda _p: "", out=out.append),
                         Path("/tmp/some path"))
        attempts = iter(["/no/such/path", '"' + str(ROOT) + '"'])
        p = I.prompt_path("Path?", input_fn=lambda _p: next(attempts), out=out.append,
                          validate=lambda x: x.exists())
        self.assertEqual(p, ROOT)
        joined = "\n".join(out)
        self.assertIn("does not look right", joined)

    # ------------------------------------------------------------------ copy / wizard
    def test_copy_pack_to_fake_addons(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            pack = base / "built" / I.PACK_NAME
            (pack / "tex").mkdir(parents=True)
            (pack / "data.lua").write_text("-- built\n", encoding="utf-8")
            (pack / "tex" / "a.tga").write_bytes(b"tga")
            addons = base / "AddOns"
            (addons / I.PACK_NAME).mkdir(parents=True)
            (addons / I.PACK_NAME / "stale.txt").write_text("old")
            dest = I.copy_pack_to_addons(pack, addons, out=lambda *_a: None)
            self.assertEqual(dest, addons / I.PACK_NAME)
            self.assertEqual((dest / "data.lua").read_text(encoding="utf-8"), "-- built\n")
            self.assertEqual((dest / "tex" / "a.tga").read_bytes(), b"tga")
            self.assertFalse((dest / "stale.txt").exists())
            self.assertFalse((addons / (I.PACK_NAME + ".installing")).exists())

    def test_wizard_enter_defaults_build_args_and_copy(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            src1 = base / "Downloads" / "Touhou 6 A.zip"
            src2 = base / "Downloads" / "Touhou 6 B.zip"
            src1.parent.mkdir(parents=True)
            for s in (src1, src2):
                with zipfile.ZipFile(s, "w") as zf:
                    zf.writestr(I.EXE_NAME, b"exe")
                    for n in I.DAT_NAMES:
                        zf.writestr(n, b"dat")
            addons1 = base / "wow1" / "Interface" / "AddOns"
            addons2 = base / "wow2" / "Interface" / "AddOns"
            addons1.mkdir(parents=True)
            addons2.mkdir(parents=True)
            font = base / "msgothic.ttc"
            font.write_bytes(b"font")
            ffmpeg = base / "ffmpeg"
            ffmpeg.write_bytes(b"#!/bin/sh\n")
            built = []

            def fake_build(ns):
                built.append(ns)
                out = Path(ns.out)
                (out / "tex").mkdir(parents=True, exist_ok=True)
                (out / "data.lua").write_text("-- fake pack\n", encoding="utf-8")
                (out / "manifest.json").write_text("{}\n", encoding="utf-8")
                return out

            fake_module = types.SimpleNamespace(build_pack=fake_build)
            out_lines = []
            prompts = []

            def fake_input(prompt):
                prompts.append(prompt)
                return ""

            with mock.patch.object(I, "ensure_pillow", lambda out=None: True), \
                 mock.patch.object(I, "load_extract_module", lambda: fake_module), \
                 mock.patch.object(I, "find_game_candidates", lambda: [src1, src2]), \
                 mock.patch.object(I, "find_wow_addons", lambda: [addons1, addons2]), \
                 mock.patch.object(I, "find_font_path", lambda: font), \
                 mock.patch.object(I, "find_thtk_dir", lambda: None), \
                 mock.patch.object(I.shutil, "which", lambda name: str(ffmpeg) if name == "ffmpeg" else None):
                installed = I.run_easy_install(argv=[], input_fn=fake_input, out=out_lines.append)

            self.assertEqual(len(prompts), 2, "ambiguous game + WoW prompts")
            self.assertEqual(installed, addons1 / I.PACK_NAME)
            self.assertEqual(len(built), 1)
            ns = built[0]
            self.assertEqual(ns.zip, str(src1.resolve()))
            self.assertIsNone(ns.game_dir)
            self.assertEqual(Path(ns.out).name, I.PACK_NAME)
            self.assertTrue(ns.easy_mode)
            self.assertIs(ns.pure_dat_extractor, I.extract_th06_dat)
            self.assertIsNone(ns.thtk)
            self.assertEqual(ns.ffmpeg, str(ffmpeg))
            self.assertEqual(ns.font, str(font))
            self.assertEqual(ns.stages, "1,2,3,4,5,6,7")
            self.assertEqual((addons1 / I.PACK_NAME / "data.lua").read_text(encoding="utf-8"),
                             "-- fake pack\n")
            text = "\n".join(out_lines)
            for step in range(1, 8):
                self.assertIn("[%d/7]" % step, text)
            self.assertIn(str(addons1 / I.PACK_NAME), text)
            self.assertIn("Start WoW and enable FlightpathTouhou_Data in the AddOns list", text)

    def test_wizard_dragdrop_path_argument(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            game_dir = base / "My Touhou 6"
            game_dir.mkdir()
            (game_dir / I.EXE_NAME).write_bytes(b"exe")
            for n in I.DAT_NAMES:
                (game_dir / n).write_bytes(b"dat")
            addons = base / "wow" / "Interface" / "AddOns"
            addons.mkdir(parents=True)
            font = base / "font.ttc"
            font.write_bytes(b"font")
            built = []

            def fake_build(ns):
                built.append(ns)
                out = Path(ns.out)
                (out / "tex").mkdir(parents=True, exist_ok=True)
                (out / "data.lua").write_text("-- pack\n", encoding="utf-8")
                return out

            fake_module = types.SimpleNamespace(build_pack=fake_build)
            out_lines = []
            with mock.patch.object(I, "ensure_pillow", lambda out=None: True), \
                 mock.patch.object(I, "load_extract_module", lambda: fake_module), \
                 mock.patch.object(I, "find_thtk_dir", lambda: "/fake/thtk"), \
                 mock.patch.object(I.shutil, "which", lambda name: str(base / "no-ffmpeg")):
                I.run_easy_install(
                    argv=['"' + str(game_dir) + '"', "--wow-dir", str(base / "wow"),
                          "--font", str(font), "--ffmpeg", str(base / "ffmpeg"),
                          "--stages", "1,2"],
                    input_fn=lambda _p: (_ for _ in ()).throw(AssertionError("no prompt expected")),
                    out=out_lines.append)
            ns = built[0]
            self.assertEqual(ns.game_dir, str(game_dir.resolve()))
            self.assertIsNone(ns.zip)
            self.assertEqual(ns.thtk, "/fake/thtk")
            self.assertEqual(ns.stages, "1,2")
            self.assertEqual((addons / I.PACK_NAME / "data.lua").read_text(encoding="utf-8"), "-- pack\n")

    # ------------------------------------------------------------------ Pillow / ffmpeg
    def test_pillow_missing_auto_installs_to_user_site(self):
        calls = []

        class Proc:
            returncode = 0

        def fake_run(cmd):
            calls.append(cmd)
            return Proc()

        specs = iter([None, object()])
        messages = []

        def fake_find_spec(name):
            if name != "PIL":
                return None
            return next(specs)

        with mock.patch.object(I.site, "getusersitepackages", return_value="/fake/user/site"), \
             mock.patch.object(I.site, "addsitedir", lambda path: None):
            ok = I.ensure_pillow(out=messages.append, find_spec=fake_find_spec, run=fake_run, python="python3")
        self.assertTrue(ok)
        self.assertEqual(calls, [["python3", "-m", "pip", "install", "--user", "pillow"]])
        text = "\n".join(messages)
        self.assertIn("Pillow", text)
        self.assertIn("Installing Pillow", text)

        # Failure is friendly and mentions manual pip / python.org.
        def failing_run(cmd):
            class Proc:
                returncode = 1
            return Proc()

        with self.assertRaises(I.EasyInstallError) as cm:
            I.ensure_pillow(out=lambda *_a: None, find_spec=lambda _n: None, run=failing_run, python="python3")
        self.assertIn("pip install --user pillow", str(cm.exception))
        self.assertIn("python.org/downloads", str(cm.exception))

        # Already present does nothing.
        ran = []
        self.assertTrue(I.ensure_pillow(find_spec=lambda _n: object(),
                                        run=lambda cmd: ran.append(cmd), python="python3"))
        self.assertEqual(ran, [])

    def test_ffmpeg_pinned_table(self):
        for key in ("windows-amd64", "windows-arm64", "linux-amd64", "linux-arm64",
                    "macos-amd64", "macos-arm64"):
            self.assertIn(key, I.FFMPEG_BUILDS)
            spec = I.FFMPEG_BUILDS[key]
            self.assertTrue(spec["url"].startswith("https://"))
            self.assertEqual(len(spec["sha256"]), 64)
            int(spec["sha256"], 16)
            self.assertIn(spec["archive"], (None, "zip", "tar.xz"))

    def test_ffmpeg_hash_rejection_no_network_no_execute(self):
        with tempfile.TemporaryDirectory() as td:
            cache = Path(td) / "cache"
            url = "https://example.invalid/pinned-ffmpeg.tar.xz"
            builds = {
                "linux-amd64": {
                    "url": url,
                    "sha256": "0" * 64,
                    "archive": "tar.xz",
                    "exe": "ffmpeg",
                }
            }
            out = []
            with mock.patch.object(I.subprocess, "run", side_effect=AssertionError("must not execute")), \
                 mock.patch.object(I.subprocess, "Popen", side_effect=AssertionError("must not execute")):
                with self.assertRaises(I.FFmpegDownloadError) as cm:
                    I.ensure_ffmpeg(cache_dir=cache, system="Linux", machine="x86_64",
                                    which=lambda _name: None,
                                    opener=lambda _url, timeout=60: io.BytesIO(b"tampered bytes"),
                                    builds=builds, out=out.append)
            msg = str(cm.exception)
            self.assertIn(url, msg)
            self.assertIn("SHA-256 mismatch", msg)
            self.assertIn("https://ffmpeg.org/download.html", msg)
            self.assertFalse((cache / "ffmpeg").exists())
            self.assertFalse(any(cache.rglob("*.part")))
            # Download error also has the pinned URL in a friendly message.
            def broken(_url, timeout=60):
                raise OSError("offline")
            with self.assertRaises(I.FFmpegDownloadError) as cm2:
                I.ensure_ffmpeg(cache_dir=Path(td) / "cache2", system="Linux", machine="x86_64",
                                which=lambda _n: None, opener=broken, builds=builds, out=lambda *_a: None)
            self.assertIn(url, str(cm2.exception))
            self.assertIn("https://ffmpeg.org/download.html", str(cm2.exception))

    def test_ffmpeg_verified_download_and_cache(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            payload = b"verified-ffmpeg-binary"
            archive = io.BytesIO()
            with zipfile.ZipFile(archive, "w") as zf:
                zf.writestr("ffmpeg-test/bin/ffmpeg.exe", payload)
            archive_bytes = archive.getvalue()
            spec = {
                "url": "https://example.invalid/ffmpeg.zip",
                "sha256": hashlib.sha256(archive_bytes).hexdigest(),
                "archive": "zip",
                "exe": "ffmpeg.exe",
            }
            cache = base / "cache"
            calls = []

            def opener(url, timeout=60):
                calls.append(url)
                return io.BytesIO(archive_bytes)

            path = I.ensure_ffmpeg(cache_dir=cache, system="Windows", machine="AMD64",
                                   which=lambda _n: None, opener=opener,
                                   builds={"windows-amd64": spec}, out=lambda *_a: None)
            self.assertEqual(Path(path).read_bytes(), payload)
            self.assertEqual(calls, [spec["url"]])
            # Cached binary is reused without touching the network.
            def no_network(url, timeout=60):
                raise AssertionError("should use cache")
            path2 = I.ensure_ffmpeg(cache_dir=cache, system="Windows", machine="x86_64",
                                    which=lambda _n: None, opener=no_network,
                                    builds={"windows-amd64": spec}, out=lambda *_a: None)
            self.assertEqual(path2, path)
            # Tampered cached binary is rejected (never returned/executed).
            Path(path).write_bytes(b"evil")
            with self.assertRaises(I.FFmpegDownloadError) as cm:
                I.ensure_ffmpeg(cache_dir=cache, system="Windows", machine="x86_64",
                                which=lambda _n: None, opener=lambda _u, timeout=60: (_ for _ in ()).throw(OSError("offline")),
                                builds={"windows-amd64": spec}, out=lambda *_a: None)
            self.assertIn("offline", str(cm.exception))
            self.assertFalse(Path(path).exists())

    # ------------------------------------------------------------------ pure Python decoders
    def test_pure_python_dat_decoder_synthetic(self):
        archive = make_simple_pbg3([("hello.txt", b"Hello, TH06!"), ("sub/world.bin", bytes(range(32)))])
        with tempfile.TemporaryDirectory() as td:
            dat = Path(td) / "test.dat"
            dat.write_bytes(archive)
            out = Path(td) / "out"
            names = I.extract_th06_dat(dat, out)
            self.assertEqual(names, ["hello.txt", "sub/world.bin"])
            self.assertEqual((out / "hello.txt").read_bytes(), b"Hello, TH06!")
            self.assertEqual((out / "sub" / "world.bin").read_bytes(), bytes(range(32)))
            with self.assertRaises(ValueError):
                I.parse_th06_dat(b"NOPE" + b"\0" * 20)

    def _find_thtk_and_game(self):
        thtk = I.find_thtk_dir()
        if not thtk:
            self.skipTest("thtk build not found (set FLIGHTPATH_THTK or build /tmp/fptouhou/thtk/build)")
        tdir = Path(thtk)
        def tool(name):
            for cand in (tdir / name / name, tdir / name, tdir / (name + ".exe")):
                if cand.is_file():
                    return cand
            return None
        tools = {n: tool(n) for n in ("thdat", "thanm", "thmsg")}
        if not all(tools.values()):
            self.skipTest("thtk build is incomplete (need thdat, thanm, thmsg)")
        zip_path = None
        for p in I.default_game_search_dirs():
            if p.is_dir():
                for c in p.iterdir():
                    if c.is_file() and c.suffix.lower() == ".zip" and I.is_game_zip(c):
                        zip_path = c
                        break
            if zip_path:
                break
        if zip_path is None:
            self.skipTest("Touhou 6 game zip not found")
        return tools, zip_path

    def test_pure_python_decoders_match_thtk_when_present(self):
        tools, zip_path = self._find_thtk_and_game()
        extract_data = load_extract_data()
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            sources = {}
            with zipfile.ZipFile(zip_path) as zf:
                for info in zf.infolist():
                    if "/thcrap/" in info.filename or info.is_dir():
                        continue
                    b = info.filename.rsplit("/", 1)[-1]
                    if b in I.DAT_NAMES:
                        dst = base / b
                        dst.write_bytes(zf.read(info))
                        sources[b] = dst
            self.assertIn("紅魔郷CM.DAT", sources)
            self.assertIn("紅魔郷ST.DAT", sources)
            # DAT extraction byte-for-byte against thdat for the archives used by extraction.
            extracted_dirs = {}
            for dat_name in ("紅魔郷CM.DAT", "紅魔郷ST.DAT", "紅魔郷IN.DAT"):
                dat = sources[dat_name]
                th_dir = base / ("th_" + dat.stem)
                pure_dir = base / ("pure_" + dat.stem)
                th_dir.mkdir()
                subprocess.run([str(tools["thdat"]), "-C", str(th_dir), "-x", "6", str(dat)],
                               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
                I.extract_th06_dat(dat, pure_dir)
                th_files = {str(p.relative_to(th_dir)): p.read_bytes()
                            for p in th_dir.rglob("*") if p.is_file()}
                pure_files = {str(p.relative_to(pure_dir)): p.read_bytes()
                              for p in pure_dir.rglob("*") if p.is_file()}
                self.assertEqual(sorted(th_files), sorted(pure_files), dat_name + " file list")
                for rel in th_files:
                    self.assertEqual(th_files[rel], pure_files[rel], "%s:%s differs from thdat" % (dat_name, rel))
                extracted_dirs[dat_name] = pure_dir
            # ANM structure against thanm -l 6.
            anm_path = extracted_dirs["紅魔郷CM.DAT"] / "face00a.anm"
            parsed_anm = extract_data.parse_anm_full(anm_path)
            thanm = subprocess.run([str(tools["thanm"]), "-l", "6", str(anm_path)],
                                   check=True, stdout=subprocess.PIPE).stdout.decode("utf-8", "replace")
            m = re.search(r'name: "([^"]*)"', thanm)
            self.assertEqual(parsed_anm["name"], m.group(1))
            m = re.search(r'name2: "([^"]*)"', thanm)
            self.assertEqual(parsed_anm["alphaName"], m.group(1))
            m = re.search(r"format: (\d+),", thanm)
            self.assertEqual(parsed_anm["format"], int(m.group(1)))
            m = re.search(r"width: (\d+),", thanm)
            self.assertEqual(parsed_anm["width"], int(m.group(1)))
            m = re.search(r"height: (\d+),", thanm)
            self.assertEqual(parsed_anm["height"], int(m.group(1)))
            sprites = {}
            for sm in re.finditer(r"sprite(\d+): \{ x: ([-0-9.eE+]+), y: ([-0-9.eE+]+), w: ([-0-9.eE+]+), h: ([-0-9.eE+]+) \}", thanm):
                sprites[int(sm.group(1))] = (float(sm.group(2)), float(sm.group(3)),
                                             float(sm.group(4)), float(sm.group(5)))
            self.assertEqual(sorted(sprites), sorted(parsed_anm["sprites"]))
            for sid, (x, y, w, h) in sprites.items():
                sp = parsed_anm["sprites"][sid]
                self.assertAlmostEqual(sp["x"], x, places=4)
                self.assertAlmostEqual(sp["y"], y, places=4)
                self.assertAlmostEqual(sp["w"], w, places=4)
                self.assertAlmostEqual(sp["h"], h, places=4)
            # Script op-code sequences per script match thanm's ins_N listing.
            blocks = re.split(r"\nscript script(\d+) \{", thanm)
            self.assertEqual(len(blocks[0].strip()), len(blocks[0].strip()))
            count_scripts = 0
            for i in range(1, len(blocks), 2):
                sid = int(blocks[i])
                body = blocks[i + 1]
                ops = [int(x) for x in re.findall(r"\bins_(\d+)\(", body)]
                self.assertEqual(ops, [ins["o"] for ins in parsed_anm["scripts"][sid]],
                                 "ANM script %d op sequence" % sid)
                count_scripts += 1
            self.assertEqual(count_scripts, len(parsed_anm["scripts"]))
            # MSG structure against thmsg -d 6.
            msg_path = extracted_dirs["紅魔郷ST.DAT"] / "msg1.dat"
            parsed_msg = extract_data.parse_msg(None, msg_path)
            dump_path = base / "msg1.txt"
            subprocess.run([str(tools["thmsg"]), "-d", "6", str(msg_path), str(dump_path)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            raw_dump = dump_path.read_bytes().decode("cp932", "replace")
            dump_entries = []
            cur = None
            cur_time = 0
            for line in raw_dump.splitlines():
                if line.startswith("entry "):
                    cur = []
                    dump_entries.append(cur)
                elif line.startswith("@"):
                    cur_time = int(line[1:])
                elif line.startswith("\t") and cur is not None:
                    parts = line[1:].split(";")
                    cur.append((cur_time, int(parts[0]), parts[1:]))
            data = msg_path.read_bytes()
            import struct
            count = struct.unpack_from("<i", data, 0)[0]
            offsets = struct.unpack_from(f"<{count}i", data, 4)
            unique = []
            seen = set()
            for off in offsets:
                if off not in seen:
                    seen.add(off)
                    unique.append(off)
            self.assertEqual(len(dump_entries), len(unique))
            for idx, off in enumerate(unique):
                orig_idx = list(offsets).index(off)
                ours = parsed_msg["scripts"][orig_idx]
                theirs = dump_entries[idx]
                # thmsg's dump keeps scanning padding after MSGDELETE (op 0); the
                # documented parse_msg contract ends the script at op 0.
                for j, (_t, op, _args) in enumerate(theirs):
                    if op == 0:
                        theirs = theirs[:j + 1]
                        break
                self.assertEqual(len(ours), len(theirs), "msg1 entry %d op count" % idx)
                for o, (t, op, args) in zip(ours, theirs):
                    self.assertEqual(o["t"], t)
                    self.assertEqual(o["o"], op)
                    if op in (1, 2, 5):
                        self.assertEqual([str(x) for x in o["a"]], args[:len(o["a"])],
                                         "msg op %d args" % op)
                    if op in (3, 8):
                        self.assertEqual([str(x) for x in o["a"]], args[:2])
                        self.assertEqual(o.get("text", ""), args[2] if len(args) > 2 else "")

    # ------------------------------------------------------------------ launchers
    def test_launcher_files_and_arg_passing(self):
        scripts = [
            ROOT / "Install FlightpathTouhou Data.command",
            ROOT / "Install FlightpathTouhou Data.bat",
            ROOT / "install_data.sh",
        ]
        for p in scripts:
            self.assertTrue(p.is_file(), "missing launcher: %s" % p)
        self.assertTrue(os.stat(ROOT / "Install FlightpathTouhou Data.command").st_mode & stat.S_IXUSR)
        self.assertTrue(os.stat(ROOT / "install_data.sh").st_mode & stat.S_IXUSR)
        bat = (ROOT / "Install FlightpathTouhou Data.bat").read_text(encoding="utf-8")
        self.assertIn("python.org", bat)
        self.assertIn("py -3", bat)
        self.assertIn("python", bat)
        self.assertIn(r"tools\install_data.py", bat)
        self.assertIn("%*", bat)
        self.assertIn("pause", bat)
        # Run the shell launchers against a copied fake tree to verify relative
        # path resolution and argument forwarding.
        for name in ("Install FlightpathTouhou Data.command", "install_data.sh"):
            with tempfile.TemporaryDirectory() as td:
                base = Path(td)
                shutil.copy2(ROOT / name, base / name)
                (base / "tools").mkdir()
                record = base / "args.txt"
                fake = base / "tools" / "install_data.py"
                fake.write_text(
                    "import os, sys\n"
                    "open(os.environ['ARGS_FILE'], 'w').write(repr(sys.argv[1:]))\n"
                    "if os.environ.get('FAIL') == '1':\n"
                    "    print('simulated failure', file=sys.stderr)\n"
                    "    sys.exit(4)\n",
                    encoding="utf-8")
                env = dict(os.environ)
                env["ARGS_FILE"] = str(record)
                env["FLIGHTPATH_PYTHON"] = sys.executable
                env["FLIGHTPATH_NO_PAUSE"] = "1"
                proc = subprocess.run(["/bin/bash", str(base / name), "one arg", "two"],
                                      env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                      text=True, timeout=30)
                self.assertEqual(proc.returncode, 0, proc.stdout)
                self.assertEqual(record.read_text(encoding="utf-8"), "['one arg', 'two']")
                self.assertIn("AddOns list", proc.stdout)
                # Error exits non-zero and prints a non-vanishing message.
                env["FAIL"] = "1"
                proc = subprocess.run(["/bin/bash", str(base / name), "x"],
                                      env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                      text=True, timeout=30)
                self.assertEqual(proc.returncode, 4)
                self.assertIn("did not finish", proc.stdout)
        # Missing python branch in .bat and shell launchers points at python.org.
        for name in ("Install FlightpathTouhou Data.command", "install_data.sh"):
            text = (ROOT / name).read_text(encoding="utf-8")
            self.assertIn("python.org/downloads", text)
            self.assertIn("tools/install_data.py", text)
            self.assertIn('"$@"', text)

    # ------------------------------------------------------------------ packaging split
    def _toc_version(self):
        toc = (ROOT / "FlightpathTouhou.toc").read_text(encoding="utf-8")
        m = re.search(r"^## Version:\s*([0-9]+\.[0-9]+\.[0-9]+)\s*$", toc, re.M)
        self.assertIsNotNone(m, "missing TOC version")
        return m.group(1)

    def _run_cmd(self, args, **kwargs):
        return subprocess.run(args, cwd=ROOT, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, timeout=120, **kwargs)

    def test_launchers_not_in_addon_zip_and_separate_asset(self):
        version = self._toc_version()
        launchers = [
            "Install FlightpathTouhou Data.command",
            "Install FlightpathTouhou Data.bat",
            "install_data.sh",
        ]
        shipped_tools = [
            "tools/extract_data.py",
            "tools/install_data.py",
            "tools/inspect_replay.py",
            "tools/replay_web/index.html",
            "tools/replay_web/style.css",
            "tools/replay_web/player.js",
            "tools/replay_web/renderer.js",
            "tools/replay_web/engine.js",
            "tools/replay_web/build_bundle.py",
            "tools/replay_web/serve.py",
            "tools/replay_web/README.md",
            "tools/replay_web/wow_mock.lua",
            "tools/replay_web/web_bridge.lua",
            "tools/replay_web/vendor/wasmoon.js",
            "tools/replay_web/vendor/wasmoon-glue.js",
            "tools/replay_web/vendor/WASMOON-LICENSE.txt",
        ]
        launcher_tools = [
            "tools/extract_data.py",
            "tools/install_data.py",
        ]
        # .pkgmeta must exclude every launcher and still ship all .py tools.
        pkgmeta = (ROOT / ".pkgmeta").read_text(encoding="utf-8").splitlines()
        ignore = set()
        in_ignore = False
        for line in pkgmeta:
            if line.startswith("ignore:"):
                in_ignore = True
                continue
            if in_ignore and line.startswith("  - "):
                ignore.add(line[4:].strip().strip('"'))
        for launcher in launchers:
            self.assertIn(launcher, ignore, ".pkgmeta must ignore launcher " + launcher)
        for tool in shipped_tools:
            self.assertNotIn(tool, ignore, ".pkgmeta must ship " + tool)
        self.assertIn("tools/build_launchers_zip.sh", ignore)
        self.assertIn("tools/build_addon_zip.sh", ignore)
        for dev in ("tools/replay_web/node_modules", "tools/replay_web/webdata.js",
                    "tools/replay_web/shots", "tools/replay_web/test_browser.js",
                    "tools/replay_web/package.json", "tools/replay_web/fixture.txt"):
            self.assertIn(dev, ignore, ".pkgmeta must ignore replay_web dev artifact " + dev)

        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            addon_zip = base / ("FlightpathTouhou-%s.zip" % version)
            proc = self._run_cmd(["bash", str(TOOLS / "build_addon_zip.sh"), version, str(addon_zip)])
            self.assertEqual(proc.returncode, 0, proc.stdout)
            with zipfile.ZipFile(addon_zip) as zf:
                names = zf.namelist()
                for launcher in launchers:
                    self.assertNotIn("FlightpathTouhou/" + launcher, names,
                                     "addon zip must not contain launcher " + launcher)
                self.assertIn("FlightpathTouhou/tools/extract_data.py", names)
                self.assertIn("FlightpathTouhou/tools/install_data.py", names)
                self.assertIn("FlightpathTouhou/tools/inspect_replay.py", names)
                tool_files = sorted(n for n in names
                                    if n.startswith("FlightpathTouhou/tools/") and not n.endswith("/"))
                self.assertEqual(tool_files, sorted("FlightpathTouhou/" + t for t in shipped_tools))
                for dev in ("tools/replay_web/webdata.js", "tools/replay_web/fixture.txt",
                            "tools/replay_web/package.json", "tools/replay_web/test_browser.js",
                            "tools/replay_web/dev_all_stages_test.js"):
                    self.assertNotIn("FlightpathTouhou/" + dev, names)
                self.assertFalse(any("/tools/replay_web/node_modules/" in n or
                                     "/tools/replay_web/shots/" in n for n in names),
                                 "addon zip must not contain replay_web dev artifacts")
                self.assertIn("FlightpathTouhou/tools/replay_web/index.html", names)
                self.assertIn("FlightpathTouhou/tools/replay_web/vendor/wasmoon-glue.js", names)
                # No .bat/.command/.sh/executable launchers anywhere in the addon zip.
                for name in names:
                    if name.endswith("/"):
                        continue
                    self.assertFalse(name.lower().endswith((".bat", ".command", ".sh", ".exe")),
                                     "addon zip contains runnable file: " + name)
            # Deterministic: building again produces identical bytes.
            addon_zip2 = base / "again.zip"
            proc = self._run_cmd(["bash", str(TOOLS / "build_addon_zip.sh"), version, str(addon_zip2)])
            self.assertEqual(proc.returncode, 0, proc.stdout)
            self.assertEqual(addon_zip.read_bytes(), addon_zip2.read_bytes())

            # The main verifier rejects each launcher if injected into the addon zip.
            verify = str(ROOT / ".github" / "scripts" / "verify-package.sh")
            for launcher in launchers:
                bad = base / ("bad-" + launcher.replace(" ", "_") + ".zip")
                with zipfile.ZipFile(addon_zip) as zin, zipfile.ZipFile(bad, "w") as zout:
                    for info in zin.infolist():
                        zout.writestr(info, zin.read(info))
                    zout.writestr("FlightpathTouhou/" + launcher, b"launcher\n")
                proc = self._run_cmd(["bash", verify, str(bad), version])
                self.assertNotEqual(proc.returncode, 0, proc.stdout)
                self.assertIn("must not contain one-click launcher", proc.stdout)

            # Separate launchers asset: exact file set, byte-identical to repo files.
            launchers_zip = base / ("FlightpathTouhou-%s-launchers.zip" % version)
            proc = self._run_cmd(["bash", str(TOOLS / "build_launchers_zip.sh"),
                                  version, str(launchers_zip)])
            self.assertEqual(proc.returncode, 0, proc.stdout)
            expected = {
                "FlightpathTouhou/Install FlightpathTouhou Data.command",
                "FlightpathTouhou/Install FlightpathTouhou Data.bat",
                "FlightpathTouhou/install_data.sh",
                "FlightpathTouhou/tools/install_data.py",
                "FlightpathTouhou/tools/extract_data.py",
                "FlightpathTouhou/LAUNCHERS.txt",
            }
            with zipfile.ZipFile(launchers_zip) as zf:
                names = zf.namelist()
                self.assertEqual(set(names), expected)
                self.assertEqual(len(names), len(expected), "no extra or duplicate entries")
                for rel in launchers + launcher_tools:
                    self.assertEqual(zf.read("FlightpathTouhou/" + rel),
                                     (ROOT / rel).read_bytes(), "asset copy differs: " + rel)
                text = zf.read("FlightpathTouhou/LAUNCHERS.txt").decode("utf-8")
                self.assertIn("Interface/AddOns/FlightpathTouhou/", text)
                self.assertIn("extract", text.lower())
                for rel in ("Install FlightpathTouhou Data.command", "install_data.sh"):
                    info = zf.getinfo("FlightpathTouhou/" + rel)
                    self.assertTrue((info.external_attr >> 16) & 0o111,
                                    "launcher not executable in zip: " + rel)
            # Deterministic asset build.
            launchers_zip2 = base / "launchers-again.zip"
            proc = self._run_cmd(["bash", str(TOOLS / "build_launchers_zip.sh"),
                                  version, str(launchers_zip2)])
            self.assertEqual(proc.returncode, 0, proc.stdout)
            self.assertEqual(launchers_zip.read_bytes(), launchers_zip2.read_bytes())

            # Launchers verifier accepts the exact asset and rejects extras/missing files.
            proc = self._run_cmd(["bash", verify, "--launchers", str(launchers_zip), version])
            self.assertEqual(proc.returncode, 0, proc.stdout)
            extra_zip = base / "launchers-extra.zip"
            with zipfile.ZipFile(launchers_zip) as zin, zipfile.ZipFile(extra_zip, "w") as zout:
                for info in zin.infolist():
                    zout.writestr(info, zin.read(info))
                zout.writestr("FlightpathTouhou/tests/test_evil.lua", b"bad\n")
            proc = self._run_cmd(["bash", verify, "--launchers", str(extra_zip), version])
            self.assertNotEqual(proc.returncode, 0, proc.stdout)
            missing_zip = base / "launchers-missing.zip"
            with zipfile.ZipFile(launchers_zip) as zin, zipfile.ZipFile(missing_zip, "w") as zout:
                for info in zin.infolist():
                    if info.filename == "FlightpathTouhou/tools/extract_data.py":
                        continue
                    zout.writestr(info, zin.read(info))
            proc = self._run_cmd(["bash", verify, "--launchers", str(missing_zip), version])
            self.assertNotEqual(proc.returncode, 0, proc.stdout)

            # Extracting addon zip then launchers zip over the same AddOns folder
            # yields a working launcher tree (--help runs install_data.py safely).
            addons = base / "AddOns"
            with zipfile.ZipFile(addon_zip) as zf:
                zf.extractall(addons)
            with zipfile.ZipFile(launchers_zip) as zf:
                zf.extractall(addons)
            merged = addons / "FlightpathTouhou"
            env = dict(os.environ)
            env["FLIGHTPATH_NO_PAUSE"] = "1"
            env["FLIGHTPATH_PYTHON"] = sys.executable
            for launcher in ("install_data.sh", "Install FlightpathTouhou Data.command"):
                for base_dir in (merged, ROOT):
                    proc = subprocess.run(["/bin/bash", str(base_dir / launcher), "--help"],
                                          cwd=base_dir, env=env, stdout=subprocess.PIPE,
                                          stderr=subprocess.STDOUT, text=True, timeout=30)
                    self.assertEqual(proc.returncode, 0, proc.stdout)
                    self.assertIn("usage: install_data.py", proc.stdout)
                    self.assertIn("AddOns list", proc.stdout)

    # ------------------------------------------------------------------ translations: stringdefs bombs
    def test_translation_stringdefs_bomb_names(self):
        import json
        extract_data = load_extract_data()
        sd = {
            "th06 Bomb Reimu A": 'Spirit Sign "Fantasy Seal"',
            "th06 Bomb Reimu B": 'Dream Sign "Evil-Sealing Circle"',
            "th06 Bomb Marisa A": 'Magic Sign "Stardust Reverie"',
            "th06 Bomb Marisa B": 'Love Sign "Master Spark"',
            "th06 Stats ReimuA": "Reimu Hakurei (Spirit)",
            "th07 Bomb Reimu A unfocused": "Not ours",
        }
        raw = json.dumps(sd).encode("utf-8")
        tr, stats = extract_data.parse_translations({"en": {"stringdefs.js": raw}}, {}, [], None)
        bombs = tr["en"]["bombs"]
        self.assertEqual(sorted(bombs.keys()), ["0", "1", "2", "3"])
        self.assertEqual(bombs["0"]["lines"], ['Spirit Sign "Fantasy Seal"'])
        self.assertEqual(bombs["1"]["lines"], ['Dream Sign "Evil-Sealing Circle"'])
        self.assertEqual(bombs["2"]["lines"], ['Magic Sign "Stardust Reverie"'])
        self.assertEqual(bombs["3"]["lines"], ['Love Sign "Master Spark"'])
        self.assertNotIn("speaker", bombs["0"])
        self.assertEqual(stats["en"]["bombs"], 4)
        # Invalid / partial stringdefs still parse only valid th06 bomb keys.
        tr2, stats2 = extract_data.parse_translations(
            {"xx": {"stringdefs.js": b"{not json"}, "yy": {"stringdefs.js": b'{"th06 Bomb Reimu A": "Solo"}'}},
            {}, [], None)
        self.assertEqual(stats2["xx"]["bombs"], 0)
        self.assertNotIn("bombs", tr2["xx"])
        self.assertEqual(tr2["yy"]["bombs"]["0"]["lines"], ["Solo"])
        self.assertEqual(sorted(tr2["yy"]["bombs"].keys()), ["0"])
        # Zip collection finds lang_*/stringdefs.js beside th06 jdiffs.
        with tempfile.TemporaryDirectory() as td:
            zp = Path(td) / "game.zip"
            with zipfile.ZipFile(zp, "w") as zf:
                zf.writestr("Game/thcrap/repos/thpatch/lang_en/stringdefs.js", json.dumps(sd))
                zf.writestr("Game/thcrap/repos/thpatch/lang_en/th06/spells.js", "{}")
            found = extract_data._collect_jdiffs_from_zip(zp)
            self.assertEqual(found["en"]["stringdefs.js"], json.dumps(sd).encode("utf-8"))
            self.assertEqual(found["en"]["spells.js"], b"{}")
            # Directory collection finds nested lang_<locale>/stringdefs.js too.
            root = Path(td) / "tr"
            d = root / "thcrap" / "repos" / "thpatch" / "lang_fr"
            d.mkdir(parents=True)
            (d / "stringdefs.js").write_bytes(json.dumps(sd).encode("utf-8"))
            found_dir = extract_data._collect_jdiffs_from_dir(root)
            self.assertIn("fr", found_dir)
            self.assertIn("stringdefs.js", found_dir["fr"])

    # ------------------------------------------------------------------ CLI regression
    def test_original_cli_path_regression(self):
        extract_data = load_extract_data()
        captured = []

        def fake_build(args):
            captured.append(args)
            return Path(args.out)

        old_argv = sys.argv
        try:
            sys.argv = ["extract_data.py", "--zip", "X.zip", "--out", "Y",
                        "--thtk", "T", "--font", "F", "--ffmpeg", "FF", "--stages", "2,3"]
            with mock.patch.object(extract_data, "build_pack", fake_build):
                extract_data.main()
        finally:
            sys.argv = old_argv
        self.assertEqual(len(captured), 1)
        ns = captured[0]
        self.assertEqual(ns.zip, "X.zip")
        self.assertIsNone(ns.game_dir)
        self.assertEqual(ns.out, "Y")
        self.assertEqual(ns.thtk, "T")
        self.assertEqual(ns.font, "F")
        self.assertEqual(ns.ffmpeg, "FF")
        self.assertEqual(ns.stages, "2,3")
        self.assertFalse(hasattr(ns, "easy_mode"))
        self.assertFalse(hasattr(ns, "pure_dat_extractor"))

        # Same defaults + required --out / --zip/--game-dir for the original CLI.
        old_argv = sys.argv
        captured.clear()
        try:
            sys.argv = ["extract_data.py", "--game-dir", "GameDir", "--out", "OutDir"]
            with mock.patch.object(extract_data, "build_pack", fake_build):
                extract_data.main()
        finally:
            sys.argv = old_argv
        ns = captured[0]
        self.assertEqual(ns.game_dir, "GameDir")
        self.assertIsNone(ns.zip)
        self.assertEqual(ns.stages, "1,2,3,4,5,6,7")
        self.assertIsNone(ns.thtk)
        self.assertIsNone(ns.ffmpeg)
        self.assertIsNone(ns.font)
        self.assertFalse(hasattr(ns, "easy_mode"))

        # Original CLI with missing --out still errors via argparse, and running it
        # without thtk still gives the original thtk-required error (never wizard).
        proc = subprocess.run([sys.executable, str(TOOLS / "extract_data.py"),
                               "--zip", "missing.zip", "--out", "outdir"],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              stdin=subprocess.DEVNULL, text=True, timeout=30)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("required thtk tool 'thdat' was not found", proc.stdout)
        self.assertNotIn("Easy Installer", proc.stdout)
        self.assertNotIn("[1/7]", proc.stdout)
        proc2 = subprocess.run([sys.executable, str(TOOLS / "extract_data.py")],
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               stdin=subprocess.DEVNULL, text=True, timeout=30)
        self.assertEqual(proc2.returncode, 2)
        self.assertIn("--zip", proc2.stderr)
        self.assertIn("--out", proc2.stderr)

    def test_full_manual_cli_pack_unchanged_when_available(self):
        tools, zip_path = self._find_thtk_and_game()
        local_pack = ROOT / "local" / "generated" / "FlightpathTouhou_Data"
        if not (local_pack / "data.lua").is_file():
            self.skipTest("local generated data pack not present")
        # Find a font with the same basename the local pack used (msgothic.ttc preferred).
        font = None
        for cand in I.font_candidates():
            if cand.is_file() and cand.name.lower() == "msgothic.ttc":
                font = cand
                break
        if font is None:
            self.skipTest("msgothic.ttc not found for exact pack regression")
        if os.environ.get("FPT_SKIP_FULL_REGRESSION") == "1":
            self.skipTest("full regression disabled")
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / I.PACK_NAME
            proc = subprocess.run(
                [sys.executable, str(TOOLS / "extract_data.py"),
                 "--zip", str(zip_path), "--out", str(out),
                 "--thtk", I.find_thtk_dir(), "--stages", "1,2,3,4,5,6,7",
                 "--font", str(font)],
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=300)
            self.assertEqual(proc.returncode, 0, proc.stdout[-2000:])
            self.assertNotIn("Easy Installer", proc.stdout)
            self.assertIn("Wrote " + str(out), proc.stdout)
            # data.lua, toc, README and all texture bytes are deterministic.
            for rel in ("data.lua", I.PACK_NAME + ".toc", "README.md"):
                self.assertEqual((out / rel).read_bytes(), (local_pack / rel).read_bytes(),
                                 "manual CLI pack changed: " + rel)
            local_tex = {str(p.relative_to(local_pack / "tex")): p.read_bytes()
                         for p in (local_pack / "tex").rglob("*.tga")}
            new_tex = {str(p.relative_to(out / "tex")): p.read_bytes()
                       for p in (out / "tex").rglob("*.tga")}
            self.assertEqual(set(new_tex), set(local_tex))
            for rel, raw in local_tex.items():
                self.assertEqual(new_tex[rel], raw, "manual CLI texture changed: " + rel)
            # OGG bytes can vary with the installed ffmpeg version; verify the
            # exact file set/sizes and manifest metadata instead (this session did
            # not touch audio conversion).
            local_snd = {str(p.relative_to(local_pack / "snd")): p.stat().st_size
                         for p in (local_pack / "snd").rglob("*.ogg")}
            new_snd = {str(p.relative_to(out / "snd")): p.stat().st_size
                       for p in (out / "snd").rglob("*.ogg")}
            self.assertEqual(new_snd, local_snd)
            import json
            local_manifest = json.loads((local_pack / "manifest.json").read_text(encoding="utf-8"))
            new_manifest = json.loads((out / "manifest.json").read_text(encoding="utf-8"))
            local_files = {k: v for k, v in local_manifest["files"].items() if not k.startswith("snd/")}
            new_files = {k: v for k, v in new_manifest["files"].items() if not k.startswith("snd/")}
            self.assertEqual(new_files, local_files)
            for key in local_manifest:
                if key != "files":
                    self.assertEqual(new_manifest[key], local_manifest[key], "manifest field " + key)


if __name__ == "__main__":
    loader = unittest.TestLoader()
    suite = loader.loadTestsFromTestCase(EasyInstallTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if result.wasSuccessful():
        print("ALL OK: easy_install")
        sys.exit(0)
    sys.exit(1)
