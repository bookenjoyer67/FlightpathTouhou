#!/usr/bin/env python3
"""Build the local Flightpath Touhou_Data addon from a personal Touhou 6 copy.

This tool reads a clean Japanese 1.02h installation (folder or the release zip),
extracts Stage 1's real scripts and sprites with thtk, and writes a private
load-on-demand addon:

    FlightpathTouhou_Data/
        FlightpathTouhou_Data.toc
        data.lua
        tex/*.tga
        manifest.json

Nothing it outputs is meant to be redistributed: the data and images are
derived from the original game. Keep the generated folder local.

Requirements:
    Python 3, Pillow, and a built thtk toolkit. Point --thtk at the thtk build
    directory (containing thdat/thdat, thanm/thanm, thmsg/thmsg) or have those
    tools on PATH.

Example:
    python3 tools/extract_data.py \
        --zip "$HOME/Documents/downloads/Touhou 6 - The Embodiment of Scarlet Devil.zip" \
        --out local/generated/FlightpathTouhou_Data \
        --thtk /tmp/fptouhou/thtk/build
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

EXE_NAME = "東方紅魔郷.exe"
TARGET_SHA256 = "9f76483c46256804792399296619c1274363c31cd8f1775fafb55106fb852245"
DAT_NAMES = [
    "紅魔郷CM.DAT",
    "紅魔郷ED.DAT",
    "紅魔郷IN.DAT",
    "紅魔郷MD.DAT",
    "紅魔郷ST.DAT",
    "紅魔郷TL.DAT",
]
PACK_NAME = "FlightpathTouhou_Data"
PACK_VERSION = "0.8.7"
PACK_SCHEMA = 2

# --------------------------------------------------------------------------- thcrap translations
# Optional dialogue/ending translations from a thcrap language repo shipped in
# the user's own Touhou 6 archive (or provided with --tr-dir). Only normalized
# plain text is written into the private local data pack; no translation assets
# are redistributed.
TRANSLATION_TAG_RE = re.compile(r"<([A-Za-z]+)\$([^>]*)>")


def normalize_translation_markup(raw: str) -> tuple[str, str | None, str | None]:
    """Normalize one thcrap markup line into (plain_text, speaker, color).

    Markup forms seen in the thpatch lang_en th06 jdiffs:
      <c$Reimu:$12345678> "Ah, this is how summer should be."
      <c$$12345678"> You wouldn't even be able to ...
      <c$Rumia$Youkai of the Dusk>
      So you <i$are> strong, then.
    c$ tags with a trailing 6/8-hex color token yield speaker+color and are
    removed; a c$ tag whose trailing token is not hex is treated as
    speaker$text and keeps the text. Other tags (i$You) keep their argument.
    """
    line = str(raw)
    out = []
    speaker = None
    color = None
    pos = 0
    changed = False
    for m in TRANSLATION_TAG_RE.finditer(line):
        out.append(line[pos:m.start()])
        tag = m.group(1).lower()
        body = m.group(2)
        changed = True
        if tag == "c":
            if "$" in body:
                head, tail = body.rsplit("$", 1)
            else:
                head, tail = "", body
            tail_clean = tail.rstrip("\"' ")
            if re.fullmatch(r"[0-9A-Fa-f]{6,8}", tail_clean):
                sp = head.strip().rstrip(":").strip()
                if sp and speaker is None:
                    speaker = sp
                color = tail_clean.lower()
            else:
                sp = head.strip()
                if sp and speaker is None:
                    speaker = sp
                out.append(tail)
        else:
            out.append(body)
        pos = m.end()
    out.append(line[pos:])
    plain = "".join(out)
    if changed:
        plain = plain.lstrip(" ")
    return plain, speaker, color


def normalize_translation_block(lines: list) -> dict:
    plain_lines = []
    speaker = None
    color = None
    first_speaker = None
    for raw in lines:
        plain, sp, col = normalize_translation_markup(str(raw))
        plain_lines.append(plain)
        if sp and first_speaker is None:
            first_speaker = sp
        if sp and speaker is None:
            speaker = sp
        if col and color is None:
            color = col
    # Speaker of the first line wins if later lines carry different names.
    if first_speaker is not None:
        speaker = first_speaker
    entry = {"lines": plain_lines}
    if speaker:
        entry["speaker"] = speaker
    if color:
        entry["color"] = color
    return entry


def msg_block_keys(ops: list) -> set:
    """Compute the thcrap msg jdiff keys present in a decoded msg script.

    Rule verified against the thpatch lang_en msg1..7 jdiffs:
      * Each TEXT_DIALOGUE (op 3) with line slot 0 starts a new dialogue block
        keyed "<time>_<ordinal>" where ordinal counts earlier slot-0 blocks at
        the same time (0-based). Subsequent slot-1 lines at later times belong
        to the current block (no separate key); a block's translation lines
        cover the whole block even when the Japanese second line arrives later.
      * All TEXT_INTRO (op 8) lines at the same time form one header block
        keyed "<time>_h1_0".
    """
    keys = set()
    counts: dict[int, int] = {}
    intro_times = set()
    for ins in ops or []:
        o = ins.get("o")
        a = ins.get("a") or []
        t = ins.get("t", 0)
        if o == MSG_OP_TEXT_DIALOGUE:
            slot = a[1] if len(a) > 1 else 0
            if slot == 0:
                ordinal = counts.get(t, 0)
                counts[t] = ordinal + 1
                keys.add(f"{t}_{ordinal}")
        elif o == MSG_OP_TEXT_INTRO:
            if t not in intro_times:
                intro_times.add(t)
                keys.add(f"{t}_h1_0")
    return keys


def _collect_jdiffs_from_zip(zip_path: Path) -> dict[str, dict[str, bytes]]:
    found: dict[str, dict[str, bytes]] = {}
    with zipfile.ZipFile(zip_path) as z:
        for info in z.infolist():
            if info.is_dir():
                continue
            name = info.filename
            m = re.search(r"(?:^|/)thcrap/repos/[^/]+/lang_([^/]+)/th06/([^/]+)$", name)
            if m:
                locale = m.group(1).lower()
                base = m.group(2)
                if not (re.fullmatch(r"msg\d+\.dat\.jdiff", base)
                        or re.fullmatch(r"end[0-9A-Za-z_]*\.end\.jdiff", base)
                        or base in ("spells.js", "stages.js", "musiccmt.js")):
                    continue
                with z.open(info) as f:
                    found.setdefault(locale, {})[base] = f.read()
                continue
            # thcrap lang_<locale>/stringdefs.js holds shared UI/bomb names
            # (th06 Bomb Reimu A/B, Marisa A/B are the four player bombs).
            m = re.search(r"(?:^|/)thcrap/repos/[^/]+/lang_([^/]+)/stringdefs\.js$", name)
            if m:
                locale = m.group(1).lower()
                with z.open(info) as f:
                    found.setdefault(locale, {})["stringdefs.js"] = f.read()
    return found


def _locale_from_path(path: Path) -> str | None:
    for part in reversed(path.parts):
        m = re.fullmatch(r"lang_([A-Za-z0-9_-]+)", part)
        if m:
            return m.group(1).lower()
    return None


def _collect_jdiffs_from_dir(root: Path) -> dict[str, dict[str, bytes]]:
    found: dict[str, dict[str, bytes]] = {}
    if not root.is_dir():
        return found
    for path in sorted(root.rglob("*.jdiff")):
        base = path.name
        if not (re.fullmatch(r"msg\d+\.dat\.jdiff", base)
                or re.fullmatch(r"end[0-9A-Za-z_]*\.end\.jdiff", base)):
            continue
        locale = _locale_from_path(path)
        if locale is None:
            # --tr-dir pointing directly at a th06 folder without lang_* above.
            locale = "en"
        found.setdefault(locale, {})[base] = path.read_bytes()
    # Shared stringdefs.js (bomb names etc.) from each lang_<locale> dir.
    for path in sorted(root.rglob("stringdefs.js")):
        locale = _locale_from_path(path)
        if locale is None:
            # --tr-dir pointing directly at a locale folder or th06 dir.
            locale = _locale_from_path(root) or "en"
        found.setdefault(locale, {})["stringdefs.js"] = path.read_bytes()
    # Optional JS metadata (spells/stages/music comments), only beside jdiffs.
    for path in sorted(root.rglob("*.js")):
        if path.name not in ("spells.js", "stages.js", "musiccmt.js"):
            continue
        locale = _locale_from_path(path)
        if locale is None:
            locale = "en"
        if locale in found and path.name not in found[locale]:
            found[locale][path.name] = path.read_bytes()
    return found


def load_translation_sources(zip_path: Path | None, game_dir: Path | None,
                              tr_dir: Path | None) -> dict[str, dict[str, bytes]]:
    if tr_dir is not None:
        return _collect_jdiffs_from_dir(tr_dir)
    if zip_path is not None and zip_path.is_file():
        found = _collect_jdiffs_from_zip(zip_path)
        if found:
            return found
    if game_dir is not None and game_dir.is_dir():
        found = _collect_jdiffs_from_dir(game_dir)
        if found:
            return found
    return {}


def parse_translations(sources: dict[str, dict[str, bytes]], stages: dict,
                       stage_ids: list[int], endings: dict | None = None) -> tuple[dict, dict]:
    """Parse thcrap jdiffs into pack data + per-locale/stage match stats.

    When parsed ending scripts are supplied, end*.end.jdiff keys are verified
    against the physical line index of each consecutive Japanese text-line
    block (key "<line>" or extra-key "#<line>") so a key->line mapping drift is
    rejected loudly instead of silently mismatching lines at runtime.
    """
    translations: dict[str, dict] = {}
    stats: dict[str, dict] = {}
    for locale, files in sorted(sources.items()):
        loc = {"source": f"thcrap thpatch lang_{locale}", "msg": {}, "end": {}}
        lstats = {"stages": {}, "endFiles": 0, "endEntries": 0}
        for n in stage_ids:
            fname = f"msg{n}.dat.jdiff"
            if fname not in files:
                continue
            try:
                data = json.loads(files[fname].decode("utf-8-sig"))
            except Exception as exc:
                print(f"  translations [{locale}] stage {n}: skipped invalid json ({exc})")
                continue
            msg_scripts = stages[n]["dialogue"]["scripts"]
            stage_out: dict = {}
            matched = 0
            unmatched = 0
            unmatched_keys = []
            for script_key, entries in (data.items() if isinstance(data, dict) else []):
                try:
                    idx = int(script_key)
                except (TypeError, ValueError):
                    continue
                ops = msg_scripts.get(idx)
                keys = msg_block_keys(ops) if ops is not None else set()
                script_out = {}
                if isinstance(entries, dict):
                    for key, val in entries.items():
                        if key not in keys:
                            unmatched += 1
                            unmatched_keys.append(f"{script_key}:{key}")
                            continue
                        lines = val.get("lines") if isinstance(val, dict) else None
                        if not isinstance(lines, list):
                            unmatched += 1
                            unmatched_keys.append(f"{script_key}:{key}")
                            continue
                        script_out[str(key)] = normalize_translation_block(lines)
                        matched += 1
                if script_out:
                    stage_out[str(idx)] = script_out
            if stage_out:
                loc["msg"][str(n)] = stage_out
            lstats["stages"][str(n)] = {
                "matched": matched, "unmatched": unmatched,
                "unmatchedKeys": unmatched_keys,
            }
        valid_end_keys: dict[str, set[str]] = {}
        if endings:
            for fid, script in (endings.get("files") or {}).items():
                valid_end_keys[fid] = {
                    str(ins.get("key")) for ins in script.get("ops", [])
                    if ins.get("op") == "text" and ins.get("blockLine") == 0
                }
        end_out = {}
        end_unmatched_keys: list[str] = []
        for fname, raw in sorted(files.items()):
            m = re.fullmatch(r"(.+)\.end\.jdiff", fname)
            if not m:
                continue
            try:
                data = json.loads(raw.decode("utf-8-sig"))
            except Exception:
                continue
            fid = m.group(1)
            file_out = {}
            if isinstance(data, dict):
                for key, val in data.items():
                    ks = str(key)
                    base_key = ks[1:] if ks.startswith("#") else ks
                    if endings and (fid not in valid_end_keys or base_key not in valid_end_keys[fid]):
                        end_unmatched_keys.append(f"{fid}:{ks}")
                        continue
                    lines = val.get("lines") if isinstance(val, dict) else None
                    if isinstance(lines, list):
                        file_out[ks] = normalize_translation_block(lines)
            end_out[fid] = file_out
            lstats["endFiles"] += 1
            lstats["endEntries"] += len(file_out)
        lstats["endUnmatched"] = len(end_unmatched_keys)
        lstats["endUnmatchedKeys"] = end_unmatched_keys
        loc["end"] = end_out
        for key, fname in (("spells", "spells.js"), ("stages", "stages.js"),
                           ("music", "musiccmt.js")):
            if fname in files:
                try:
                    loc[key] = json.loads(files[fname].decode("utf-8-sig"))
                except Exception:
                    pass
        # thcrap lang_<locale>/stringdefs.js: only the four th06 player bomb
        # names are used (shotKey 0..3 = ReimuA, ReimuB, MarisaA, MarisaB).
        bombs_out: dict[str, dict] = {}
        if "stringdefs.js" in files:
            try:
                stringdefs = json.loads(files["stringdefs.js"].decode("utf-8-sig"))
            except Exception as exc:
                print(f"  translations [{locale}] skipped invalid stringdefs.js ({exc})")
                stringdefs = None
            if isinstance(stringdefs, dict):
                for shot_key, js_key in (
                    ("0", "th06 Bomb Reimu A"),
                    ("1", "th06 Bomb Reimu B"),
                    ("2", "th06 Bomb Marisa A"),
                    ("3", "th06 Bomb Marisa B"),
                ):
                    val = stringdefs.get(js_key)
                    if not isinstance(val, str) or not val.strip():
                        continue
                    entry = normalize_translation_block([val])
                    if entry["lines"] and entry["lines"][0].strip():
                        bombs_out[shot_key] = entry
        if bombs_out:
            loc["bombs"] = bombs_out
        lstats["spells"] = len(loc.get("spells") or {})
        lstats["bombs"] = len(bombs_out)
        lstats["stagesJs"] = len(loc.get("stages") or {})
        lstats["music"] = len(loc.get("music") or {})
        translations[locale] = loc
        stats[locale] = lstats
    return translations, stats

# Stage n uses bgm/th06_(2n).wav (stage) and bgm/th06_(2n+1).wav (boss) as
# named by its stageN.std songPaths.
def stage_audio_wavs(stage_id: int) -> list[str]:
    return [f"th06_{2 * stage_id:02d}.wav", f"th06_{2 * stage_id + 1:02d}.wav"]


# --------------------------------------------------------------------------- endings (紅魔郷ED.DAT)
# Source Ending.hpp / Ending.cpp opcodes:
#   0 fade in black, 1 fade out black, 2 fade in white, 3 fade out white,
#   a anm(vmIndex, scriptId, spriteId), b background(path), c color(bgr),
#   m music(path), M musicfade(seconds), r waitreset(max,min),
#   s setdelay(longDelay,shortDelay), v setscroll(coord), V scrollbg(dist,dur),
#   w wait(max,min), z end delete, F end switch(path), R clear.
# Ending_AddedCallback picks: Easy or continuesUsed != 0 -> end00b/end10b;
# otherwise Reimu A end00 / Reimu B end01, Marisa A end10 / Marisa B end11.
# Extra difficulty clears return to the result screen (no ending file).
ENDING_ORDER = ["end00", "end00b", "end01", "end10", "end10b", "end11", "staff00"]
ENDING_BACKGROUND_STEMS = [f"end{i:02d}" for i in range(14)] + ["staff00"]
ENDING_STAFF_ANMS = ["staff01", "staff02", "staff03"]


def decode_ending_cp932(raw: bytes) -> str:
    try:
        return raw.decode("cp932")
    except UnicodeDecodeError:
        return raw.decode("cp932", "replace")


def parse_end_script(raw: bytes, file_id: str) -> dict:
    """Tokenise a TH06 .end file into an ordered instruction list.

    Mirrors Ending::ParseEndFile's stream layout: one physical line per
    instruction (NUL-separated numeric args after the @op token, string args
    as the rest of the line); consecutive non-@ lines are text lines that form
    a translation block keyed by the 0-based physical line index of the
    block's first line. Text bytes are split into <=32-byte chunks exactly like
    the source parser's two 32-byte-at-a-time DrawTextToTextureLeft calls.
    """
    raw_lines = raw.split(b"\n")
    # A trailing newline yields one empty final element; keep physical line
    # numbers stable but skip it in the loop.
    ops: list[dict] = []
    text_blocks: dict[str, list[dict]] = {}
    text_color = 0
    block_key: str | None = None
    for idx, raw_line in enumerate(raw_lines):
        line = raw_line[:-1] if raw_line.endswith(b"\r") else raw_line
        stripped = line.replace(b"\0", b"").strip()
        if stripped == b"":
            block_key = None
            continue
        if line.startswith(b"@"):
            block_key = None
            tokens = line.split(b"\0")
            first = tokens[0]
            if len(first) < 2:
                raise SystemExit(f"{file_id}.end:{idx}: malformed @ opcode line")
            op = chr(first[1])
            rest = first[2:]
            params = ([rest] if rest != b"" else []) + [t for t in tokens[1:] if t != b""]
            ins: dict = {"op": op, "line": idx}
            if op in ("b", "m", "F"):
                if not rest:
                    raise SystemExit(f"{file_id}.end:{idx}: @{op} needs a path")
                ins["arg"] = decode_ending_cp932(rest)
            elif op in ("0", "1", "2", "3", "M", "v"):
                ins["args"] = [int(params[0].decode("ascii"))]
            elif op in ("c", "V", "s", "r", "w"):
                count = 1 if op == "c" else 2
                ins["args"] = [int(params[j].decode("ascii")) for j in range(count)]
                if op == "c":
                    text_color = ins["args"][0]
            elif op == "a":
                ins["args"] = [int(params[j].decode("ascii")) for j in range(3)]
            elif op in ("R", "z"):
                ins["args"] = []
            else:
                raise SystemExit(f"{file_id}.end:{idx}: unknown ending opcode @{op}")
            ops.append(ins)
        else:
            raw_text = line.split(b"\0", 1)[0]
            if raw_text.strip() == b"":
                block_key = None
                continue
            chunks: list[str] = []
            chunk_bytes: list[int] = []
            pos = 0
            while pos < len(raw_text):
                end = min(pos + 32, len(raw_text))
                while end > pos:
                    try:
                        raw_text[pos:end].decode("cp932")
                        break
                    except UnicodeDecodeError:
                        end -= 1
                if end <= pos:
                    end = min(pos + 2, len(raw_text))
                chunks.append(decode_ending_cp932(raw_text[pos:end]))
                chunk_bytes.append(end - pos)
                pos = end
            if block_key is None:
                block_key = str(idx)
                text_blocks[block_key] = []
            ins = {
                "op": "text",
                "line": idx,
                "text": decode_ending_cp932(raw_text),
                "chunks": chunks,
                "chunkBytes": chunk_bytes,
                "color": text_color,
                "key": block_key,
            }
            ops.append(ins)
            text_blocks[block_key].append(ins)
    for blist in text_blocks.values():
        for j, ins in enumerate(blist):
            ins["blockLine"] = j
            ins["blockLines"] = len(blist)
    return {
        "id": file_id,
        "source": f"data/end/{file_id}.end",
        "lineCount": len(raw_lines),
        "textLineCount": sum(len(v) for v in text_blocks.values()),
        "blocks": {k: [ins["line"] for ins in v] for k, v in text_blocks.items()},
        "ops": ops,
        "rawBytes": list(raw),
    }


def load_ending_scripts(ed_dir: Path) -> dict:
    """Parse every end*.end and staff00.end from the extracted ED archive."""
    missing = [f"{fid}.end" for fid in ENDING_ORDER if not (ed_dir / f"{fid}.end").is_file()]
    if missing:
        raise SystemExit(
            "ending archive 紅魔郷ED.DAT is missing required ending script(s): "
            + ", ".join(missing)
        )
    files: dict[str, dict] = {}
    order = list(ENDING_ORDER)
    for path in sorted(ed_dir.glob("end*.end")):
        fid = path.stem
        if fid not in order:
            order.append(fid)
    for fid in order:
        path = ed_dir / f"{fid}.end"
        if not path.is_file():
            continue
        files[fid] = parse_end_script(path.read_bytes(), fid)
    # Verify every referenced background/music and required staff asset exists.
    missing_assets: list[str] = []
    for fid, script in files.items():
        for ins in script["ops"]:
            op = ins["op"]
            if op == "b":
                fname = ins["arg"].replace("\\", "/").rsplit("/", 1)[-1]
                if not (ed_dir / fname).is_file():
                    missing_assets.append(f"{fname} (referenced by {fid}.end)")
            elif op == "m":
                fname = ins["arg"].replace("\\", "/").rsplit("/", 1)[-1]
                if not fname.lower().endswith((".mid", ".wav", ".mp3", ".ogg")):
                    missing_assets.append(f"{fname} (invalid @m path in {fid}.end)")
    for stem in ENDING_BACKGROUND_STEMS:
        if not (ed_dir / f"{stem}.jpg").is_file():
            missing_assets.append(f"{stem}.jpg")
    for name in ENDING_STAFF_ANMS:
        for suffix in (".anm", ".png", "_a.png"):
            if not (ed_dir / f"{name}{suffix}").is_file():
                missing_assets.append(f"{name}{suffix}")
    if missing_assets:
        raise SystemExit(
            "ending archive 紅魔郷ED.DAT is missing required ending asset(s): "
            + ", ".join(missing_assets)
        )
    return {"order": order, "files": files}


def make_ending_tga(src: Path, dst: Path) -> tuple[int, int, int, int]:
    """Convert a 640x480/640x780 ending JPEG to an uncompressed RGBA TGA.

    The image is placed unchanged at the top-left of the next power-of-two
    canvas (black fill); the pack records both the padded texture size and
    the original 640x480/780 source size so the runtime crops/copies exactly
    like AnmManager::CopySurfaceToBackBuffer.
    """
    im = Image.open(src).convert("RGBA")
    w, h = im.size
    pw, ph = next_pow2(w), next_pow2(h)
    canvas = Image.new("RGBA", (pw, ph), (0, 0, 0, 255))
    canvas.paste(im, (0, 0))
    dst.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(dst, compression=None)
    return pw, ph, w, h


def ensure_source_wav(source_dir: Path, zip_path: Path | None, game_dir: Path | None,
                      wav_name: str) -> Path:
    dst = source_dir / "bgm" / wav_name
    if dst.is_file():
        return dst
    dst.parent.mkdir(parents=True, exist_ok=True)
    if zip_path is not None and zip_path.is_file():
        with zipfile.ZipFile(zip_path) as z:
            for info in z.infolist():
                if "/thcrap/" in info.filename:
                    continue
                if info.filename.endswith("/bgm/" + wav_name):
                    with z.open(info) as src, dst.open("wb") as out:
                        shutil.copyfileobj(src, out)
                    return dst
    if game_dir is not None and (game_dir / "bgm" / wav_name).is_file():
        shutil.copy2(game_dir / "bgm" / wav_name, dst)
        return dst
    raise SystemExit(
        f"source game copy is missing bgm/{wav_name} required by the ending music"
    )


def parse_stage_ids(text: str) -> list[int]:
    text = (text or "1,2,3,4,5,6,7").strip().lower()
    if text == "all":
        return [1, 2, 3, 4, 5, 6, 7]
    out = []
    for part in text.split(","):
        part = part.strip()
        if not part:
            continue
        try:
            n = int(part)
        except ValueError:
            raise SystemExit(f"bad stage id: {part!r}")
        if n < 1 or n > 7:
            raise SystemExit(f"stage id out of range 1..7: {n}")
        if n not in out:
            out.append(n)
    if not out:
        raise SystemExit("--stages needs at least one stage id")
    return sorted(out)

# SoundPlayer.cpp: SoundIdx -> (g_SFXList buffer name, volume multiplier in 1/2000 dB units).
# 32 logical sound slots share 26 WAV files (some with different volume).
SFX_FILES = {
    "plst00": "plst00.wav", "enep00": "enep00.wav", "pldead00": "pldead00.wav",
    "power0": "power0.wav", "power1": "power1.wav", "tan00": "tan00.wav",
    "tan01": "tan01.wav", "tan02": "tan02.wav", "ok00": "ok00.wav",
    "cancel00": "cancel00.wav", "select00": "select00.wav", "gun00": "gun00.wav",
    "cat00": "cat00.wav", "lazer00": "lazer00.wav", "lazer01": "lazer01.wav",
    "enep01": "enep01.wav", "nep00": "nep00.wav", "damage00": "damage00.wav",
    "item00": "item00.wav", "kira00": "kira00.wav", "kira01": "kira01.wav",
    "kira02": "kira02.wav", "extend": "extend.wav", "timeout": "timeout.wav",
    "graze": "graze.wav", "powerup": "powerup.wav",
}
SFX_SLOTS = [
    (0, "plst00", -1500), (0, "plst00", -2000), (1, "enep00", -1200), (1, "enep00", -1400),
    (2, "pldead00", -1000), (3, "power0", -500), (4, "power1", -500), (5, "tan00", -1700),
    (6, "tan01", -1700), (7, "tan02", -1700), (8, "ok00", -1000), (9, "cancel00", -1000),
    (10, "select00", -1900), (11, "gun00", -1200), (12, "cat00", -900), (5, "tan00", -1500),
    (13, "lazer00", -900), (14, "lazer01", -900), (15, "enep01", -600), (16, "nep00", -400),
    (17, "damage00", -1100), (18, "item00", -900), (5, "tan00", -1800), (6, "tan01", -1800),
    (7, "tan02", -1800), (19, "kira00", -300), (20, "kira01", -600), (21, "kira02", -800),
    (22, "extend", -100), (23, "timeout", -500), (24, "graze", -1000), (25, "powerup", -1000),
]
SFX_LIST = ["plst00", "enep00", "pldead00", "power0", "power1", "tan00", "tan01", "tan02",
            "ok00", "cancel00", "select00", "gun00", "cat00", "lazer00", "lazer01", "enep01",
            "nep00", "damage00", "item00", "kira00", "kira01", "kira02", "extend", "timeout",
            "graze", "powerup"]

# id -> (archive key, colour PNG, alpha-mask PNG or None, human caption).
# EoSD keeps transparency in a separate greyscale *_a sheet; the importer
# combines colour and mask into one RGBA TGA so WoW can alpha-blend it directly.
SHARED_SHEETS = [
    ("player", "CM", "player00.png", "player00_a.png", "Reimu sprites"),
    ("player_marisa", "CM", "player01.png", "player01_a.png", "Marisa sprites"),
    ("bullets", "CM", "etama3.png", "etama3_a.png", "Bullets & items"),
    ("bullet_fx", "CM", "etama4.png", "etama4_a.png", "Large effect orbs"),
    ("face_chara_a", "CM", "face00a.png", "face00a_a.png", "Reimu dialogue portrait A"),
    ("face_chara_b", "CM", "face00b.png", "face00b_a.png", "Reimu dialogue portrait B"),
    ("face_chara_c", "CM", "face00c.png", "face00c_a.png", "Reimu dialogue portrait C"),
    ("face_chara_m_a", "CM", "face01a.png", "face01a_a.png", "Marisa dialogue portrait A"),
    ("face_chara_m_b", "CM", "face01b.png", "face01b_a.png", "Marisa dialogue portrait B"),
    ("face_chara_m_c", "CM", "face01c.png", "face01c_a.png", "Marisa dialogue portrait C"),
    ("front", "CM", "front.png", "front_a.png", "UI front sprites (bomb/spellcard name bars)"),
]

# Face ANM sheets loaded at ANM_OFFSET_FACE_STAGE_A/B/C for each stage
# (Gui.cpp AddedCallback switch).
STAGE_FACE_FILES = {
    1: [("a", "face03a"), ("b", "face03b")],
    2: [("a", "face05a")],
    3: [("a", "face06a"), ("b", "face06b")],
    4: [("a", "face08a"), ("b", "face08b")],
    5: [("a", "face09a"), ("b", "face09b")],
    6: [("a", "face09b"), ("b", "face10a"), ("c", "face10b")],
    7: [("a", "face08a"), ("b", "face12a"), ("c", "face12b")],
}

# EffectManager::AddedCallback picks the effect ANM per stage; its sprite/script
# are also used for the spellcard declaration cloud background.
STAGE_EFFECT_ANM = {1: "eff01", 2: "eff02", 3: "eff03", 4: "eff04", 5: "eff05", 6: "eff05", 7: "eff04"}

# GuiImpl::MsgRead reloads these extra assets on Stage 7 for msg 0 / 10:
# ANM_OFFSET_FACE_STAGE_A <- face12c, ANM_OFFSET_EFFECTS <- eff07.
# Entry: (anm id, archive source stem, sheet id, caption).
STAGE_MSG_RELOAD_FILES = {
    7: [
        ("face_stage_alt_a", "face12c", "face_stage_alt_a", "Stage 7 Flandre portrait (msg 0/10 reload)"),
        ("effects_alt", "eff07", "fx_cloud_alt", "Stage 7 Extra cloud effect (msg 0/10 reload)"),
    ],
}

# Bundled CJK fonts to try when rasterising dialogue/spellcard text. The
# importer only writes the rendered bitmap into the private pack; no font file
# is copied into the addon.
FONT_CANDIDATES = [
    "/tmp/fptouhou/th06-run/msgothic.ttc",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc",
    "/usr/share/fonts/truetype/msgothic.ttc",
    "msgothic.ttc",
]


# --------------------------------------------------------------------------- thtk
def find_tool(thtk: Path | None, name: str) -> Path:
    candidates = []
    if thtk:
        candidates += [thtk / name / name, thtk / name, thtk / "bin" / name, thtk / f"{name}.exe"]
    found = shutil.which(name)
    if found:
        candidates.append(Path(found))
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    raise SystemExit(
        f"required thtk tool '{name}' was not found. Build thtk and pass --thtk <build-dir>."
    )


def run_tool(cmd: list[str], cwd: Path | None = None, binary: bool = False):
    proc = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", "replace")
        raise SystemExit(f"command failed ({proc.returncode}): {' '.join(cmd)}\n{err}")
    return proc.stdout if binary else proc.stdout.decode("utf-8", "replace")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


# --------------------------------------------------------------------------- source
def extract_source(zip_path: Path | None, folder: Path | None, work: Path,
                   wav_names: list[str] | None = None) -> tuple[Path, str]:
    """Returns (directory with the executable and DAT archives, exe sha256)."""
    if wav_names is None:
        wav_names = sorted({w for n in (1, 2) for w in stage_audio_wavs(n)})
    if zip_path:
        with zipfile.ZipFile(zip_path) as z:
            members = {}
            for info in z.infolist():
                if info.is_dir() or "/thcrap/" in info.filename:
                    continue
                base = info.filename.rsplit("/", 1)[-1]
                if base == EXE_NAME or base in DAT_NAMES:
                    members[base] = info
            missing = [n for n in [EXE_NAME] + DAT_NAMES if n not in members]
            if missing:
                raise SystemExit(f"source zip is missing: {', '.join(missing)}")
            dest = work / "source"
            dest.mkdir(parents=True, exist_ok=True)
            (dest / "bgm").mkdir(exist_ok=True)
            for base, info in members.items():
                with z.open(info) as src, (dest / base).open("wb") as dst:
                    shutil.copyfileobj(src, dst)
            zip_names = {info.filename: info for info in z.infolist() if "/thcrap/" not in info.filename}
            for wav_name in wav_names:
                wav_info = None
                for fname, info in zip_names.items():
                    if fname.endswith("/bgm/" + wav_name):
                        wav_info = info
                        break
                if wav_info is None:
                    raise SystemExit(f"source zip is missing bgm/{wav_name}")
                with z.open(wav_info) as src, (dest / "bgm" / wav_name).open("wb") as dst:
                    shutil.copyfileobj(src, dst)
            exe = dest / EXE_NAME
            return dest, sha256_file(exe)
    if folder:
        missing = [n for n in [EXE_NAME] + DAT_NAMES if not (folder / n).is_file()]
        if missing:
            raise SystemExit(f"source folder is missing: {', '.join(missing)}")
        dest = work / "source"
        dest.mkdir(parents=True, exist_ok=True)
        (dest / "bgm").mkdir(exist_ok=True)
        for name in [EXE_NAME] + DAT_NAMES:
            shutil.copy2(folder / name, dest / name)
        for wav_name in wav_names:
            src = folder / "bgm" / wav_name
            if not src.is_file():
                raise SystemExit(f"source folder is missing bgm/{wav_name}")
            shutil.copy2(src, dest / "bgm" / wav_name)
        return dest, sha256_file(dest / EXE_NAME)
    raise SystemExit("pass --zip or --game-dir")


# --------------------------------------------------------------------------- ECL
def parse_ecl(path: Path) -> dict:
    data = path.read_bytes()
    if len(data) < 16:
        raise ValueError("ECL file too short")
    sub_count, main_offset = struct.unpack_from("<II", data, 0)
    sub_offsets = struct.unpack_from(f"<{sub_count}I", data, 16)
    subs = []
    total_instructions = 0
    opcode_counts: dict[str, int] = {}

    for sub_index, offset in enumerate(sub_offsets):
        p = offset
        instructions = []
        guard = 0
        while True:
            guard += 1
            if guard > 100000 or p + 12 > len(data):
                raise ValueError(f"sub {sub_index}: unterminated or out-of-bounds instruction stream")
            frame, op, size, rank_mask, param_mask = struct.unpack_from("<IHHHH", data, p)
            if frame == 0xFFFFFFFF and op == 0xFFFF:
                break
            if size < 12 or p + size > len(data):
                raise ValueError(f"sub {sub_index}: bad instruction size {size} at {p}")
            params = data[p + 12:p + size]
            if len(params) % 4 != 0:
                # Keep raw bytes safe if an odd-sized instruction ever appears.
                params = params + b"\0" * (4 - len(params) % 4)
            words = list(struct.unpack(f"<{len(params) // 4}I", params))
            instructions.append(
                {
                    "frame": frame,
                    "op": op,
                    "rank": rank_mask >> 8,  # difficulty bitmask: 1=E, 2=N, 4=H, 8=L, 16=Extra; 255=all
                    "offset": p,  # absolute byte offset in the ECL file, for call/jump targets
                    "size": size,
                    "args": words,
                }
            )
            opcode_counts[str(op)] = opcode_counts.get(str(op), 0) + 1
            total_instructions += 1
            p += size
        subs.append(instructions)

    # The timeline runs to the last entry; a 4-byte 0xFFFFFFFF marker (or EOF)
    # follows it. Entries themselves have non-decreasing 16-bit times.
    timeline = []
    p = main_offset
    guard = 0
    last_time = -1
    while p + 8 <= len(data):
        guard += 1
        if guard > 100000:
            raise ValueError("timeline is implausibly long")
        time, arg, op, size = struct.unpack_from("<hhHH", data, p)
        if time < 0 or op == 0xFFFF or size < 8:
            break
        if size % 4 != 0 or p + size > len(data):
            raise ValueError(f"bad timeline entry size {size} at {p}")
        if time < last_time:
            raise ValueError(f"timeline time went backwards at {p}: {time} < {last_time}")
        last_time = time
        words = list(struct.unpack_from(f"<{(size - 8) // 4}I", data, p + 8))
        timeline.append({"time": time, "arg": arg, "op": op, "args": words})
        p += size

    return {
        "subCount": sub_count,
        "timelineCount": len(timeline),
        "instructionCount": total_instructions,
        "distinctOpcodes": len(opcode_counts),
        "opcodeCounts": opcode_counts,
        "subs": subs,
        "timeline": timeline,
    }


# --------------------------------------------------------------------------- STD / MSG / ANM
def read_cstr(raw: bytes) -> str:
    raw = raw.split(b"\0", 1)[0]
    try:
        return raw.decode("cp932")
    except UnicodeDecodeError:
        return raw.decode("utf-8", "replace")


def parse_std(path: Path) -> dict:
    d = path.read_bytes()
    nb_objects, nb_faces, faces_offset, script_offset, _ = struct.unpack_from("<HHIII", d, 0)
    # Header: stage name + four song names, then four song paths (128 bytes each),
    # followed by a u32 object-offset table (RawStageHeader is 1168 bytes).
    fields = [read_cstr(d[16 + i * 128:16 + (i + 1) * 128]) for i in range(9)]
    obj_offsets = struct.unpack_from(f"<{nb_objects}I", d, 1168)
    objects = []
    total_quads = 0
    for o in obj_offsets:
        oid, zlevel, flags = struct.unpack_from("<hbB", d, o)
        px, py, pz, sx, sy, sz = struct.unpack_from("<6f", d, o + 4)
        quads = []
        p = o + 28
        while True:
            qt, qsize, qanm, qvm = struct.unpack_from("<4h", d, p)
            if qt < 0 or qsize <= 0:
                break
            qx, qy, qz, qw, qh = struct.unpack_from("<5f", d, p + 8)
            quads.append({
                "type": qt, "anmScript": qanm,
                "pos": [round(qx, 4), round(qy, 4), round(qz, 4)],
                "size": [round(qw, 4), round(qh, 4)],
            })
            total_quads += 1
            p += qsize
        objects.append({
            "id": oid, "zLevel": zlevel, "flags": flags,
            "pos": [round(px, 4), round(py, 4), round(pz, 4)],
            "size": [round(sx, 4), round(sy, 4), round(sz, 4)],
            "quads": quads,
        })
    instances = []
    p = faces_offset
    while p + 16 <= script_offset:
        iid, _unk = struct.unpack_from("<2h", d, p)
        if iid < 0:
            break
        ix, iy, iz = struct.unpack_from("<3f", d, p + 4)
        instances.append({"id": iid, "pos": [round(ix, 3), round(iy, 3), round(iz, 3)]})
        p += 16
    script = []
    p = script_offset
    while p + 20 <= len(d):
        frame, op, size = struct.unpack_from("<ihh", d, p)
        if op < 0 or op > 5:
            break
        words = struct.unpack_from("<3I", d, p + 8)
        if op in (0, 2):
            args = [struct.unpack("<f", struct.pack("<I", w))[0] for w in words]
        elif op == 1:
            args = [words[0],
                    struct.unpack("<f", struct.pack("<I", words[1]))[0],
                    struct.unpack("<f", struct.pack("<I", words[2]))[0]]
        else:
            args = [words[0], words[1], words[2]]
        script.append({"frame": frame, "op": op, "args": args})
        p += 20
        if frame == -1 and op == 0:
            # The final -1 camera key is the stage end position; the record after
            # it is the 0xFFFFFFFF sentinel.
            break
    return {
        "objects": nb_objects,
        "faces": nb_faces,
        "facesOffset": faces_offset,
        "scriptOffset": script_offset,
        "stageName": fields[0],
        "songNames": [fields[1], fields[2]],
        "songPaths": [fields[5], fields[6]],
        "objectList": objects,
        "instances": instances,
        "script": script,
        "quadCount": total_quads,
    }


MSG_OP_TEXT_DIALOGUE = 3
MSG_OP_TEXT_INTRO = 8


def parse_msg(thmsg: Path | None, path: Path, work: Path | None = None) -> dict:
    """Decode the TH06 msg*.dat instruction streams directly.

    Header: i32 entry count followed by that many i32 file offsets. Each entry
    is a sequence of 4-byte headers (u16 time, u8 opcode, u8 arg size) plus
    arg-size bytes of arguments, terminated by opcode 0 (MSGDELETE).
    """
    data = path.read_bytes()
    if len(data) < 4:
        raise ValueError(f"{path.name}: truncated msg file")
    num = struct.unpack_from("<i", data, 0)[0]
    if num < 0 or num > 4096 or 4 + num * 4 > len(data):
        raise ValueError(f"{path.name}: bad msg entry count {num}")
    offsets = struct.unpack_from(f"<{num}i", data, 4)
    unique_offsets = []
    seen_offsets = set()
    for off in offsets:
        if off not in seen_offsets:
            seen_offsets.add(off)
            unique_offsets.append(off)
    lines = []
    scripts = {}
    for idx, off in enumerate(offsets):
        if off < 0 or off >= len(data):
            raise ValueError(f"{path.name}: entry {idx} offset {off} out of range")
        p = off
        ops = []
        guard = 0
        while p + 4 <= len(data):
            guard += 1
            if guard > 10000:
                raise ValueError(f"{path.name}: entry {idx} did not terminate")
            time, op, arg_size = struct.unpack_from("<HBB", data, p)
            if p + 4 + arg_size > len(data):
                raise ValueError(f"{path.name}: entry {idx} truncated args at {p}")
            raw_args = data[p + 4:p + 4 + arg_size]
            entry = {"t": time, "o": op, "a": []}
            if op in (1, 2) and len(raw_args) >= 4:
                a, b = struct.unpack_from("<hh", raw_args, 0)
                entry["a"] = [a, b]
            elif op in (MSG_OP_TEXT_DIALOGUE, MSG_OP_TEXT_INTRO) and len(raw_args) >= 4:
                color, line = struct.unpack_from("<hh", raw_args, 0)
                text = read_cstr(raw_args[4:])
                entry["a"] = [color, line]
                entry["text"] = text
            elif op in (4, 7, 13) and len(raw_args) >= 4:
                entry["a"] = [struct.unpack_from("<i", raw_args, 0)[0]]
            elif op == 5 and len(raw_args) >= 3:
                unk1 = struct.unpack_from("<h", raw_args, 0)[0]
                entry["a"] = [unk1, raw_args[2]]
            ops.append(entry)
            p += 4 + arg_size
            if op == 0:
                break
        scripts[idx] = ops
    # The legacy `lines` list contains each unique dialogue script's TEXTDIALOGUE
    # lines in file order (the thmsg dump de-duplicated identical offsets).
    for off in unique_offsets:
        for idx, o in enumerate(offsets):
            if o == off:
                for ins in scripts[idx]:
                    if ins["o"] == MSG_OP_TEXT_DIALOGUE and ins.get("text"):
                        text = ins["text"].strip()
                        if text:
                            lines.append(text)
                break
    return {
        "entries": len(unique_offsets),
        "entryCount": num,
        "lineCount": len(lines),
        "lines": lines,
        "scripts": scripts,
    }


FONT_FALLBACK_NAME = "Unknown"


def find_font(explicit: str | None) -> Path:
    candidates = []
    if explicit:
        candidates.append(Path(explicit))
    for c in FONT_CANDIDATES:
        candidates.append(Path(c))
    for path in candidates:
        if path.is_file():
            return path
    raise SystemExit(
        "no CJK font found to render dialogue/spellcard text. "
        "Pass --font /path/to/msgothic.ttc (or a Noto Sans CJK/WenQuanYi font)."
    )


# Slightly brighter than the raw source colours for readability against the
# dark playfield/dialogue box; black stroke/shadow keeps outlines crisp.
TEXT_COLORS = {
    "dialogue0": (255, 252, 236),   # warm white (source COLOR_GUI_1)
    "dialogue1": (210, 236, 255),   # light cyan-blue (source COLOR_GUI_2)
    "spell": (255, 248, 225),       # warm spellcard name (source 0xfff0f0)
    "bomb": (240, 246, 255),        # barely blue bomb name (source COLOR_BARELY_BLUE)
}


def extract_bomb_names(exe_path: Path) -> list[str]:
    """Extract the four player bomb-name strings from the verified 1.02h exe.

    BombData.cpp references hard-coded Shift-JIS strings (ReimuA, ReimuB,
    MarisaA, MarisaB) embedded in the executable's read-only data near the
    face-animation constants. We scan for CP932 ``??「...」`` runs instead of
    copying the text into this repo; the verified hash makes the layout stable.
    """
    data = exe_path.read_bytes()
    names: list[str] = []
    pos = 0
    while True:
        idx = data.find(b"\x81\x75", pos)  # Shift-JIS opening corner bracket
        if idx < 0:
            break
        pos = idx + 2
        start = idx - 4  # two double-byte prefix characters (e.g. 霊符)
        if start < 0:
            continue
        end = data.find(b"\x81\x76", idx + 2)  # closing corner bracket
        if end < 0:
            continue
        raw = data[start:end + 2]
        if len(raw) > 60:
            continue
        try:
            text = raw.decode("cp932")
        except UnicodeDecodeError:
            continue
        if any(ord(c) < 0x20 for c in text):
            continue
        if "「" not in text or not text.endswith("」"):
            continue
        if text not in names:
            names.append(text)
    if len(names) != 4:
        raise SystemExit(
            "could not locate the four player bomb names in the executable "
            f"(found {len(names)}); expected the unmodified Japanese 1.02h release."
        )
    return names


def build_text_atlas(font_path: Path, items: list[dict], dst: Path) -> tuple[dict, dict]:
    """Rasterise text lines with a drop shadow into paginated RGBA atlases.

    items: [{ "text": str, "color": "dialogue0"|"dialogue1"|"spell" }]
    Returns (cells, meta). Each cell has a 1-based "page"; pages are written
    next to dst as text.tga, text2.tga, ... (each at most 1024x1024).
    Glyphs are rendered at native 17px (no downscale) with a thin 1px black
    drop shadow and a bright fill so they stay legible on the dark dialogue
    box; the original game draws a 30px GDI glyph into a 256x16 sprite, which
    ends up around this size.
    """
    font = ImageFont.truetype(str(font_path), 17)
    cell_h = 18
    rendered = []
    for item in items:
        text = item.get("text") or ""
        rgb = TEXT_COLORS.get(item.get("color") or "dialogue0", TEXT_COLORS["dialogue0"])
        if not text:
            rendered.append(Image.new("RGBA", (4, cell_h), (0, 0, 0, 0)))
            continue
        try:
            length = font.getlength(text)
        except AttributeError:
            length = font.getsize(text)[0]
        max_w = int(item.get("maxWidth") or 256)
        width = max(4, min(max_w, int(math.ceil(length)) + 2))
        im = Image.new("RGBA", (width, cell_h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(im)
        try:
            draw.text((1, 2), text, font=font, fill=(0, 0, 0, 230), anchor="la")
            draw.text((0, 0), text, font=font, fill=rgb + (255,), anchor="la")
        except (ValueError, TypeError):
            draw.text((1, 2), text, font=font, fill=(0, 0, 0, 230))
            draw.text((0, 0), text, font=font, fill=rgb + (255,))
        rendered.append(im)

    atlas_w, max_h = 1024, 1024
    min_h, row_h = 512, 20
    x, y = 2, 2
    page = 1
    page_heights = [min_h]
    placements = []
    for im in rendered:
        w = im.size[0]
        if x + w + 2 > atlas_w:
            x = 2
            y += row_h
        if y + row_h > max_h:
            page += 1
            page_heights.append(min_h)
            x, y = 2, 2
        atlas_h = page_heights[page - 1]
        while y + row_h > atlas_h:
            atlas_h *= 2
        page_heights[page - 1] = atlas_h
        placements.append((page, x, y, w))
        x += w + 2

    atlases = [Image.new("RGBA", (atlas_w, h), (0, 0, 0, 0)) for h in page_heights]
    cells = {}
    for i, (im, (pg, px, py, w)) in enumerate(zip(rendered, placements), start=1):
        atlases[pg - 1].paste(im, (px, py))
        cells[i] = {"x": px, "y": py, "w": w, "h": cell_h, "page": pg}
    dst.parent.mkdir(parents=True, exist_ok=True)
    pages = []
    for idx, atlas in enumerate(atlases, start=1):
        path = dst if idx == 1 else dst.with_name(f"text{idx}.tga")
        atlas.save(path, compression=None)
        pages.append({"page": idx, "width": atlas_w, "height": page_heights[idx - 1],
                      "file": path.name})
    meta = {
        "width": atlas_w,
        "height": page_heights[0],
        "font": font_path.name,
        "cells": len(cells),
        "pages": pages,
    }
    return cells, meta


# ANM script opcodes 0..31 (TH06 v0) -> arg types (from thtk formats_v0).
# All arguments are 32-bit little-endian words; f = float, I = unsigned int,
# o = jump byte offset, s = signed int (interrupt label may be -1).
ANM_FMT = {
    0: "", 1: "I", 2: "ff", 3: "I", 4: "I", 5: "o", 6: "", 7: "", 8: "",
    9: "fff", 10: "fff", 11: "ff", 12: "II", 13: "", 14: "", 15: "",
    16: "II", 17: "fff", 18: "fffI", 19: "fffI", 20: "fffI", 21: "",
    22: "s", 23: "", 24: "", 25: "I", 26: "I", 27: "f", 28: "f", 29: "I",
    30: "ffI", 31: "I",
}


def _f32_word(w: int) -> float:
    return struct.unpack("<f", struct.pack("<I", w))[0]


def parse_anm_full(path: Path) -> dict:
    d = path.read_bytes()
    header = struct.unpack_from("<11I", d, 0)
    num_sprites, num_scripts, _rt, width, height, fmt, colorkey, name_off, _x, alpha_off, version = header
    if version != 0:
        raise ValueError(f"{path.name}: expected TH06 ANM version 0, got {version}")
    sprite_offsets = struct.unpack_from(f"<{num_sprites}I", d, 64)
    sprites = {}
    for off in sprite_offsets:
        sid, sx, sy, sw, sh = struct.unpack_from("<I4f", d, off)
        sprites[sid] = {"x": sx, "y": sy, "w": sw, "h": sh}
    script_table = []
    for i in range(num_scripts):
        sid, off = struct.unpack_from("<II", d, 64 + 4 * num_sprites + 8 * i)
        script_table.append((sid, off))
    script_bounds = sorted(set(off for _, off in script_table) | {len(d)})
    scripts = {}
    for sid, off in script_table:
        start = off
        p = start
        raw = []
        next_bound = next((b for b in script_bounds if b > start), len(d))
        while p + 4 <= min(next_bound, len(d)):
            time, op, length = struct.unpack_from("<hBB", d, p)
            if time == 0 and op == 0 and length == 0:
                break
            if op not in ANM_FMT:
                raise ValueError(f"{path.name} script {sid}: unknown opcode {op} at {p}")
            if p + 4 + length > len(d):
                raise ValueError(f"{path.name} script {sid}: truncated instruction at {p}")
            fmt_spec = ANM_FMT[op]
            if length != 4 * len(fmt_spec):
                # Some scripts carry a wider int16 argument; keep the raw words.
                pass
            nwords = length // 4
            words = struct.unpack_from(f"<{nwords}I", d, p + 4) if nwords else ()
            args = []
            for i, ch in enumerate(fmt_spec):
                if i >= len(words):
                    break
                w = words[i]
                if ch == "f":
                    args.append(_f32_word(w))
                elif ch == "s":
                    args.append(w - 0x100000000 if w >= 0x80000000 else w)
                else:
                    args.append(w)
            raw.append({"t": time, "o": op, "a": args, "off": p - start})
            p += 4 + length
        off_to_index = {ins["off"]: idx + 1 for idx, ins in enumerate(raw)}
        for ins in raw:
            if ins["o"] == 5 and ins["a"]:
                target_off = ins["a"][0]
                if target_off not in off_to_index:
                    raise ValueError(f"{path.name} script {sid}: jump target {target_off} not at an instruction")
                ins["a"][0] = off_to_index[target_off]
            del ins["off"]
        scripts[sid] = raw
    name = read_cstr(d[name_off:]) if name_off else ""
    alpha_name = read_cstr(d[alpha_off:]) if alpha_off else ""
    return {
        "width": width,
        "height": height,
        "format": fmt,
        "colorKey": colorkey,
        "name": name,
        "alphaName": alpha_name,
        "sprites": sprites,
        "scripts": scripts,
    }


def parse_anm(path: Path) -> dict:
    full = parse_anm_full(path)
    return {
        "entries": 1,
        "sprites": len(full["sprites"]),
        "scripts": len(full["scripts"]),
    }


# --------------------------------------------------------------------------- Lua emission
LUA_KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
    "if", "in", "local", "nil", "not", "or", "repeat", "return", "then", "true",
    "until", "while",
}


def lua_key(key) -> str:
    if isinstance(key, int):
        return "[" + str(key) + "]"
    key = str(key)
    if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key) and key not in LUA_KEYWORDS:
        return key
    return "[" + json.dumps(key, ensure_ascii=False) + "]"


def lua_value(value, indent: int = 0) -> str:
    pad = "  " * indent
    inner = "  " * (indent + 1)
    if value is None:
        return "nil"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        return repr(value)
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, list):
        if not value:
            return "{}"
        if all(isinstance(x, (int, float)) and not isinstance(x, bool) for x in value):
            return "{ " + ", ".join(lua_value(x) for x in value) + " }"
        parts = ["{"]
        for item in value:
            parts.append(f"{inner}{lua_value(item, indent + 1)},")
        parts.append(f"{pad}}}")
        return "\n".join(parts)
    if isinstance(value, dict):
        if not value:
            return "{}"
        parts = ["{"]
        for key, item in value.items():
            parts.append(f"{inner}{lua_key(key)} = {lua_value(item, indent + 1)},")
        parts.append(f"{pad}}}")
        return "\n".join(parts)
    raise TypeError(f"cannot encode {type(value).__name__}")


def next_pow2(n: int) -> int:
    p = 1
    while p < n:
        p *= 2
    return p


def make_tga(src: Path, mask: Path | None, dst: Path, pad: bool = True) -> tuple[int, int]:
    colour = Image.open(src).convert("RGB")
    w, h = colour.size
    if mask is not None:
        alpha = Image.open(mask).convert("L")
        if alpha.size != colour.size:
            raise ValueError(f"{mask.name}: mask size {alpha.size} does not match sheet {colour.size}")
    else:
        alpha = Image.new("L", colour.size, 255)
    r, g, b = colour.split()
    im = Image.merge("RGBA", (r, g, b, alpha))
    pw, ph = next_pow2(w), next_pow2(h)
    if (pw, ph) != (w, h):
        if not pad:
            raise ValueError(f"{src.name}: non-power-of-two sheet {w}x{h}")
        canvas = Image.new("RGBA", (pw, ph), (0, 0, 0, 0))
        canvas.paste(im, (0, 0))
        im = canvas
    dst.parent.mkdir(parents=True, exist_ok=True)
    im.save(dst, compression=None)
    return im.size


# --------------------------------------------------------------------------- main build
def optional_mask(extracted: dict, archive_key: str, png_name: str) -> str | None:
    # Prefer the alpha mask referenced by the ANM header: some face ANMs share
    # another sheet's mask (e.g. face12b.anm -> face12a_a.png and face10b.anm
    # -> face10a_a.png) and have no <stem>_a.png of their own. Falling back to
    # opaque alpha would draw those portraits as solid rectangles.
    base_dir = extracted[archive_key]
    stem = png_name[:-4] if png_name.lower().endswith(".png") else png_name
    anm_path = base_dir / (stem + ".anm")
    if anm_path.is_file():
        data = anm_path.read_bytes()
        if len(data) >= 44:
            alpha_off = struct.unpack_from("<I", data, 36)[0]
            if 0 < alpha_off < len(data):
                alpha_name = read_cstr(data[alpha_off:]).replace("\\", "/").rsplit("/", 1)[-1]
                if alpha_name and (base_dir / alpha_name).is_file():
                    return alpha_name
    mask_name = stem + "_a.png"
    return mask_name if (base_dir / mask_name).is_file() else None


def load_anm_spec(extracted: dict, archive_key: str, filename: str, sheet_id: str,
                  anm_summary: dict, anm_full: dict) -> None:
    src = extracted[archive_key] / filename
    if not src.is_file():
        raise SystemExit(f"missing expected ANM file: {filename} in {archive_key}")
    parsed = parse_anm_full(src)
    parsed["sheet"] = sheet_id
    parsed["source"] = filename
    anm_id = None
    # key is supplied by the caller through the filename mapping; see below
    return parsed


def add_anm(extracted: dict, archive_key: str, filename: str, anm_id: str, sheet_id: str,
            anm_summary: dict, anm_full: dict) -> None:
    src = extracted[archive_key] / filename
    if not src.is_file():
        raise SystemExit(f"missing expected ANM file: {filename} in {archive_key}")
    parsed = parse_anm_full(src)
    parsed["sheet"] = sheet_id
    parsed["source"] = filename
    anm_summary[anm_id] = {
        "entries": 1,
        "sprites": len(parsed["sprites"]),
        "scripts": len(parsed["scripts"]),
    }
    anm_full[anm_id] = parsed


def convert_wav_to_ogg(ffmpeg: str, src_wav: Path, dst_ogg: Path, extra_af: str | None = None) -> None:
    ff_args = ["-y", "-loglevel", "error", "-i", str(src_wav)]
    if extra_af:
        ff_args += ["-af", extra_af]
    ff_args += ["-map_metadata", "-1", "-c:a", "libvorbis", "-q:a", "4", str(dst_ogg)]
    try:
        run_tool([ffmpeg] + ff_args)
    except SystemExit:
        ff_args[ff_args.index("libvorbis")] = "vorbis"
        ff_args[ff_args.index("-q:a") - 1:ff_args.index("-q:a")] = ["-strict", "-2"]
        run_tool([ffmpeg] + ff_args)


def build_pack(args) -> Path:
    easy_mode = bool(getattr(args, "easy_mode", False))
    thtk = Path(args.thtk).resolve() if args.thtk else None
    if easy_mode:
        # Easy-installer opt-in path only: thtk is optional and the pure-Python
        # DAT extractor supplied by install_data.py is used when thdat is absent.
        # The manual CLI path below is unchanged.
        thdat = None
        if thtk is not None:
            try:
                thdat = find_tool(thtk, "thdat")
            except SystemExit:
                thdat = None
        if thdat is None and getattr(args, "pure_dat_extractor", None) is None:
            raise SystemExit(
                "pure-python DAT decoder is required when thtk is unavailable"
            )
    else:
        thdat = find_tool(thtk, "thdat")
        thanm = find_tool(thtk, "thanm")
        thmsg = find_tool(thtk, "thmsg")
    out: Path = Path(args.out).resolve()
    stage_ids = parse_stage_ids(getattr(args, "stages", "1,2,3,4,5,6,7"))
    wav_names = sorted({w for n in stage_ids for w in stage_audio_wavs(n)})

    with tempfile.TemporaryDirectory(prefix="fpt-import-") as tmp_name:
        tmp = Path(tmp_name)
        source, exe_hash = extract_source(
            Path(args.zip).resolve() if args.zip else None,
            Path(args.game_dir).resolve() if args.game_dir else None,
            tmp, wav_names)
        if exe_hash != TARGET_SHA256:
            raise SystemExit(
                "unsupported executable version.\n"
                f"  expected SHA-256 {TARGET_SHA256}\n  got              {exe_hash}\n"
                "Target is the unmodified Japanese 1.02h release."
            )

        archives = {
            "CM": source / "紅魔郷CM.DAT",
            "ST": source / "紅魔郷ST.DAT",
            "IN": source / "紅魔郷IN.DAT",
            "ED": source / "紅魔郷ED.DAT",
        }
        extracted = {}
        for key, dat in archives.items():
            dest = tmp / f"extracted_{key}"
            dest.mkdir()
            if thdat is not None:
                run_tool([str(thdat), "-C", str(dest), "-x", "6", str(dat)])
            else:
                args.pure_dat_extractor(dat, dest)
            extracted[key] = dest
        st_dir = extracted["ST"]

        if out.exists():
            if not (out / "data.lua").exists() and any(out.iterdir()):
                raise SystemExit(f"refusing to overwrite non-pack directory: {out}")
            shutil.rmtree(out)
        (out / "tex").mkdir(parents=True)
        (out / "snd" / "sfx").mkdir(parents=True)

        # ---- shared ANM files (player, bullets, shared character faces, text)
        shared_anm, shared_anm_full = {}, {}
        shared_anm_specs = [
            ("player", "CM", "player00.anm", "player"),
            ("player_marisa", "CM", "player01.anm", "player_marisa"),
            ("bullets", "CM", "etama3.anm", "bullets"),
            ("bullet_fx", "CM", "etama4.anm", "bullet_fx"),
            ("text", "IN", "text.anm", "text"),
            ("face_chara_a", "CM", "face00a.anm", "face_chara_a"),
            ("face_chara_b", "CM", "face00b.anm", "face_chara_b"),
            ("face_chara_c", "CM", "face00c.anm", "face_chara_c"),
            ("face_chara_m_a", "CM", "face01a.anm", "face_chara_m_a"),
            ("face_chara_m_b", "CM", "face01b.anm", "face_chara_m_b"),
            ("face_chara_m_c", "CM", "face01c.anm", "face_chara_m_c"),
            ("front", "CM", "front.anm", "front"),
            ("staff01", "ED", "staff01.anm", "staff01"),
            ("staff02", "ED", "staff02.anm", "staff02"),
            ("staff03", "ED", "staff03.anm", "staff03"),
        ]
        for anm_id, archive_key, filename, sheet_id in shared_anm_specs:
            add_anm(extracted, archive_key, filename, anm_id, sheet_id, shared_anm, shared_anm_full)

        # ---- shared sprite sheets
        shared_sheets = {}
        for sheet_id, archive_key, filename, mask_filename, caption in SHARED_SHEETS:
            src = extracted[archive_key] / filename
            if not src.is_file():
                raise SystemExit(f"missing expected sprite sheet: {filename} in {archive_key}")
            mask = None
            if mask_filename is not None:
                mask = extracted[archive_key] / mask_filename
                if not mask.is_file():
                    raise SystemExit(f"missing expected alpha mask: {mask_filename} in {archive_key}")
            dst = out / "tex" / f"{sheet_id}.tga"
            w, h = make_tga(src, mask, dst)
            shared_sheets[sheet_id] = {
                "path": f"Interface\\AddOns\\{PACK_NAME}\\tex\\{sheet_id}.tga",
                "width": w, "height": h, "caption": caption,
                "source": filename, "mask": mask_filename,
            }

        # ---- text atlas cells are shared across all imported stages
        font_path = find_font(getattr(args, "font", None))
        text_items = []
        cell_by_key = {}

        def text_cell(text: str, color: str, max_width: int | None = None) -> int:
            key = (text, color, max_width)
            if key in cell_by_key:
                return cell_by_key[key]
            item = {"text": text, "color": color}
            if max_width is not None:
                item["maxWidth"] = max_width
            text_items.append(item)
            cid = len(text_items)
            cell_by_key[key] = cid
            return cid

        if not args.ffmpeg and not shutil.which("ffmpeg"):
            raise SystemExit("ffmpeg is required to convert the BGM WAV tracks to OGG. Install ffmpeg or pass --ffmpeg <path>.")
        ffmpeg = args.ffmpeg or shutil.which("ffmpeg")

        stages = {}
        for n in stage_ids:
            ecl = parse_ecl(st_dir / f"ecldata{n}.ecl")
            std = parse_std(st_dir / f"stage{n}.std")
            msg = parse_msg(None, st_dir / f"msg{n}.dat")

            for script_idx in sorted(msg["scripts"].keys()):
                for ins in msg["scripts"][script_idx]:
                    if ins["o"] in (MSG_OP_TEXT_DIALOGUE, MSG_OP_TEXT_INTRO):
                        color_idx = ins["a"][0] if ins.get("a") else 0
                        color = "dialogue1" if color_idx == 1 else "dialogue0"
                        ins["cell"] = text_cell(ins.get("text", ""), color)

            spellcard_names = []
            seen_spell = set()
            for sub_idx, sub in enumerate(ecl["subs"], start=1):
                for ins in sub:
                    if ins["op"] != 93:
                        continue
                    words = ins["args"]
                    packed = words[0] if words else 0
                    sprite = packed & 0xFFFF
                    sc_id = (packed >> 16) & 0xFFFF
                    raw = b"".join(struct.pack("<I", w & 0xFFFFFFFF) for w in words[1:])
                    raw = raw.split(b"\0", 1)[0]
                    name = raw.decode("cp932", "replace")
                    key = (sc_id, name)
                    if key in seen_spell:
                        continue
                    seen_spell.add(key)
                    cell = text_cell(name, "spell")
                    spellcard_names.append({
                        "sub": sub_idx, "id": sc_id, "sprite": sprite,
                        "name": name, "cell": cell,
                        "bytes": list(raw),
                    })

            # Stage-specific sheets + ANM files.
            sheet_specs = []
            enm_base = f"stg{n}enm"
            if (st_dir / f"{enm_base}.png").is_file():
                sheet_specs.append(("enemies", "ST", f"{enm_base}.png",
                                    optional_mask(extracted, "ST", f"{enm_base}.png"),
                                    f"Stage {n} enemies"))
            enm2_base = f"stg{n}enm2"
            if (st_dir / f"{enm2_base}.png").is_file():
                sheet_specs.append(("enemies2", "ST", f"{enm2_base}.png",
                                    optional_mask(extracted, "ST", f"{enm2_base}.png"),
                                    f"Stage {n} boss"))
            bg_base = f"stg{n}bg"
            if (st_dir / f"{bg_base}.png").is_file():
                sheet_specs.append(("bg_objects", "ST", f"{bg_base}.png",
                                    optional_mask(extracted, "ST", f"{bg_base}.png"),
                                    "Background objects"))
            eff_base = STAGE_EFFECT_ANM[n]
            sheet_specs.append(("fx_cloud", "ST", f"{eff_base}.png",
                                optional_mask(extracted, "ST", f"{eff_base}.png"),
                                "Cloud effect"))
            for letter, face_base in STAGE_FACE_FILES[n]:
                sheet_specs.append((f"face_stage_{letter}", "ST", f"{face_base}.png",
                                    optional_mask(extracted, "ST", f"{face_base}.png"),
                                    f"Stage {n} portrait {letter.upper()}"))
            for _anm_id, base, sheet_id, caption in STAGE_MSG_RELOAD_FILES.get(n, []):
                sheet_specs.append((sheet_id, "ST", f"{base}.png",
                                    optional_mask(extracted, "ST", f"{base}.png"), caption))

            sheets_own = {}
            for sheet_id, archive_key, filename, mask_filename, caption in sheet_specs:
                src = extracted[archive_key] / filename
                if not src.is_file():
                    raise SystemExit(f"missing expected sprite sheet: {filename} in {archive_key}")
                mask = extracted[archive_key] / mask_filename if mask_filename else None
                # Per-stage sheets share logical ids (enemies/fx_cloud/face_stage_a)
                # but must not overwrite each other's TGA on disk.
                tga_name = f"stage{n}_{sheet_id}.tga"
                dst = out / "tex" / tga_name
                w, h = make_tga(src, mask, dst)
                sheets_own[sheet_id] = {
                    "path": f"Interface\\AddOns\\{PACK_NAME}\\tex\\{tga_name}",
                    "width": w, "height": h, "caption": caption,
                    "source": filename, "mask": mask_filename,
                }

            anm_own, anm_full_own = {}, {}
            if (st_dir / f"{enm_base}.anm").is_file():
                add_anm(extracted, "ST", f"{enm_base}.anm", "enemies", "enemies", anm_own, anm_full_own)
            if (st_dir / f"{enm2_base}.anm").is_file():
                add_anm(extracted, "ST", f"{enm2_base}.anm", "enemies2", "enemies2", anm_own, anm_full_own)
            if (st_dir / f"{bg_base}.anm").is_file():
                add_anm(extracted, "ST", f"{bg_base}.anm", "bg_objects", "bg_objects", anm_own, anm_full_own)
            add_anm(extracted, "ST", f"{eff_base}.anm", "effects", "fx_cloud", anm_own, anm_full_own)
            for letter, face_base in STAGE_FACE_FILES[n]:
                if (st_dir / f"{face_base}.anm").is_file():
                    add_anm(extracted, "ST", f"{face_base}.anm", f"face_stage_{letter}",
                            f"face_stage_{letter}", anm_own, anm_full_own)
            for anm_id, base, sheet_id, _caption in STAGE_MSG_RELOAD_FILES.get(n, []):
                add_anm(extracted, "ST", f"{base}.anm", anm_id, sheet_id, anm_own, anm_full_own)
            # Keep ANM texture dimensions aligned with padded TGA sizes
            # (e.g. stage 4/7 eff04.png is 413x407 -> padded to 512x512).
            for anm_id, parsed in anm_full_own.items():
                sh = sheets_own.get(parsed.get("sheet"))
                if sh:
                    parsed["width"] = sh["width"]
                    parsed["height"] = sh["height"]

            # BGM tracks named by the stage std (songNames[i] / songPaths[i]).
            track_info = {}
            for i, (kind, ogg_name) in enumerate((("stage", f"stage{n}.ogg"), ("boss", f"boss{n}.ogg"))):
                wav_name = Path(str(std["songPaths"][i]).replace("\\", "/")).name
                wav_name = re.sub(r"\.mid$", ".wav", wav_name, flags=re.I)
                src_wav = source / "bgm" / wav_name
                if not src_wav.is_file():
                    raise SystemExit(f"missing expected BGM file: {wav_name}")
                dst_ogg = out / "snd" / ogg_name
                convert_wav_to_ogg(ffmpeg, src_wav, dst_ogg)
                track_info[kind] = {
                    "path": f"Interface\\AddOns\\{PACK_NAME}\\snd\\{ogg_name}",
                    "source": f"bgm/{wav_name}",
                    "caption": f"Stage {n} {'boss' if kind == 'boss' else 'theme'} ({std['songNames'][i]})",
                    "bytes": dst_ogg.stat().st_size,
                }

            timeline_ops: dict[str, int] = {}
            for entry in ecl["timeline"]:
                timeline_ops[str(entry["op"])] = timeline_ops.get(str(entry["op"]), 0) + 1

            stages[n] = {
                "id": n,
                "std": std,
                "ecl": ecl,
                "timelineOpCounts": timeline_ops,
                "dialogue": msg,
                "spellcardNames": spellcard_names,
                "anmOwn": anm_own,
                "anmFilesOwn": anm_full_own,
                "sheetsOwn": sheets_own,
                "audioStage": track_info["stage"],
                "audioBoss": track_info["boss"],
            }

        # ---- real endings from 紅魔郷ED.DAT (scripts, backgrounds, staff, BGM)
        endings_parsed = load_ending_scripts(extracted["ED"])

        # ---- optional thcrap language patch translations (jdiffs)
        tr_sources = load_translation_sources(
            Path(args.zip).resolve() if getattr(args, "zip", None) else None,
            Path(args.game_dir).resolve() if getattr(args, "game_dir", None) else None,
            Path(args.tr_dir).resolve() if getattr(args, "tr_dir", None) else None,
        )
        translations, translation_stats = parse_translations(tr_sources, stages, stage_ids, endings_parsed)
        if translations:
            print("  thcrap translations: " + ", ".join(sorted(translations.keys())))
        else:
            print("  thcrap translations: none found (pack builds without translations)")

        # ---- player bomb-name cells (source BombData.cpp ShowBombNamePortrait)
        # Order matches Combat shotKey 0..3 = ReimuA, ReimuB, MarisaA, MarisaB.
        # Source passes ANM_SCRIPT_FACE_BOMB_PORTRAIT (global sprite 0x4a1 =
        # face A sprite 1) for keys 0/3 and ANM_SCRIPT_FACE_ENEMY_SPELLCARD_
        # PORTRAIT (global sprite 0x4a3 = face B sprite 1) for keys 1/2.
        bomb_names = extract_bomb_names(source / EXE_NAME)
        bomb_meta = []
        for idx, name in enumerate(bomb_names):
            bomb_meta.append({
                "id": idx,
                "name": name,
                "cell": text_cell(name, "bomb"),
                "bytes": list(name.encode("cp932")),
                "face": "b" if idx in (1, 2) else "a",
                "sprite": 1,
            })

        # ---- ending text cells (Japanese lines rasterised with source @c colours)
        # Appended after the bomb-name cells so existing stage cell ids 1..571
        # and bomb cells 568..571 stay unchanged.
        ending_colors: dict = {}
        for fid in endings_parsed["order"]:
            script = endings_parsed["files"].get(fid)
            if not script:
                continue
            for ins in script["ops"]:
                if ins.get("op") != "text":
                    continue
                color_val = int(ins.get("color") or 0)
                hexv = color_val & 0xFFFFFF
                ckey = f"end_{hexv:06x}"
                if ckey not in TEXT_COLORS:
                    # GDI SetTextColor (TextHelper_RenderTextToTexture) takes a
                    # COLORREF 0x00BBGGRR; split channels in that order.
                    r = color_val & 0xFF
                    g = (color_val >> 8) & 0xFF
                    b = (color_val >> 16) & 0xFF
                    TEXT_COLORS[ckey] = (r, g, b)
                    ending_colors[str(color_val)] = {"r": r, "g": g, "b": b, "key": ckey}
                ins["colorKey"] = ckey
                ins["cells"] = [text_cell(chunk, ckey, 320) for chunk in ins["chunks"]]

        # ---- render the shared text atlas now that all stage lines are known
        text_cells, text_meta = build_text_atlas(font_path, text_items, out / "tex" / "text.tga")
        for pg in text_meta["pages"]:
            pg_id = "text" if pg["page"] == 1 else f"text{pg['page']}"
            shared_sheets[pg_id] = {
                "path": f"Interface\\AddOns\\{PACK_NAME}\\tex\\{pg['file']}",
                "width": pg["width"],
                "height": pg["height"],
                "caption": "Dialogue / spellcard text atlas" + ("" if pg["page"] == 1 else f" page {pg['page']}"),
                "source": f"msg*.dat + ecldata*.ecl ({font_path.name})",
                "mask": None,
            }

        # ---- shared SFX (26 OGG files / 32 SoundIdx slots)
        in_dir = extracted["IN"]
        sfx_gains = {}
        for _idx, (buffer_idx, _name, volume) in enumerate(SFX_SLOTS):
            sfx_name = SFX_LIST[buffer_idx]
            gain = math.pow(10.0, volume / 2000.0)
            if gain > sfx_gains.get(sfx_name, 0.0):
                sfx_gains[sfx_name] = gain
        sfx_info = {}
        for sfx_name in SFX_LIST:
            wav_name = SFX_FILES[sfx_name]
            src_wav = in_dir / wav_name
            if not src_wav.is_file():
                raise SystemExit(f"missing expected SFX file: {wav_name} in IN")
            dst_ogg = out / "snd" / "sfx" / f"{sfx_name}.ogg"
            gain = sfx_gains.get(sfx_name, 1.0)
            convert_wav_to_ogg(ffmpeg, src_wav, dst_ogg, f"volume={gain:.8f}")
            sfx_info[sfx_name] = {
                "path": f"Interface\\AddOns\\{PACK_NAME}\\snd\\sfx\\{sfx_name}.ogg",
                "source": f"wav/{wav_name}",
                "gain": round(gain, 6),
                "bytes": dst_ogg.stat().st_size,
            }
        sfx_slots = {}
        for idx, (buffer_idx, sfx_name, volume) in enumerate(SFX_SLOTS):
            info = sfx_info[SFX_LIST[buffer_idx]]
            sfx_slots[idx] = {
                "path": info["path"],
                "file": SFX_LIST[buffer_idx] + ".ogg",
                "volume": volume,
                "source": info["source"],
            }

        # ---- ending backgrounds / staff sheets / ending BGM
        ed_dir = extracted["ED"]
        ending_sheets: dict = {}
        ending_backgrounds: dict = {}
        for stem in ENDING_BACKGROUND_STEMS:
            src_jpg = ed_dir / f"{stem}.jpg"
            dst_tga = out / "tex" / f"ending_{stem}.tga"
            pw, ph, sw, sh = make_ending_tga(src_jpg, dst_tga)
            ending_sheets[stem] = {
                "path": f"Interface\\AddOns\\{PACK_NAME}\\tex\\ending_{stem}.tga",
                "width": pw, "height": ph, "srcW": sw, "srcH": sh,
                "caption": f"Ending background {stem}",
                "source": f"ED/{stem}.jpg", "kind": "background",
            }
            ending_backgrounds[f"data/end/{stem}.jpg"] = stem
        for name in ENDING_STAFF_ANMS:
            src_png = ed_dir / f"{name}.png"
            mask_png = ed_dir / f"{name}_a.png"
            dst_tga = out / "tex" / f"{name}.tga"
            pw, ph = make_tga(src_png, mask_png, dst_tga)
            ending_sheets[name] = {
                "path": f"Interface\\AddOns\\{PACK_NAME}\\tex\\{name}.tga",
                "width": pw, "height": ph, "srcW": pw, "srcH": ph,
                "caption": f"Staff roll sprites {name}",
                "source": f"ED/{name}.png", "mask": f"{name}_a.png", "kind": "staff",
            }
        ending_audio: dict = {}
        for fid in endings_parsed["order"]:
            script = endings_parsed["files"].get(fid)
            if not script:
                continue
            for ins in script["ops"]:
                if ins.get("op") != "m":
                    continue
                arg = ins["arg"]
                if arg in ending_audio:
                    continue
                base = arg.replace("\\", "/").rsplit("/", 1)[-1]
                stem = re.sub(r"\.(mid|wav|mp3|ogg)$", "", base, flags=re.I)
                wav_name = stem + ".wav"
                src_wav = ensure_source_wav(
                    source,
                    Path(args.zip).resolve() if getattr(args, "zip", None) else None,
                    Path(args.game_dir).resolve() if getattr(args, "game_dir", None) else None,
                    wav_name,
                )
                ogg_name = f"{stem}.ogg"
                dst_ogg = out / "snd" / ogg_name
                convert_wav_to_ogg(ffmpeg, src_wav, dst_ogg)
                ending_audio[arg] = {
                    "path": f"Interface\\AddOns\\{PACK_NAME}\\snd\\{ogg_name}",
                    "source": f"bgm/{wav_name}",
                    "bytes": dst_ogg.stat().st_size,
                    "key": stem,
                }
        text_slots = []
        text_anm = shared_anm_full.get("text", {})
        for sid in range(8, 24):
            pos = None
            for ins in (text_anm.get("scripts") or {}).get(sid, []):
                if ins.get("o") == 17 and ins.get("a"):
                    pos = (ins["a"][0], ins["a"][1])
                    break
            text_slots.append({"x": pos[0] if pos else 72.0, "y": pos[1] if pos else 384.0,
                               "script": sid})
        endings_pack = {
            "version": 1,
            "order": endings_parsed["order"],
            "files": endings_parsed["files"],
            "sheets": ending_sheets,
            "backgrounds": ending_backgrounds,
            "audio": ending_audio,
            "textSlots": text_slots,
            "colors": ending_colors,
            "selection": {
                "source": "Ending::Ending_AddedCallback",
                "easyOrContinues": {"reimu": "end00b", "marisa": "end10b"},
                "normalPlus": {
                    "reimuA": "end00", "reimuB": "end01",
                    "marisaA": "end10", "marisaB": "end11",
                },
                "extra": None,
            },
        }

        shared = {
            "anm": shared_anm,
            "anmFiles": shared_anm_full,
            "sheets": shared_sheets,
            "audio": {"sfx": sfx_slots, "sfxFiles": sfx_info},
            "bombNames": bomb_meta,
        }
        pack = {
            "schema": PACK_SCHEMA,
            "packVersion": PACK_VERSION,
            "source": {
                "title": "Touhou 6 ~ the Embodiment of Scarlet Devil",
                "release": "Japanese 1.02h",
                "exeSha256": exe_hash,
                "private": True,
                "note": "Locally generated from a player's own game copy. Do not redistribute.",
            },
            "textCells": text_cells,
            "font": font_path.name,
            "shared": shared,
            "endings": endings_pack,
            "translations": translations,
            "stages": stages,
        }

        data_lua = (
            "-- Generated by tools/extract_data.py. PRIVATE DATA - do not redistribute.\n"
            "-- Contains decoded scripts and sprite sheets derived from the original game.\n"
            f"FlightpathTouhouData = {lua_value(pack)}\n"
            "do\n"
            "  local D = FlightpathTouhouData\n"
            "  local S = D.shared\n"
            "  for _, s in pairs(D.stages) do\n"
            "    if s.dialogue then s.dialogue.textCells = D.textCells; s.dialogue.font = D.font end\n"
            "    s.sheets = {}\n"
            "    for k, v in pairs(S.sheets) do s.sheets[k] = v end\n"
            "    for k, v in pairs(s.sheetsOwn or {}) do s.sheets[k] = v end\n"
            "    s.sheetsOwn = nil\n"
            "    s.anmFiles = {}\n"
            "    for k, v in pairs(S.anmFiles) do s.anmFiles[k] = v end\n"
            "    for k, v in pairs(s.anmFilesOwn or {}) do s.anmFiles[k] = v end\n"
            "    s.anmFilesOwn = nil\n"
            "    s.anm = {}\n"
            "    for k, v in pairs(S.anm) do s.anm[k] = v end\n"
            "    for k, v in pairs(s.anmOwn or {}) do s.anm[k] = v end\n"
            "    s.anmOwn = nil\n"
            "    s.audio = { stage = s.audioStage, boss = s.audioBoss, sfx = S.audio.sfx, sfxFiles = S.audio.sfxFiles }\n"
            "    s.bombNames = S.bombNames\n"
            "    s.audioStage = nil; s.audioBoss = nil\n"
            "    D['stage' .. tostring(s.id)] = s\n"
            "  end\n"
            "  D.sheets = D.stages[1] and D.stages[1].sheets or S.sheets\n"
            "  D.audio = D.stages[1] and D.stages[1].audio or S.audio\n"
            "  D.bombNames = S.bombNames\n"
            "end\n"
        )
        (out / "data.lua").write_text(data_lua, encoding="utf-8")
        stage_list = ", ".join(str(n) for n in stage_ids)
        (out / f"{PACK_NAME}.toc").write_text(
            "## Interface: 16001\n"
            f"## Title: Flightpath Touhou Stage Data (local)\n"
            f"## Notes: Locally generated Touhou 6 stage data (stages {stage_list}). Private use only - do not redistribute.\n"
            "## Author: Flightpath Touhou local importer\n"
            f"## Version: {PACK_VERSION}\n"
            "## Dependencies: FlightpathTouhou\n"
            "## LoadOnDemand: 1\n"
            "## X-Local-Data: 1\n"
            "data.lua\n",
            encoding="utf-8",
        )
        (out / "README.md").write_text(
            "# Flightpath Touhou Data (local)\n\n"
            "This folder was generated by `tools/extract_data.py` from a privately owned\n"
            "Japanese 1.02h copy of Touhou 6. It contains decoded scripts and images derived\n"
            "from that game. **Private use only; do not redistribute it.**\n\n"
            "It is a load-on-demand addon (enable it alongside Flightpath Touhou).\n",
            encoding="utf-8",
        )

        manifest = {
            "pack": PACK_NAME,
            "packVersion": PACK_VERSION,
            "sourceExeSha256": exe_hash,
            "stages": stage_ids,
            "textCells": len(text_cells),
            "textPages": text_meta["pages"],
            "textFont": text_meta["font"],
            "bombNames": len(bomb_meta),
            "endings": {
                "files": len(endings_parsed["files"]),
                "order": endings_parsed["order"],
                "textLines": sum(s.get("textLineCount", 0) for s in endings_parsed["files"].values()),
                "backgrounds": len(ENDING_BACKGROUND_STEMS),
                "sheets": len(ending_sheets),
                "audio": sorted(ending_audio.keys()),
            },
            "translations": translation_stats,
        }
        for n in stage_ids:
            s = stages[n]
            entry = {
                "subCount": s["ecl"]["subCount"],
                "instructionCount": s["ecl"]["instructionCount"],
                "timelineCount": s["ecl"]["timelineCount"],
                "distinctOpcodes": s["ecl"]["distinctOpcodes"],
                "dialogueEntries": s["dialogue"]["entries"],
                "dialogueLines": s["dialogue"]["lineCount"],
                "spellcardNames": len(s["spellcardNames"]),
            }
            manifest[f"stage{n}"] = entry
        manifest["files"] = {}
        for path in sorted(out.rglob("*")):
            if path.is_file() and path.name != "manifest.json":
                manifest["files"][str(path.relative_to(out))] = sha256_file(path)
        (out / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
                                           encoding="utf-8")

    print(f"Wrote {out}")
    print(f"  source executable: {exe_hash} (Japanese 1.02h)")
    print(f"  stages: {stage_list}; text font: {text_meta['font']}; text atlas: {len(text_meta['pages'])} page(s) ({len(text_cells)} cells)")
    shared_script_total = sum(v["scripts"] for v in shared_anm.values())
    shared_sprite_total = sum(v["sprites"] for v in shared_anm.values())
    print(f"  shared ANM: {len(shared_anm)} files, {shared_script_total} scripts, {shared_sprite_total} sprites")
    for n in stage_ids:
        s = stages[n]
        ecl, std, msg = s["ecl"], s["std"], s["dialogue"]
        print(f"  Stage {n}: ECL {ecl['subCount']} subs / {ecl['instructionCount']} instr / {ecl['timelineCount']} events / {ecl['distinctOpcodes']} opcodes; "
              f"dialogue {msg['entries']} entries / {msg['lineCount']} lines; "
              f"spellcards {len(s['spellcardNames'])}; "
              f"sheets {len(s['sheetsOwn'])}+shared; ANM {len(s['anmFilesOwn'])}+shared; "
              f"STD {std['objects']} objects / {std['quadCount']} quads / {len(std['instances'])} instances")
        print(f"    BGM: {s['audioStage']['source']}={s['audioStage']['bytes']} bytes, {s['audioBoss']['source']}={s['audioBoss']['bytes']} bytes")
    print(f"  SFX: {len(sfx_info)} OGG files")
    print(f"  Endings: {len(endings_pack['order'])} files, "
          f"{sum(s.get('textLineCount', 0) for s in endings_parsed['files'].values())} text lines, "
          f"{len(ending_sheets)} sheets, {len(ending_audio)} BGM track(s)")
    for locale in sorted(translations.keys()):
        ls = translation_stats.get(locale, {})
        stages_stats = ls.get("stages", {})
        parts = []
        for n in stage_ids:
            st = stages_stats.get(str(n))
            if st:
                parts.append(f"stage {n}: {st['matched']} matched, {st['unmatched']} unmatched")
        print(f"  translations [{locale}]: " + "; ".join(parts) +
              f"; ending files {ls.get('endFiles', 0)} ({ls.get('endEntries', 0)} entries, "
              f"{ls.get('endUnmatched', 0)} unmatched); "
              f"spells {ls.get('spells', 0)}; bombs {ls.get('bombs', 0)}; stages {ls.get('stagesJs', 0)}; music {ls.get('music', 0)}")
        if ls.get("endUnmatchedKeys"):
            print(f"    [{locale}] ignored unmatched ending keys: " + ", ".join(ls["endUnmatchedKeys"]))
        for n in stage_ids:
            st = stages_stats.get(str(n))
            if st and st["unmatchedKeys"]:
                print(f"    [{locale}] ignored unmatched stage {n} keys: " + ", ".join(st["unmatchedKeys"]))
    print("  PRIVATE: generated from the original game; keep local, do not redistribute.")
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    src = parser.add_mutually_exclusive_group(required=True)
    src.add_argument("--zip", help="release zip containing the clean Japanese 1.02h game")
    src.add_argument("--game-dir", help="folder containing 東方紅魔郷.exe and the six DAT archives")
    parser.add_argument("--out", required=True, help="output addon folder (FlightpathTouhou_Data)")
    parser.add_argument("--thtk", help="thtk build directory (default: search PATH)")
    parser.add_argument("--ffmpeg", help="ffmpeg executable for WAV->OGG BGM conversion (default: search PATH)")
    parser.add_argument("--font", help="CJK font (msgothic.ttc or Noto Sans CJK) used to rasterise dialogue/spellcard text")
    parser.add_argument("--tr-dir", help="thcrap translations directory (contains lang_*/th06 or th06/*.jdiff); default: auto-detect thcrap in the source zip/folder")
    parser.add_argument("--stages", default="1,2,3,4,5,6,7", help="comma-separated stage ids to import (1..7, or 'all'); default 1,2,3,4,5,6,7")
    args = parser.parse_args()
    build_pack(args)


if __name__ == "__main__":
    main()
