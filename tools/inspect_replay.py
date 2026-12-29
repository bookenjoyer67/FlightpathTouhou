#!/usr/bin/env python3
"""Inspect and verify Flightpath Touhou FPTR1 replay export lines.

This is a standalone, dependency-free Python 3 tool.  It ports the exact
Replay.EncodeExport/DecodeExport and compact-v2 decoder/validation logic from
src/replay.lua so exported replay lines can be checked outside World of
Warcraft.  It only decodes/exports info for viewing; importing an export into
the addon still happens in game with `/fpttouhou replay import <line>`.

Usage:
    python3 tools/inspect_replay.py <FPTR1:line | ->
    python3 tools/inspect_replay.py --json <FPTR1:line | ->

Exit status: 0 for a valid export line, 1 for invalid usage or invalid data.
"""
from __future__ import annotations

import datetime
import json
import re
import sys
from typing import Any, Dict, List, Optional, Tuple

VERSION = 1
COMPACT_VERSION = 2
MAX_TICKS = 2000000
MAX_RUNS = 250000
MAX_ADVANCES = 20000
MAX_SCORE = 10 ** 12
MAX_NAME = 24
MAX_COMPACT_NAME = 64

EXPORT_PREFIX = "FPTR1:"
MAX_EXPORT_LENGTH = 16384
MAX_EXPORT_PAYLOAD = 12288

INPUT_ORDER = ["left", "right", "up", "down", "focus", "shoot", "bomb"]
INPUT_BITS = {
    "left": 1,
    "right": 2,
    "up": 4,
    "down": 8,
    "focus": 16,
    "shoot": 32,
    "bomb": 64,
}

VALID_REASONS = {
    "clear": True,
    "gameover": True,
    "closed": True,
    "stopped": True,
    "unknown": True,
}
REASON_LABELS = {
    "clear": "Clear",
    "gameover": "Game Over",
    "closed": "Closed",
    "stopped": "Stopped",
    "unknown": "Unknown",
}
REASON_ORDER = ["clear", "gameover", "closed", "stopped", "unknown"]
REASON_CODES = {name: i for i, name in enumerate(REASON_ORDER)}

DIFFICULTY_NAMES = ["Easy", "Normal", "Hard", "Lunatic", "Extra"]
SHOT_NAMES = ["ReimuA", "ReimuB", "MarisaA", "MarisaB"]
CHARACTER_NAMES = ["Reimu", "Marisa"]
STAGE_NAMES = {
    1: "Mystic Flier",
    2: "Water Magus",
    3: "Scarlet Land",
    4: "Save the mind.",
    5: "An Elegant Servant for the Scarlet Moon",
    6: "Rain of Blood over Elysium",
    7: "Sister of Scarlet",
}

B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
B64VAL = {ch: i for i, ch in enumerate(B64)}

POW2 = [1 << i for i in range(41)]


class ReplayError(ValueError):
    """Invalid FPTR1 export line / compact replay payload."""


def _fail(message: str) -> None:
    raise ReplayError(message)


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


# --------------------------------------------------------------------------- FNV-1a checksum
def export_checksum(text: str) -> str:
    """32-bit FNV-1a hex checksum, matching Replay.ExportChecksum."""
    if not isinstance(text, str):
        raise ReplayError("invalid export data")
    data = text.encode("ascii", "strict")
    h = 2166136261
    for b in data:
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return "%08x" % h


# --------------------------------------------------------------------------- compact wire helpers
def b64decode(text: str) -> Optional[bytes]:
    """Exact port of the URL-safe base64 decoder in src/replay.lua."""
    if not isinstance(text, str):
        return None
    length = len(text)
    if length == 0 or length % 4 == 1:
        return None
    vals: List[int] = []
    for ch in text:
        v = B64VAL.get(ch)
        if v is None:
            return None
        vals.append(v)
    out = bytearray()
    i = 0
    while i < length:
        v1 = vals[i]
        v2 = vals[i + 1] if i + 1 < length else None
        if v1 is None or v2 is None:
            return None
        v3 = vals[i + 2] if i + 2 < length else None
        v4 = vals[i + 3] if i + 3 < length else None
        out.append(v1 * 4 + v2 // 16)
        if v3 is not None:
            out.append((v2 % 16) * 16 + v3 // 4)
            if v4 is not None:
                out.append((v3 % 4) * 64 + v4)
            elif v3 % 4 != 0:
                return None
        elif v2 % 16 != 0:
            return None
        i += 4
    return bytes(out)


def _read_varint(data: bytes, pos: int) -> Tuple[Optional[int], int]:
    value = 0
    mult = 1
    for _ in range(8):
        if pos >= len(data):
            return None, pos
        b = data[pos]
        pos += 1
        value += (b % 128) * mult
        if b < 128:
            return value, pos
        mult *= 128
        if mult > 281474976710656:
            return None, pos
    return None, pos


class _BitReader:
    def __init__(self, data: bytes, pos: int) -> None:
        self.bytes = data
        self.pos = pos
        self.acc = 0
        self.nbits = 0

    def read(self, count: int) -> Optional[int]:
        while self.nbits < count:
            if self.pos >= len(self.bytes):
                return None
            b = self.bytes[self.pos]
            self.pos += 1
            self.acc += b * POW2[self.nbits]
            self.nbits += 8
        v = self.acc % POW2[count]
        self.acc //= POW2[count]
        self.nbits -= count
        return v

    def align(self) -> bool:
        if self.nbits > 0:
            if self.acc != 0:
                return False
            self.acc = 0
            self.nbits = 0
        return True


def _read_zigzag(reader: _BitReader) -> Optional[int]:
    pre = reader.read(2)
    if pre is None:
        return None
    if pre == 0:
        return 0
    if pre == 1:
        v = reader.read(5)
        return None if v is None else 1 + v
    if pre == 2:
        v = reader.read(9)
        return None if v is None else 33 + v
    v = reader.read(22)
    return None if v is None else 545 + v


def _zigzag_decode_signed(z: int) -> int:
    if z % 2 == 0:
        return z // 2
    return -((z + 1) // 2)


# --------------------------------------------------------------------------- record validation
_CONTROL_RE = re.compile(rb"[\x00-\x1f\x7f]")
_SPACE_RE = re.compile(rb"[ \t\n\v\f\r]+")
_SPACE_TRIM_RE = re.compile(rb"^[ \t\n\v\f\r]+|[ \t\n\v\f\r]+$")
_TRAIL_SPACE_RE = re.compile(rb"[ \t\n\v\f\r]+$")


def normalize_name_bytes(raw: bytes) -> bytes:
    """Port of Replay.NormalizeName on Lua byte strings."""
    s = _CONTROL_RE.sub(b" ", raw)
    s = _SPACE_RE.sub(b" ", s)
    s = _SPACE_TRIM_RE.sub(b"", s)
    if len(s) > MAX_NAME:
        s = s[:MAX_NAME]
        s = _TRAIL_SPACE_RE.sub(b"", s)
    return s


def _normalize_name(raw: bytes) -> str:
    return normalize_name_bytes(raw).decode("utf-8", "replace")


def validate(raw: Dict[str, Any], stage_exists=None) -> Dict[str, Any]:
    """Port of Replay.Validate for decoded compact payload records."""
    if not isinstance(raw, dict):
        _fail("not a table")
    version = raw.get("version")
    if not _is_int(version) or version != VERSION:
        _fail("unsupported replay version")

    stage = raw.get("stage")
    if not _is_int(stage) or stage < 1:
        _fail("invalid stage")
    if stage_exists is not None and not stage_exists(stage):
        _fail("stage not in pack")

    difficulty = raw.get("difficulty")
    if not _is_int(difficulty) or difficulty < 0 or difficulty > 4:
        _fail("invalid difficulty")
    if stage >= 7 and difficulty != 4:
        _fail("Stage 7 replays must be Extra")

    character = raw.get("character")
    if character not in (0, 1) or isinstance(character, bool):
        _fail("invalid character")
    shot = raw.get("shot")
    if shot not in (0, 1) or isinstance(shot, bool):
        _fail("invalid shot")

    seed = raw.get("seed")
    if not _is_int(seed) or seed < 0 or seed > 65535:
        _fail("invalid seed")

    practice = raw.get("practice") is True
    continues = raw.get("continues")
    if continues is None:
        continues = 0
    if not _is_int(continues) or continues < 0 or continues > 99:
        _fail("invalid continues")
    if "campaign" in raw and raw.get("campaign") is not None and not isinstance(raw.get("campaign"), bool):
        _fail("invalid campaign flag")
    campaign = raw.get("campaign") is True
    if campaign and continues > 0 and not practice:
        _fail("campaign replay cannot be continued")

    seeds: Optional[List[int]] = None
    if campaign:
        if stage > 6:
            _fail("invalid campaign stage")
        if difficulty == 4:
            _fail("invalid campaign difficulty")
        raw_seeds = raw.get("seeds")
        if not isinstance(raw_seeds, list):
            _fail("missing campaign seeds")
        count = len(raw_seeds)
        if count < 1 or count > 6 or stage + count - 1 > 6:
            _fail("invalid campaign seed count")
        seeds = []
        for s in raw_seeds:
            if not _is_int(s) or s < 0 or s > 65535:
                _fail("invalid campaign seed")
            seeds.append(s)
        if seeds[0] != seed:
            _fail("campaign seed mismatch")

    ticks = raw.get("ticks")
    if not _is_int(ticks) or ticks < 1 or ticks > MAX_TICKS:
        _fail("invalid ticks")

    raw_runs = raw.get("runs")
    if not isinstance(raw_runs, list):
        _fail("missing input runs")
    if len(raw_runs) < 1 or len(raw_runs) > MAX_RUNS:
        _fail("invalid input run count")
    runs: List[Dict[str, int]] = []
    prev_t = -1
    for e in raw_runs:
        if not isinstance(e, dict):
            _fail("invalid input run entry")
        t = e.get("t")
        m = e.get("m")
        if not _is_int(t) or t < 0 or t >= ticks:
            _fail("invalid input run tick")
        if t <= prev_t:
            _fail("input runs not strictly increasing")
        if not _is_int(m) or m < 0 or m > 127:
            _fail("invalid input mask")
        prev_t = t
        runs.append({"t": t, "m": m})

    advances: List[int] = []
    raw_adv = raw.get("advances")
    if raw_adv is not None:
        if not isinstance(raw_adv, list):
            _fail("invalid advances")
        if len(raw_adv) > MAX_ADVANCES:
            _fail("too many advances")
        prev_a = -1
        for t in raw_adv:
            if not _is_int(t) or t < 0 or t > ticks:
                _fail("invalid advance tick")
            if t <= prev_a:
                _fail("advances not strictly increasing")
            prev_a = t
            advances.append(t)

    if raw.get("restore") is not None:
        _fail("invalid restore snapshot")

    score = raw.get("score")
    if score is None:
        score = 0
    if not isinstance(score, (int, float)) or isinstance(score, bool):
        _fail("invalid score")
    if score != score or score in (float("inf"), float("-inf")):
        _fail("invalid score")
    if score < 0 or score > MAX_SCORE:
        _fail("invalid score")

    saved_at = raw.get("savedAt")
    if saved_at is None:
        saved_at = 0
    if not isinstance(saved_at, (int, float)) or isinstance(saved_at, bool):
        _fail("invalid savedAt")
    if saved_at != saved_at or saved_at in (float("inf"), float("-inf")) or saved_at < 0:
        _fail("invalid savedAt")

    reason = raw.get("reason")
    if not isinstance(reason, str) or reason not in VALID_REASONS:
        reason = "unknown"

    raw_name = raw.get("name")
    if not isinstance(raw_name, bytes):
        if not isinstance(raw_name, str):
            _fail("invalid name")
        raw_name = raw_name.encode("utf-8", "replace")
    name = _normalize_name(raw_name)

    out: Dict[str, Any] = {
        "version": VERSION,
        "stage": stage,
        "difficulty": difficulty,
        "character": character,
        "shot": shot,
        "seed": seed,
        "practice": practice,
        "continues": continues,
        "name": name,
        "ticks": ticks,
        "runs": runs,
        "advances": advances,
        "score": int(score),
        "reason": reason,
        "savedAt": saved_at,
    }
    if campaign:
        out["campaign"] = True
        out["seeds"] = seeds
    return out


# --------------------------------------------------------------------------- compact decoders
def _decode_v1_bytes(data: bytes, stage_exists=None) -> Dict[str, Any]:
    pos = 1  # 0-based; Lua starts at 2 after the version byte

    def next_var() -> Optional[int]:
        nonlocal pos
        v, pos = _read_varint(data, pos)
        return v

    stage = next_var()
    difficulty = next_var()
    character = next_var()
    shot = next_var()
    seed = next_var()
    ticks = next_var()
    score = next_var()
    saved_at = next_var()
    if (stage is None or difficulty is None or character is None or shot is None
            or seed is None or ticks is None or score is None or saved_at is None):
        _fail("truncated replay header")
    if pos >= len(data):
        _fail("truncated replay flags")
    flags = data[pos]
    pos += 1
    practice = (flags % 2) == 1
    reason_code = flags // 2
    if reason_code < 0 or reason_code >= len(REASON_ORDER):
        _fail("invalid replay reason")
    name_len = next_var()
    if name_len is None or name_len > MAX_COMPACT_NAME or pos + name_len > len(data):
        _fail("invalid replay name")
    name = b""
    if name_len > 0:
        name = data[pos:pos + name_len]
        pos += name_len

    if ticks < 1 or ticks > MAX_TICKS:
        _fail("invalid replay ticks")
    run_count = next_var()
    if run_count is None or run_count < 1 or run_count > MAX_RUNS:
        _fail("invalid replay run count")
    runs = []
    prev_t = 0
    for i in range(1, run_count + 1):
        v = next_var()
        if v is None:
            _fail("truncated replay runs")
        delta = v // 128
        mask = v % 128
        t = prev_t + delta
        if t < 0 or t >= ticks:
            _fail("invalid replay run tick")
        if i > 1 and t <= prev_t:
            _fail("replay runs not increasing")
        prev_t = t
        runs.append({"t": t, "m": mask})

    adv_count = next_var()
    if adv_count is None or adv_count < 0 or adv_count > MAX_ADVANCES:
        _fail("invalid replay advance count")
    advances = []
    prev_a = 0
    for i in range(1, adv_count + 1):
        delta = next_var()
        if delta is None:
            _fail("truncated replay advances")
        t = prev_a + delta
        if t < 0 or t > ticks:
            _fail("invalid replay advance tick")
        if i > 1 and t <= prev_a:
            _fail("replay advances not increasing")
        prev_a = t
        advances.append(t)

    if pos < len(data):
        _fail("trailing replay bytes")
    return validate({
        "version": VERSION,
        "stage": stage,
        "difficulty": difficulty,
        "character": character,
        "shot": shot,
        "seed": seed,
        "practice": practice,
        "name": name,
        "ticks": ticks,
        "runs": runs,
        "advances": advances,
        "score": score,
        "reason": REASON_ORDER[reason_code],
        "savedAt": saved_at,
    }, stage_exists)


def _decode_v2_bytes(data: bytes, stage_exists=None) -> Dict[str, Any]:
    if len(data) < 5:
        _fail("truncated replay header")
    meta1 = data[1]
    meta2 = data[2]
    stage = (meta1 % 8) + 1
    difficulty = (meta1 // 8) % 8
    character = (meta1 // 64) % 2
    shot = meta1 // 128
    if difficulty > 4:
        _fail("invalid replay difficulty")
    reason_code = meta2 % 8
    if reason_code >= len(REASON_ORDER):
        _fail("invalid replay reason")
    practice = ((meta2 // 8) % 2) == 1
    has_name = ((meta2 // 16) % 2) == 1
    has_continues = ((meta2 // 32) % 2) == 1
    campaign = ((meta2 // 64) % 2) == 1
    if meta2 // 128 != 0:
        _fail("invalid replay flags")
    seed = data[3] * 256 + data[4]
    pos = 5

    ticks, pos = _read_varint(data, pos)
    if ticks is None or ticks < 1 or ticks > MAX_TICKS:
        _fail("invalid replay ticks")
    score, pos = _read_varint(data, pos)
    if score is None:
        _fail("truncated replay score")
    continues = 0
    if has_continues:
        continues, pos = _read_varint(data, pos)
        if continues is None or continues < 1 or continues > 99:
            _fail("invalid replay continues")
    seeds = None
    if campaign:
        count, pos = _read_varint(data, pos)
        if count is None or count < 1 or count > 6:
            _fail("invalid campaign seed count")
        seeds = []
        for _ in range(count):
            s, pos = _read_varint(data, pos)
            if s is None or s > 65535:
                _fail("invalid campaign seed")
            seeds.append(s)
        if seeds[0] != seed:
            _fail("campaign seed mismatch")
    name = b""
    if has_name:
        name_len, pos = _read_varint(data, pos)
        if (name_len is None or name_len < 1 or name_len > MAX_COMPACT_NAME
                or pos + name_len > len(data)):
            _fail("invalid replay name")
        name = data[pos:pos + name_len]
        pos += name_len

    run_count, pos = _read_varint(data, pos)
    if run_count is None or run_count < 1 or run_count > MAX_RUNS:
        _fail("invalid replay run count")
    br = _BitReader(data, pos)
    runs = []
    prev_t = 0
    prev_delta = 0
    for i in range(1, run_count + 1):
        mask = br.read(7)
        z = _read_zigzag(br)
        if mask is None or z is None:
            _fail("truncated replay runs")
        d2 = _zigzag_decode_signed(z)
        delta = prev_delta + d2
        if delta < 0:
            _fail("invalid replay run delta")
        t = prev_t + delta
        if t < 0 or t >= ticks:
            _fail("invalid replay run tick")
        if i > 1 and t <= prev_t:
            _fail("replay runs not increasing")
        runs.append({"t": t, "m": mask})
        prev_t, prev_delta = t, delta
    if not br.align():
        _fail("invalid replay padding")
    pos = br.pos

    adv_count, pos = _read_varint(data, pos)
    if adv_count is None or adv_count < 0 or adv_count > MAX_ADVANCES:
        _fail("invalid replay advance count")
    br2 = _BitReader(data, pos)
    advances = []
    prev_t = 0
    prev_delta = 0
    for i in range(1, adv_count + 1):
        z = _read_zigzag(br2)
        if z is None:
            _fail("truncated replay advances")
        d2 = _zigzag_decode_signed(z)
        delta = prev_delta + d2
        if delta < 0:
            _fail("invalid replay advance delta")
        t = prev_t + delta
        if t < 0 or t > ticks:
            _fail("invalid replay advance tick")
        if i > 1 and t <= prev_t:
            _fail("replay advances not increasing")
        advances.append(t)
        prev_t, prev_delta = t, delta
    if not br2.align():
        _fail("invalid replay padding")
    if br2.pos != len(data):
        _fail("trailing replay bytes")

    return validate({
        "version": VERSION,
        "stage": stage,
        "difficulty": difficulty,
        "character": character,
        "shot": shot,
        "seed": seed,
        "practice": practice,
        "continues": continues,
        "campaign": campaign,
        "seeds": seeds,
        "name": name,
        "ticks": ticks,
        "runs": runs,
        "advances": advances,
        "score": score,
        "reason": REASON_ORDER[reason_code],
        "savedAt": 0,
    }, stage_exists)


def decode_compact(text: str, stage_exists=None) -> Dict[str, Any]:
    """Port of Replay.DecodeCompact (accepts compact v1 and current v2)."""
    if not isinstance(text, str) or len(text) == 0 or len(text) > 65536:
        _fail("invalid compact replay")
    data = b64decode(text)
    if not data or len(data) < 2:
        _fail("invalid base64")
    version = data[0]
    if version == 1:
        return _decode_v1_bytes(data, stage_exists)
    if version == 2:
        return _decode_v2_bytes(data, stage_exists)
    _fail("unsupported compact version")


# --------------------------------------------------------------------------- export decoder
_EXPORT_RE = re.compile(r"([0-9a-f]{8}):([0-9]+):([A-Za-z0-9_-]+)")


def _lua_trim(text: str) -> str:
    return text.strip(" \t\n\v\f\r")


def _parse_saved_at(saved_text: str) -> int:
    # Lua tonumber / finite / 0..1e15; leading zeroes do not change the value
    # but remain part of the checksummed base string.
    digits = saved_text.lstrip("0") or "0"
    if len(digits) > 16:
        _fail("invalid export timestamp")
    value = int(digits)
    if value > 10 ** 15:
        _fail("invalid export timestamp")
    return value


def decode_export(text: str, stage_exists=None) -> Dict[str, Any]:
    """Port of Replay.DecodeExport returning a validated replay record."""
    record, _meta = _decode_export_raw(text, stage_exists)
    return record


def _decode_export_raw(text: str, stage_exists=None) -> Tuple[Dict[str, Any], Dict[str, Any]]:
    if not isinstance(text, str):
        _fail("invalid export data")
    raw_len = len(text.encode("utf-8", "surrogateescape"))
    if raw_len == 0:
        _fail("empty export data")
    if raw_len > MAX_EXPORT_LENGTH:
        _fail("export data too long")
    line = _lua_trim(text)
    if not line.startswith(EXPORT_PREFIX):
        _fail("missing FPTR1 prefix")
    rest = line[len(EXPORT_PREFIX):]
    m = _EXPORT_RE.fullmatch(rest)
    if not m:
        _fail("malformed export line")
    checksum, saved_text, enc = m.group(1), m.group(2), m.group(3)
    if len(enc) > MAX_EXPORT_PAYLOAD:
        _fail("export data too long")
    saved_at = _parse_saved_at(saved_text)
    base = saved_text + ":" + enc
    if export_checksum(base) != checksum:
        _fail("export checksum mismatch")
    data = b64decode(enc)
    if not data or len(data) < 2:
        _fail("invalid base64")
    compact_version = data[0]
    if compact_version == 1:
        rec = _decode_v1_bytes(data, stage_exists)
    elif compact_version == 2:
        rec = _decode_v2_bytes(data, stage_exists)
    else:
        _fail("unsupported compact version")
    rec["savedAt"] = saved_at
    meta = {
        "checksum": checksum,
        "timestamp_raw": saved_text,
        "compact_version": compact_version,
    }
    return rec, meta


# --------------------------------------------------------------------------- inspection / formatting
def _timestamp_iso(saved_at: int) -> Optional[str]:
    try:
        dt = datetime.datetime.fromtimestamp(saved_at, tz=datetime.timezone.utc)
    except (OverflowError, OSError, ValueError):
        return None
    return dt.isoformat().replace("+00:00", "Z")


def decode_mask(mask: int) -> List[str]:
    return [name for name in INPUT_ORDER if (mask % (INPUT_BITS[name] * 2)) >= INPUT_BITS[name]]


def inspect_export(text: str, stage_exists=None) -> Dict[str, Any]:
    rec, meta = _decode_export_raw(text, stage_exists)
    stage = rec["stage"]
    difficulty = rec["difficulty"]
    character = rec["character"]
    shot = rec["shot"]
    shot_idx = character * 2 + shot
    runs = rec["runs"]
    advances = rec["advances"]
    button_run_counts = {name: 0 for name in INPUT_ORDER}
    detailed_runs = []
    for run in runs:
        buttons = decode_mask(run["m"])
        for name in buttons:
            button_run_counts[name] += 1
        detailed_runs.append({
            "tick": run["t"],
            "mask": run["m"],
            "buttons": buttons,
        })
    campaign = rec.get("campaign") is True
    return {
        "valid": True,
        "format": "FPTR1",
        "compact_version": meta["compact_version"],
        "version": rec["version"],
        "checksum": meta["checksum"],
        "checksum_ok": True,
        "saved_at": rec["savedAt"],
        "timestamp_raw": meta["timestamp_raw"],
        "timestamp_iso": _timestamp_iso(rec["savedAt"]),
        "stage": stage,
        "stage_name": STAGE_NAMES.get(stage),
        "difficulty": difficulty,
        "difficulty_name": DIFFICULTY_NAMES[difficulty],
        "character": character,
        "character_name": CHARACTER_NAMES[character],
        "shot": shot,
        "shot_name": SHOT_NAMES[shot_idx],
        "seed": rec["seed"],
        "ticks": rec["ticks"],
        "score": rec["score"],
        "reason": rec["reason"],
        "reason_label": REASON_LABELS.get(rec["reason"], "Unknown"),
        "name": rec["name"],
        "practice": rec["practice"],
        "continues": rec["continues"],
        "campaign": campaign,
        "campaign_seeds": rec.get("seeds") if campaign else None,
        "restore": False,
        "input_run_count": len(runs),
        "input_runs": detailed_runs,
        "input_button_run_counts": button_run_counts,
        "dialogue_advance_count": len(advances),
        "dialogue_advances": advances,
    }


def format_summary(info: Dict[str, Any]) -> str:
    stage = info["stage"]
    stage_name = STAGE_NAMES.get(stage)
    stage_label = "Stage %d - %s" % (stage, stage_name) if stage_name else "Stage %d - (unknown)" % stage
    difficulty = "%s (%d)" % (info["difficulty_name"], info["difficulty"])
    shot = "%s (character %d %s, shot %d)" % (
        info["shot_name"], info["character"], info["character_name"], info["shot"])
    saved_iso = info["timestamp_iso"]
    if saved_iso is None:
        saved_iso = "(outside ISO-8601 range)"
    name = info["name"] if info["name"] else "(unnamed)"
    seed_extra = ""
    if info["campaign"]:
        seed_extra = " (campaign seeds: %s)" % ", ".join(str(s) for s in (info["campaign_seeds"] or []))
    lines = [
        "Valid FPTR1 replay export",
        "  Format: FPTR1 / compact v%d / replay record v%d" % (info["compact_version"], info["version"]),
        "  Checksum: %s (OK)" % info["checksum"],
        "  Saved at: %s  ISO: %s" % (info["saved_at"], saved_iso),
        "  Stage: %s" % stage_label,
        "  Character/shot: %s" % shot,
        "  Difficulty: %s" % difficulty,
        "  Seed: %d%s" % (info["seed"], seed_extra),
        "  Ticks: %d" % info["ticks"],
        "  Name: %s" % name,
        "  Score: %s" % format(info["score"], ","),
        "  Reason: %s (%s)" % (info["reason"], info["reason_label"]),
        "  Flags: practice=%s continues=%d campaign=%s restore=no" % (
            "yes" if info["practice"] else "no",
            info["continues"],
            "yes" if info["campaign"] else "no",
        ),
        "  Inputs: %d run(s)" % info["input_run_count"],
    ]
    counts = info["input_button_run_counts"]
    used = ", ".join("%s=%d" % (name, counts[name]) for name in INPUT_ORDER if counts[name])
    lines.append("    Button run changes: %s" % (used or "(none)"))
    runs = info["input_runs"]
    if len(runs) <= 16:
        show = runs
        omitted = 0
    else:
        show = runs[:10] + runs[-5:]
        omitted = len(runs) - len(show)
    for idx, run in enumerate(show):
        if omitted and idx == 10:
            lines.append("    ... %d run(s) omitted ..." % omitted)
        buttons = ", ".join(run["buttons"]) if run["buttons"] else "(none)"
        lines.append("    tick %d: mask %d [%s]" % (run["tick"], run["mask"], buttons))
    lines.append("  Dialogue advances: %d" % info["dialogue_advance_count"])
    if info["dialogue_advances"]:
        adv = info["dialogue_advances"]
        if len(adv) <= 24:
            shown = ", ".join(str(t) for t in adv)
        else:
            shown = ", ".join(str(t) for t in adv[:16]) + ", ... (%d total)" % len(adv)
        lines.append("    ticks: %s" % shown)
    return "\n".join(lines)


USAGE = """usage: python3 tools/inspect_replay.py [--json] <FPTR1:line | ->

Inspect and verify a Flightpath Touhou exported replay line.
Pass the line directly as an argument or '-' to read one line from stdin.
--json prints machine-readable output.  Exit 0 if valid, 1 otherwise.
"""


class _UsageError(Exception):
    pass


def _parse_args(argv: List[str]) -> Tuple[bool, str]:
    json_out = False
    source: Optional[str] = None
    for arg in argv:
        if arg in ("-h", "--help"):
            sys.stdout.write(USAGE)
            raise SystemExit(0)
        if arg == "--json":
            json_out = True
        elif arg.startswith("-") and arg != "-":
            raise _UsageError("unknown option: %s" % arg)
        elif source is None:
            source = arg
        else:
            raise _UsageError("unexpected extra argument: %s" % arg)
    if source is None:
        raise _UsageError("missing replay line or '-' for stdin")
    return json_out, source


def main(argv: Optional[List[str]] = None) -> int:
    try:
        json_out, source = _parse_args(sys.argv[1:] if argv is None else argv)
    except _UsageError as exc:
        sys.stderr.write("inspect_replay.py: %s\n%s" % (exc, USAGE))
        return 1
    if source == "-":
        text = sys.stdin.readline()
    else:
        text = source
    try:
        info = inspect_export(text)
    except ReplayError as exc:
        if json_out:
            sys.stdout.write(json.dumps({"valid": False, "error": str(exc)}) + "\n")
        else:
            sys.stderr.write("Invalid replay export: %s\n" % exc)
        return 1
    except Exception as exc:  # pragma: no cover - defensive CLI guard
        if json_out:
            sys.stdout.write(json.dumps({"valid": False, "error": "internal error: %s" % exc}) + "\n")
        else:
            sys.stderr.write("Invalid replay export: %s\n" % exc)
        return 1
    if json_out:
        sys.stdout.write(json.dumps(info, indent=2, ensure_ascii=False) + "\n")
    else:
        sys.stdout.write(format_summary(info) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
