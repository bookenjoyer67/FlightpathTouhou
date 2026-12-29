#!/usr/bin/env python3
"""Tests for the browser replay player tool (tools/replay_web/).

Covers the pure-Python bundle builder (TGA decoder / PNG encoder / pack
discovery / key normalization) and, when the local data pack + Node.js +
tools/replay_web/node_modules are available, runs the real engine parity test
(tools/replay_web/test_engine_node.js) inside the vendored wasmoon runtime.

Run directly:  python3 tests/test_replay_web.py
"""
from __future__ import annotations

import importlib.util
import os
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "replay_web"
REQUIRED_SHIPPED = [
    "index.html", "style.css", "player.js", "renderer.js", "engine.js",
    "build_bundle.py", "serve.py", "README.md", "wow_mock.lua", "web_bridge.lua",
    "vendor/wasmoon.js", "vendor/wasmoon-glue.js", "vendor/WASMOON-LICENSE.txt",
]


def load_builder():
    spec = importlib.util.spec_from_file_location("replay_web_build_bundle", TOOL / "build_bundle.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def check(cond, msg):
    if not cond:
        raise AssertionError("FAIL: " + msg)


def test_static_files():
    for rel in REQUIRED_SHIPPED:
        p = TOOL / rel
        check(p.is_file() and p.stat().st_size > 0, "missing shipped replay_web file: " + rel)
    html = (TOOL / "index.html").read_text(encoding="utf-8")
    for needle in ("vendor/wasmoon-glue.js", "vendor/wasmoon.js", "renderer.js", "engine.js", "player.js", "webdata.js"):
        check(needle in html, "index.html missing script reference " + needle)
    # The vendored runtime is self-contained (no network CDN URLs in index.html).
    for bad in ("http://", "https://", "//unpkg", "//cdn"):
        check(bad not in html, "index.html must not reference network resources: " + bad)
    for js in ("player.js", "renderer.js", "engine.js"):
        text = (TOOL / js).read_text(encoding="utf-8")
        check("http://" not in text and "https://" not in text, js + " must not reference network URLs")
    # Shareable URL replay param + Copy link button.
    check('id="copyLinkBtn"' in html and "Copy link" in html, "index.html missing Copy link button")
    player = (TOOL / "player.js").read_text(encoding="utf-8")
    for needle in ("decodeReplayParam", "buildReplayLink", "copyReplayLink", "autoplay",
                   "URLSearchParams(location.search)", "navigator.clipboard"):
        check(needle in player, "player.js missing URL/copy-link helper " + needle)
    readme = (TOOL / "README.md").read_text(encoding="utf-8")
    check("autoplay=1" in readme and "Copy link" in readme, "README.md missing URL/Copy link docs")
    check("compact v3" in readme and "compact v2" in readme, "README.md missing v3/v2 decoder docs")
    bridge = (TOOL / "web_bridge.lua").read_text(encoding="utf-8")
    check("Replay.DecodeExport" in bridge and "Replay.EncodeExport" not in bridge,
          "web_bridge must decode via addon Replay.DecodeExport (v1/v2/v3)")
    for fname in ("player.js", "index.html", "style.css", "web_bridge.lua"):
        check("16384" not in (TOOL / fname).read_text(encoding="utf-8"),
              fname + " still references old 16384 export cap")
    player_text = (TOOL / "player.js").read_text(encoding="utf-8")
    bridge_text = (TOOL / "web_bridge.lua").read_text(encoding="utf-8")
    for needle in ("65535", "49152"):
        check(needle in player_text, "player.js missing raised export cap " + needle)
    check("MAX_EXPORT_LENGTH" in bridge_text and "export data too long" in bridge_text,
          "web_bridge.lua missing raised line cap guard")


def test_tga_png_roundtrip():
    b = load_builder()
    # Build a tiny synthetic 24-bit bottom-origin TGA (2x2), decode, verify RGBA rows.
    w, h = 2, 2
    # bottom row first in file: (B,G,R): pixel(0,1)=blue(0,0,255), pixel(1,1)=green(0,255,0)
    # top row: pixel(0,0)=red(255,0,0), pixel(1,0)=white(255,255,255)
    pixels = bytes([255, 0, 0, 0, 255, 0,   0, 0, 255, 255, 255, 255])
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 24, 0)
    with tempfile.TemporaryDirectory() as td:
        p = Path(td) / "t.tga"
        p.write_bytes(header + pixels)
        dw, dh, rgba = b.tga_to_png_rgba(p)
        check((dw, dh) == (w, h), "decoded dimensions")
        # top-left pixel must be red
        check(tuple(rgba[0:4]) == (255, 0, 0, 255), "top-left red: %r" % (rgba[0:4],))
        check(tuple(rgba[4:8]) == (255, 255, 255, 255), "top-right white")
        check(tuple(rgba[8:12]) == (0, 0, 255, 255), "bottom-left blue")
        check(tuple(rgba[12:16]) == (0, 255, 0, 255), "bottom-right green")
        png = b.encode_png_rgba(dw, dh, rgba)
        check(png[:8] == b"\x89PNG\r\n\x1a\n", "PNG signature")
        # parse IHDR + IDAT and inflate back to verify pixels roundtrip
        pos = 8
        idat = b""
        ihdr = None
        while pos < len(png):
            ln = struct.unpack(">I", png[pos:pos + 4])[0]
            kind = png[pos + 4:pos + 8]
            payload = png[pos + 8:pos + 8 + ln]
            if kind == b"IHDR":
                ihdr = struct.unpack(">IIBBBBB", payload)
            elif kind == b"IDAT":
                idat += payload
            pos += 12 + ln
        check(ihdr[:4] == (w, h, 8, 6), "IHDR dimensions/type")
        raw = zlib.decompress(idat)
        stride = 1 + w * 4
        check(len(raw) == stride * h and raw[0] == 0 and raw[stride] == 0, "PNG filter rows")
        check(raw[1:1 + 8] == rgba[:8] and raw[stride + 1:stride + 9] == rgba[8:], "PNG pixel payload matches RGBA")
    # Real addon texture (procedural, tracked in repo) decodes to 256x256.
    real = ROOT / "tex" / "icon.tga"
    rw, rh, rrgba = b.tga_to_png_rgba(real)
    check(rw in (64, 128, 256) and rh == rw and len(rrgba) == rw * rh * 4, "icon.tga decodes")


def test_keys_and_pack_discovery():
    b = load_builder()
    check(b.normalize_key("Interface\\AddOns\\FlightpathTouhou_Data\\tex\\player.tga") ==
          "flightpathtouhou_data/tex/player.tga", "normalize_key strips Interface\\AddOns")
    check(b.normalize_key("Interface/AddOns/FlightpathTouhou/tex/icon.tga") ==
          "flightpathtouhou/tex/icon.tga", "normalize_key handles forward slashes")
    with tempfile.TemporaryDirectory() as td:
        fake = Path(td) / "Pack"
        (fake / "tex").mkdir(parents=True)
        (fake / "data.lua").write_text('FlightpathTouhouData = { packVersion = "0.8.4" }\n')
        check(b.find_pack(str(fake)) == fake.resolve(), "find_pack --pack")
        # build() requires addon sources; call with explicit pack and temp output
        out = Path(td) / "webdata.js"
        payload = b.build(fake, out, quiet=True)
        text = out.read_text()
        check("window.FPT_WEB = " in text and '"packVersion":"0.8.4"' in text, "bundle header/packVersion")
        check("dataLua" in payload and "sources" in payload and "assets" in payload, "bundle keys")
        check("flightpathtouhou/tex/icon.tga" in payload["assets"], "addon textures embedded")
        check(payload["assets"]["flightpathtouhou/tex/icon.tga"].startswith("data:image/png;base64,"), "PNG data URL")
        check("src/core.lua" in payload["sources"] and "wow_mock.lua" in payload["sources"] and
              "web_bridge.lua" in payload["sources"], "sources embedded")
        check(payload["dataLua"].startswith("FlightpathTouhouData = {"), "data.lua embedded")
        check("data.lua" not in payload["sources"], "data.lua kept out of sources map")


def test_engine_node_if_available():
    pack = ROOT / "local" / "generated" / "FlightpathTouhou_Data"
    if not (pack / "data.lua").is_file():
        print("  (engine node test skipped: local data pack missing)")
        return
    if not (TOOL / "node_modules" / "wasmoon" / "dist" / "glue.wasm").is_file():
        print("  (engine node test skipped: tools/replay_web/node_modules not installed)")
        return
    try:
        proc = subprocess.run(["node", str(TOOL / "test_engine_node.js")], cwd=ROOT,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=120)
    except FileNotFoundError:
        print("  (engine node test skipped: node not installed)")
        return
    if proc.returncode != 0 or "ALL OK: replay_web engine node" not in proc.stdout:
        print(proc.stdout)
        raise AssertionError("FAIL: replay_web engine node test failed")
    print("  (engine node test passed)")


def main():
    test_static_files()
    test_tga_png_roundtrip()
    test_keys_and_pack_discovery()
    test_engine_node_if_available()
    print("ALL OK: replay_web")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # noqa: BLE001
        print(str(exc), file=sys.stderr)
        sys.exit(1)
