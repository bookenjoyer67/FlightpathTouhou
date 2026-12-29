#!/usr/bin/env python3
"""Serve the Flightpath Touhou browser replay player over local HTTP.

Use this when you do NOT want to run build_bundle.py: the player then reads
the addon's src/*.lua files and the installed FlightpathTouhou_Data folder
(data.lua + TGA textures) over http://127.0.0.1 (the JS player decodes the
TGAs on the fly).  Double-clicking tools/replay_web/index.html directly needs
the generated webdata.js bundle instead (see README.md).

Usage:
    python3 tools/replay_web/serve.py [--pack DIR] [--port 8765] [--no-open]
"""
from __future__ import annotations

import argparse
import functools
import http.server
import os
import shutil
import socketserver
import sys
import tempfile
import threading
import webbrowser
from pathlib import Path

HERE = Path(__file__).resolve().parent
ADDON_ROOT = HERE.parent.parent  # .../FlightpathTouhou


def find_pack(explicit: str | None) -> Path:
    cands = []
    if explicit:
        cands.append(Path(explicit))
    else:
        cands += [
            ADDON_ROOT.parent / "FlightpathTouhou_Data",
            ADDON_ROOT / "local" / "generated" / "FlightpathTouhou_Data",
            Path.cwd() / "FlightpathTouhou_Data",
            Path.cwd() / "local" / "generated" / "FlightpathTouhou_Data",
        ]
    for c in cands:
        p = c if c.is_absolute() else (Path.cwd() / c)
        if (p / "data.lua").is_file() and (p / "tex").is_dir():
            return p.resolve()
    raise SystemExit(
        "serve.py: FlightpathTouhou_Data not found. Pass --pack DIR pointing at your "
        "generated data pack folder (the one containing data.lua and tex/)."
    )


class ReuseTCPServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Serve the Flightpath Touhou browser replay player")
    ap.add_argument("--pack", help="path to FlightpathTouhou_Data (default: sibling of the addon or local/generated)")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--no-open", action="store_true", help="do not open the default browser")
    args = ap.parse_args(argv)

    pack = find_pack(args.pack)
    addon_parent = ADDON_ROOT.parent
    if pack.parent == addon_parent and pack.name == "FlightpathTouhou_Data":
        serve_root = addon_parent
        url_pack = "/FlightpathTouhou_Data"
        tmp = None
        addon_url_name = ADDON_ROOT.name
    else:
        tmp = Path(tempfile.mkdtemp(prefix="fpt_web_"))
        tmp_addon = tmp / "FlightpathTouhou"
        tmp_pack = tmp / "FlightpathTouhou_Data"
        try:
            os.symlink(ADDON_ROOT, tmp_addon, target_is_directory=True)
            os.symlink(pack, tmp_pack, target_is_directory=True)
        except OSError as exc:
            shutil.rmtree(tmp, ignore_errors=True)
            raise SystemExit(
                "serve.py: could not create temporary symlinks (%s). Run build_bundle.py and "
                "open index.html directly instead." % exc
            )
        serve_root = tmp
        url_pack = "/FlightpathTouhou_Data"
        addon_url_name = "FlightpathTouhou"

    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(serve_root))
    # Quiet request logging unless FPT_SERVE_VERBOSE is set.
    if not os.environ.get("FPT_SERVE_VERBOSE"):
        class QuietHandler(http.server.SimpleHTTPRequestHandler):
            def log_message(self, fmt, *a):
                pass
        handler = functools.partial(QuietHandler, directory=str(serve_root))

    httpd = ReuseTCPServer(("127.0.0.1", args.port), handler)
    port = httpd.server_address[1]
    url = "http://127.0.0.1:%d/%s/tools/replay_web/index.html?mode=http&pack=%s" % (
        port, addon_url_name, url_pack)
    print("Flightpath Touhou web replay player (HTTP mode)")
    print("  addon: %s" % ADDON_ROOT)
    print("  pack:  %s" % pack)
    print("  URL:   %s" % url)
    print("Press Ctrl+C to stop.")
    if not args.no_open:
        try:
            webbrowser.open(url)
        except Exception:
            pass
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
    finally:
        httpd.server_close()
        if tmp is not None:
            shutil.rmtree(tmp, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
