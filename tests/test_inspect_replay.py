#!/usr/bin/env python3
"""Tests for the standalone FPTR1 replay inspection tool.

The fixture lines below were produced by the actual addon Lua encoder
(src/replay.lua Replay.EncodeExport via tests/harness.lua) from validated
replay records; they are not hand-built payloads.

Run directly or via ./tests/run.sh:
    python3 tests/test_inspect_replay.py
"""
import importlib.util
import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLS = ROOT / "tools"
SCRIPT = TOOLS / "inspect_replay.py"

# Generated with luajit + tests/harness.lua + Replay.EncodeExport:
#   1) Stage 2 Hard MarisaB, seed 4660, ticks 32, name "Export Slot",
#      runs {0,0},{5,32},{19,2}, advances {7,24}, score 123450, clear.
#   2) Campaign Stage 1 Lunatic ReimuB, seed 111, seeds {111,222,333},
#      ticks 50, name "Campaign Run", runs {0,64},{30,0}, score 999999, clear.
#   3) Practice continued Stage 3 Normal MarisaA, seed 77, continues 2,
#      blank name, ticks 15, run {0,16}, advances {3}, score 500, gameover.
FIXTURE_1 = "FPTR1:f7a493b9:1790000000:AtEQEjQgusQHC0V4cG9ydCBTbG90AwBAJUERArUm"
FIXTURE_2 = "FPTR1:5a168c5e:1790000123:AphQAG8yv4Q9A2_eAc0CDENhbXBhaWduIFJ1bgJAAG4AAA"
FIXTURE_3 = "FPTR1:61c578d5:1790000456:AkopAE0P9AMCARAAARU"


def load_tool():
    spec = importlib.util.spec_from_file_location("inspect_replay", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    sys.modules["inspect_replay"] = mod
    spec.loader.exec_module(mod)
    return mod


I = load_tool()


def with_checksum(saved_text, payload):
    base = saved_text + ":" + payload
    return "FPTR1:" + I.export_checksum(base) + ":" + base


def split_export(line):
    rest = line[len("FPTR1:"):]
    checksum, saved_text, payload = rest.split(":", 2)
    return checksum, saved_text, payload


class InspectReplayTests(unittest.TestCase):
    # ------------------------------------------------------------------ valid fixtures
    def test_fixture_1_plain_stage_record(self):
        info = I.inspect_export(FIXTURE_1)
        self.assertTrue(info["valid"])
        self.assertEqual(info["format"], "FPTR1")
        self.assertEqual(info["compact_version"], 2)
        self.assertEqual(info["version"], 1)
        self.assertEqual(info["checksum"], "f7a493b9")
        self.assertTrue(info["checksum_ok"])
        self.assertEqual(info["saved_at"], 1790000000)
        self.assertEqual(info["timestamp_raw"], "1790000000")
        self.assertTrue(info["timestamp_iso"].startswith("2026-"))
        self.assertEqual(info["stage"], 2)
        self.assertEqual(info["stage_name"], "Water Magus")
        self.assertEqual(info["difficulty"], 2)
        self.assertEqual(info["difficulty_name"], "Hard")
        self.assertEqual(info["character"], 1)
        self.assertEqual(info["character_name"], "Marisa")
        self.assertEqual(info["shot"], 1)
        self.assertEqual(info["shot_name"], "MarisaB")
        self.assertEqual(info["seed"], 4660)
        self.assertEqual(info["ticks"], 32)
        self.assertEqual(info["score"], 123450)
        self.assertEqual(info["reason"], "clear")
        self.assertEqual(info["name"], "Export Slot")
        self.assertFalse(info["practice"])
        self.assertEqual(info["continues"], 0)
        self.assertFalse(info["campaign"])
        self.assertEqual(info["input_run_count"], 3)
        self.assertEqual(info["input_runs"], [
            {"tick": 0, "mask": 0, "buttons": []},
            {"tick": 5, "mask": 32, "buttons": ["shoot"]},
            {"tick": 19, "mask": 2, "buttons": ["right"]},
        ])
        self.assertEqual(info["dialogue_advance_count"], 2)
        self.assertEqual(info["dialogue_advances"], [7, 24])
        rec = I.decode_export(FIXTURE_1)
        self.assertEqual(rec["stage"], 2)
        self.assertEqual(rec["runs"], [{"t": 0, "m": 0}, {"t": 5, "m": 32}, {"t": 19, "m": 2}])
        self.assertEqual(rec["advances"], [7, 24])
        self.assertEqual(rec["savedAt"], 1790000000)

    def test_fixture_2_campaign_record(self):
        info = I.inspect_export(FIXTURE_2)
        self.assertEqual(info["checksum"], "5a168c5e")
        self.assertEqual(info["stage"], 1)
        self.assertEqual(info["stage_name"], "Mystic Flier")
        self.assertEqual(info["difficulty_name"], "Lunatic")
        self.assertEqual(info["shot_name"], "ReimuB")
        self.assertEqual(info["seed"], 111)
        self.assertEqual(info["ticks"], 50)
        self.assertEqual(info["score"], 999999)
        self.assertEqual(info["name"], "Campaign Run")
        self.assertTrue(info["campaign"])
        self.assertEqual(info["campaign_seeds"], [111, 222, 333])
        self.assertFalse(info["practice"])
        self.assertEqual(info["continues"], 0)
        self.assertEqual(info["input_runs"], [
            {"tick": 0, "mask": 64, "buttons": ["bomb"]},
            {"tick": 30, "mask": 0, "buttons": []},
        ])
        self.assertEqual(info["dialogue_advance_count"], 0)
        rec = I.decode_export(FIXTURE_2)
        self.assertTrue(rec["campaign"])
        self.assertEqual(rec["seeds"], [111, 222, 333])

    def test_fixture_3_practice_continued_record(self):
        info = I.inspect_export(FIXTURE_3)
        self.assertEqual(info["checksum"], "61c578d5")
        self.assertEqual(info["stage"], 3)
        self.assertEqual(info["stage_name"], "Scarlet Land")
        self.assertEqual(info["difficulty_name"], "Normal")
        self.assertEqual(info["shot_name"], "MarisaA")
        self.assertEqual(info["seed"], 77)
        self.assertEqual(info["ticks"], 15)
        self.assertEqual(info["score"], 500)
        self.assertEqual(info["reason"], "gameover")
        self.assertEqual(info["name"], "")
        self.assertTrue(info["practice"])
        self.assertEqual(info["continues"], 2)
        self.assertFalse(info["campaign"])
        self.assertEqual(info["input_runs"], [
            {"tick": 0, "mask": 16, "buttons": ["focus"]},
        ])
        self.assertEqual(info["dialogue_advances"], [3])

    def test_legacy_compact_v1_payloads_decode_like_lua(self):
        # Stored compact v1 samples from tests/test_leaderboard_transport.lua
        # (Replay.DecodeCompact keeps accepting stored v1 payloads).
        stage_exists = lambda sid: 1 <= sid <= 7
        v1_short = I.decode_compact("AQcEAQEAHgEAAAACf4AKAgAd", stage_exists)
        self.assertEqual(v1_short["stage"], 7)
        self.assertEqual(v1_short["difficulty"], 4)
        self.assertEqual(v1_short["seed"], 0)
        self.assertEqual(v1_short["reason"], "clear")
        self.assertEqual(v1_short["runs"], [{"t": 0, "m": 127}, {"t": 10, "m": 0}])
        self.assertEqual(v1_short["advances"], [0, 29])
        v1_saved = I.decode_compact("AQEBAAC0JGSIJ4D3xNUGBQhWMSBTYXZlZAMAoBSAHgA", stage_exists)
        self.assertEqual(v1_saved["name"], "V1 Saved")
        self.assertEqual(v1_saved["practice"], True)
        self.assertEqual(v1_saved["score"], 5000)
        self.assertEqual(v1_saved["reason"], "closed")
        # DecodeExport overwrites the compact payload's savedAt with the line's
        # timestamp even for v1.
        line = with_checksum("42", "AQEBAAC0JGSIJ4D3xNUGBQhWMSBTYXZlZAMAoBSAHgA")
        info = I.inspect_export(line)
        self.assertEqual(info["compact_version"], 1)
        self.assertEqual(info["saved_at"], 42)
        self.assertEqual(info["name"], "V1 Saved")
        self.assertEqual(info["ticks"], 100)

    def test_checksum_helpers_and_whitespace_trim(self):
        self.assertEqual(I.export_checksum("a"), "e40c292c")
        self.assertEqual(I.export_checksum("foobar"), "bf9cf968")
        for candidate in ("  " + FIXTURE_1 + "\n", "\t" + FIXTURE_1 + "\r\n"):
            info = I.inspect_export(candidate)
            self.assertEqual(info["checksum"], "f7a493b9")
            self.assertEqual(info["saved_at"], 1790000000)
        # Leading zeroes are preserved in the checksummed timestamp string but
        # decode to the same numeric timestamp.
        checksum, _saved, payload = split_export(FIXTURE_1)
        padded = with_checksum("0001790000000", payload)
        info = I.inspect_export(padded)
        self.assertEqual(info["saved_at"], 1790000000)
        self.assertEqual(info["timestamp_raw"], "0001790000000")

    # ------------------------------------------------------------------ rejection cases
    def test_rejects_corrupted_checksum(self):
        bad = FIXTURE_1.replace("FPTR1:f7a493b9:", "FPTR1:f7a493b8:")
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(bad)
        self.assertIn("checksum", str(cm.exception))

    def test_rejects_corrupted_timestamp(self):
        bad = FIXTURE_1.replace(":1790000000:", ":1790000001:", 1)
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(bad)
        self.assertIn("checksum", str(cm.exception))
        # A correctly-checksummed out-of-range timestamp is still rejected.
        checksum, _saved, payload = split_export(FIXTURE_1)
        huge_ts = "1000000000000001"
        bad_ts = with_checksum(huge_ts, payload)
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(bad_ts)
        self.assertIn("timestamp", str(cm.exception))

    def test_rejects_corrupted_payload(self):
        checksum, saved, payload = split_export(FIXTURE_1)
        last = payload[-1]
        flip = "A" if last != "A" else "B"
        tampered = "FPTR1:%s:%s:%s" % (checksum, saved, payload[:-1] + flip)
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(tampered)
        self.assertIn("checksum", str(cm.exception))

    def test_rejects_truncated_inputs_even_with_fresh_checksum(self):
        for line in (FIXTURE_1[:-1], FIXTURE_1[:20], FIXTURE_1[:7], "FPTR1:", "FPTR1:xyz"):
            with self.assertRaises(I.ReplayError):
                I.inspect_export(line)
        _, saved, payload = split_export(FIXTURE_1)
        for cut in (1, 2, 4, len(payload) // 2):
            short_payload = payload[:-cut]
            crafted = with_checksum(saved, short_payload)
            with self.assertRaises(I.ReplayError):
                I.inspect_export(crafted)
        # Valid-checksum wrapper around an undecodable compact payload.
        fake = with_checksum("0", "AAAA")
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(fake)
        self.assertIn("compact version", str(cm.exception))

    def test_rejects_noncanonical_base64_trailing_bits(self):
        # Fixture 2 has a 2-character base64 tail; changing its last char makes
        # the unused low bits non-zero (Lua b64decode rejects this).
        _, saved, payload = split_export(FIXTURE_2)
        mutated = payload[:-1] + "B"
        crafted = with_checksum(saved, mutated)
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(crafted)
        self.assertIn("base64", str(cm.exception))
        # Fixture 3 has a 3-character base64 tail with the same constraint.
        _, saved3, payload3 = split_export(FIXTURE_3)
        crafted3 = with_checksum(saved3, payload3[:-1] + "V")
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(crafted3)
        self.assertIn("base64", str(cm.exception))

    def test_rejects_oversized_and_malformed_lines(self):
        huge = "FPTR1:" + "A" * (I.MAX_EXPORT_LENGTH + 10)
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(huge)
        self.assertIn("too long", str(cm.exception))
        padded = FIXTURE_1 + " " * I.MAX_EXPORT_LENGTH
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(padded)
        self.assertIn("too long", str(cm.exception))
        big_payload = "FPTR1:00000000:0:" + "A" * (I.MAX_EXPORT_PAYLOAD + 1)
        with self.assertRaises(I.ReplayError) as cm:
            I.inspect_export(big_payload)
        self.assertIn("too long", str(cm.exception))
        for bad in ("", "   ", "not-a-replay", "FPTR1:xyz", "FPTR1:ABCDEF12:0:AAAA",
                    "FPTR1:f7a493b9:1790000000:AtEQ!!!",
                    FIXTURE_1 + ":extra"):
            with self.assertRaises(I.ReplayError):
                I.inspect_export(bad)

    # ------------------------------------------------------------------ CLI
    def _run(self, *args, stdin_text=None):
        return subprocess.run(
            [sys.executable, str(SCRIPT)] + list(args),
            input=stdin_text,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=30,
        )

    def test_cli_human_and_json_output(self):
        proc = self._run(FIXTURE_1)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        out = proc.stdout
        for needle in ("Valid FPTR1 replay export", "Checksum: f7a493b9",
                       "Stage 2 - Water Magus", "MarisaB", "Hard (2)",
                       "Seed: 4660", "Ticks: 32", "Export Slot",
                       "Score: 123,450", "practice=no", "tick 5: mask 32 [shoot]",
                       "Dialogue advances: 2"):
            self.assertIn(needle, out)
        self.assertEqual(proc.stderr, "")

        proc = self._run("--json", FIXTURE_2)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertTrue(data["valid"])
        self.assertEqual(data["stage"], 1)
        self.assertEqual(data["campaign_seeds"], [111, 222, 333])
        self.assertEqual(data["input_runs"][0]["buttons"], ["bomb"])
        self.assertEqual(data["checksum"], "5a168c5e")

    def test_cli_stdin(self):
        proc = self._run("-", stdin_text=FIXTURE_3 + "\n")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("Stage 3 - Scarlet Land", proc.stdout)
        self.assertIn("continues=2", proc.stdout)
        proc = self._run("--json", "-", stdin_text=FIXTURE_3 + "\r\n")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertTrue(data["practice"])
        self.assertEqual(data["continues"], 2)

    def test_cli_rejections_exit_one(self):
        # Invalid usage.
        for args in ((), ("--bogus", FIXTURE_1), (FIXTURE_1, FIXTURE_2)):
            proc = self._run(*args)
            self.assertEqual(proc.returncode, 1, args)
            self.assertIn("usage:", proc.stderr)
        # Engine help is exit 0.
        proc = self._run("--help")
        self.assertEqual(proc.returncode, 0)
        self.assertIn("usage:", proc.stdout)

        # Corrupted inputs fail human mode with a clear message on stderr.
        checksum, saved, payload = split_export(FIXTURE_1)
        bad_checksum = FIXTURE_1.replace("FPTR1:f7a493b9:", "FPTR1:f7a493b8:")
        bad_timestamp = with_checksum("1000000000000001", payload)
        bad_payload = "FPTR1:%s:%s:%s" % (
            checksum, saved, payload[:-1] + ("B" if payload[-1] != "B" else "A"))
        cases = [
            ("checksum", bad_checksum),
            ("timestamp", bad_timestamp),
            ("checksum", bad_payload),
            ("too long", "FPTR1:" + "A" * (I.MAX_EXPORT_LENGTH + 5)),
            ("malformed", "FPTR1:bad"),
        ]
        for needle, line in cases:
            proc = self._run(line)
            self.assertEqual(proc.returncode, 1, needle)
            self.assertEqual(proc.stdout, "", needle)
            self.assertIn(needle, proc.stderr.lower(), needle)
            self.assertIn("invalid replay export", proc.stderr.lower(), needle)

        # --json errors stay machine-readable and exit 1.
        proc = self._run("--json", bad_checksum)
        self.assertEqual(proc.returncode, 1)
        data = json.loads(proc.stdout)
        self.assertFalse(data["valid"])
        self.assertIn("checksum", data["error"])
        self.assertEqual(proc.stderr, "")

        # Empty stdin rejects cleanly.
        proc = self._run("-", stdin_text="")
        self.assertEqual(proc.returncode, 1)
        self.assertIn("empty", proc.stderr.lower())


if __name__ == "__main__":
    suite = unittest.TestLoader().loadTestsFromTestCase(InspectReplayTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if result.wasSuccessful():
        print("ALL OK: inspect_replay")
        sys.exit(0)
    sys.exit(1)
