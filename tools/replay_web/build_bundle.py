#!/usr/bin/env python3
"""Build the local asset/source bundle for the Flightpath Touhou browser
replay player (tools/replay_web/webdata.js).

The web player runs the REAL addon Lua modules inside the browser (fengari)
and paints the harvested WoW frame tree with the private data pack's textures.
Browsers refuse to read arbitrary local files from a file:// page (fetch/XHR
CORS + TGA is not a browser image format), so double-clicking index.html uses
a generated webdata.js that embeds:

  * the addon Lua sources (src/*.lua from FlightpathTouhou.toc),
  * tools/replay_web/wow_mock.lua + web_bridge.lua,
  * the private data pack's data.lua (decoded scripts/timeline),
  * every data-pack and addon texture as a base64 PNG data URL.

Everything embedded here is derived from the user's own Touhou 6 copy and the
installed addon; webdata.js is gitignored and never ships in the addon zip.
Re-run this script after updating the addon or rebuilding the data pack.

Usage:
    python3 tools/replay_web/build_bundle.py [--pack DIR] [--out FILE]
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import struct
import sys
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
TOC = REPO / "FlightpathTouhou.toc"


def find_pack(explicit: str | None) -> Path:
    candidates = []
    if explicit:
        candidates.append(Path(explicit))
    else:
        candidates += [
            REPO / "local" / "generated" / "FlightpathTouhou_Data",
            REPO.parent / "FlightpathTouhou_Data",
            REPO.parent / "Interface" / "AddOns" / "FlightpathTouhou_Data",
            HERE / ".." / ".." / "FlightpathTouhou_Data",
        ]
    for c in candidates:
        p = c if c.is_absolute() else (Path.cwd() / c)
        if (p / "data.lua").is_file() and (p / "tex").is_dir():
            return p.resolve()
    shown = ", ".join(str(c) for c in candidates)
    raise SystemExit(
        "replay_web build_bundle: data pack not found (looked in: %s). "
        "Pass --pack DIR pointing at your generated FlightpathTouhou_Data folder." % shown
    )


def tga_to_png_rgba(path: Path) -> tuple[int, int, bytes]:
    """Decode an uncompressed 24/32-bit true-colour TGA to RGBA rows (top-down)."""
    data = path.read_bytes()
    if len(data) < 18:
        raise ValueError(f"{path}: truncated TGA")
    id_len, cmap, img_type = struct.unpack_from("<BBB", data, 0)
    width, height, bpp, desc = struct.unpack_from("<HHBB", data, 12)
    if img_type != 2 or cmap != 0 or bpp not in (24, 32):
        raise ValueError(f"{path}: unsupported TGA (type={img_type}, bpp={bpp})")
    off = 18 + id_len
    bpp_bytes = bpp // 8
    stride = width * bpp_bytes
    need = off + stride * height
    if len(data) < need:
        raise ValueError(f"{path}: truncated pixel data")
    top_origin = bool(desc & 0x20)
    right_origin = bool(desc & 0x10)
    out = bytearray(width * height * 4)
    for y in range(height):
        src_y = y if top_origin else (height - 1 - y)
        row = data[off + src_y * stride: off + src_y * stride + stride]
        dst_row = y * width * 4
        if bpp_bytes == 4:
            # BGRA -> RGBA
            out[dst_row:dst_row + width * 4:4] = row[2::4]
            out[dst_row + 1:dst_row + width * 4:4] = row[1::4]
            out[dst_row + 2:dst_row + width * 4:4] = row[0::4]
            out[dst_row + 3:dst_row + width * 4:4] = row[3::4]
        else:
            out[dst_row:dst_row + width * 4:4] = row[2::3]
            out[dst_row + 1:dst_row + width * 4:4] = row[1::3]
            out[dst_row + 2:dst_row + width * 4:4] = row[0::3]
            out[dst_row + 3:dst_row + width * 4:4] = b"\xff" * width
    if right_origin:
        for y in range(height):
            base = y * width * 4
            row = out[base:base + width * 4]
            flipped = bytearray(width * 4)
            for x in range(width):
                s = (width - 1 - x) * 4
                flipped[x * 4:x * 4 + 4] = row[s:s + 4]
            out[base:base + width * 4] = flipped
    return width, height, bytes(out)


def png_chunk(kind: bytes, payload: bytes) -> bytes:
    return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload) & 0xFFFFFFFF)


def encode_png_rgba(width: int, height: int, rgba: bytes, level: int = 6) -> bytes:
    stride = width * 4
    raw = bytearray((stride + 1) * height)
    for y in range(height):
        raw[y * (stride + 1)] = 0  # filter: none (keeps encoding simple/fast)
        raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)] = rgba[y * stride:(y + 1) * stride]
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", ihdr)
        + png_chunk(b"IDAT", zlib.compress(bytes(raw), level))
        + png_chunk(b"IEND", b"")
    )


def normalize_key(rel: str) -> str:
    rel = rel.replace("\\", "/").lower()
    if rel.startswith("interface/addons/"):
        rel = rel[len("interface/addons/"):]
    return rel


def to_data_url(path: Path, cache: dict[Path, str]) -> str:
    if path in cache:
        return cache[path]
    w, h, rgba = tga_to_png_rgba(path)
    png = encode_png_rgba(w, h, rgba)
    url = "data:image/png;base64," + base64.b64encode(png).decode("ascii")
    cache[path] = url
    return url


def read_toc_files() -> list[str]:
    files = []
    for line in TOC.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or not line.endswith(".lua"):
            continue
        files.append(line.replace("\\", "/"))
    return files


def build(pack: Path, out: Path, quiet: bool = False) -> dict:
    sources: dict[str, str] = {}
    sources["wow_mock.lua"] = (HERE / "wow_mock.lua").read_text(encoding="utf-8")
    for rel in read_toc_files():
        sources[rel] = (REPO / rel).read_text(encoding="utf-8")
    sources["web_bridge.lua"] = (HERE / "web_bridge.lua").read_text(encoding="utf-8")

    data_lua_path = pack / "data.lua"
    pack_version = "?"
    for line in data_lua_path.read_text(encoding="utf-8", errors="replace").splitlines()[:12]:
        if "packVersion" in line:
            pack_version = line.split('"')[1] if '"' in line else line.strip()
            break

    assets: dict[str, str] = {}
    cache: dict[Path, str] = {}
    for tga in sorted((REPO / "tex").glob("*.tga")):
        assets[normalize_key("FlightpathTouhou/tex/" + tga.name)] = to_data_url(tga, cache)
    for tga in sorted((pack / "tex").glob("*.tga")):
        assets[normalize_key("FlightpathTouhou_Data/tex/" + tga.name)] = to_data_url(tga, cache)

    payload = {
        "packVersion": pack_version,
        "dataLua": data_lua_path.read_text(encoding="utf-8"),
        "sources": sources,
        "assets": assets,
    }
    out.parent.mkdir(parents=True, exist_ok=True)
    with open(out, "w", encoding="utf-8") as fh:
        fh.write("// Generated by tools/replay_web/build_bundle.py - LOCAL/PRIVATE, do not commit or redistribute.\n")
        fh.write("// Embeds addon Lua sources + the user's generated data pack + base64 PNG textures.\n")
        fh.write("window.FPT_WEB = ")
        json.dump(payload, fh, separators=(",", ":"))
        fh.write(";\n")
    if not quiet:
        print(f"wrote {out} ({out.stat().st_size / 1048576:.2f} MB): {len(sources)} Lua sources, "
              f"{len(assets)} textures, pack {pack_version}")
    payload["_path"] = str(out)
    payload["_bytes"] = out.stat().st_size
    return payload


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Build webdata.js for the Flightpath Touhou browser replay player")
    ap.add_argument("--pack", help="path to the generated FlightpathTouhou_Data folder")
    ap.add_argument("--out", default=str(HERE / "webdata.js"), help="output JS file (default tools/replay_web/webdata.js)")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args(argv)
    pack = find_pack(args.pack)
    build(pack, Path(args.out).resolve(), quiet=args.quiet)
    return 0


if __name__ == "__main__":
    sys.exit(main())
