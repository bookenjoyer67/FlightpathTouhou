#!/usr/bin/env python3
"""Compare a Flightpath Touhou Lua trace against a headless th06 oracle trace.

Trace format: JSONL emitted by N0zoM1z0/th06-headless (--trace) and by
tools/lua_oracle_trace.lua. The comparator checks the fields relevant to the
current porting slice and reports the first divergence per field, with float
tolerance for player coordinates.

Usage:
  python3 tools/oracle_compare.py ORACLE.jsonl LUA.jsonl [--max-tick N]
      [--fields player,state,lives,bombs,score,power,rng_seed,rng_generation,input]
      [--tolerance 0.01] [--known rng_seed=248,rng_generation=248]
Exit status 0 when all compared fields match (known divergences are reported
separately and do not fail the comparison).
"""
import argparse
import json
import sys


def load(path):
    rows = []
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line:
                rows.append(json.loads(line))
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("oracle")
    ap.add_argument("lua")
    ap.add_argument("--max-tick", type=int, default=0)
    ap.add_argument("--fields", default="player,state,input,lives,bombs,score,power,rng_seed,rng_generation,items,bullets,lasers")
    ap.add_argument("--tolerance", type=float, default=0.01)
    ap.add_argument("--known", default="", help="comma-separated field=tick where divergence is expected from that tick on")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    fields = [f.strip() for f in args.fields.split(",") if f.strip()]
    known = {}
    for item in args.known.split(","):
        if "=" in item:
            name, tick = item.split("=", 1)
            known[name.strip()] = int(tick)

    oracle = load(args.oracle)
    lua = load(args.lua)
    if args.max_tick:
        oracle = [r for r in oracle if r["tick"] <= args.max_tick]
        lua = [r for r in lua if r["tick"] <= args.max_tick]

    problems = []
    findings = []
    if not oracle or not lua:
        print("compare: empty trace (%d oracle rows, %d lua rows)" % (len(oracle), len(lua)))
        return 2

    common = min(len(oracle), len(lua))
    if len(oracle) != len(lua):
        # A shorter trace is only acceptable when the oracle stopped early for a
        # terminal reason; flag it otherwise.
        short = "oracle" if len(oracle) < len(lua) else "lua"
        last_reason = oracle[-1].get("terminal_reason") if oracle else None
        msg = "row count differs: oracle=%d lua=%d (shorter=%s, oracle terminal=%s)" % (
            len(oracle), len(lua), short, last_reason)
        if short == "oracle" and last_reason:
            findings.append(msg)
        else:
            problems.append(msg)

    max_pos_err = 0.0
    for i in range(common):
        o, l = oracle[i], lua[i]
        if o.get("tick") != l.get("tick"):
            problems.append("tick mismatch at row %d: oracle=%s lua=%s" % (i + 1, o.get("tick"), l.get("tick")))
            break
        tick = o["tick"]
        for field in fields:
            if field == "player":
                for axis in ("x", "y"):
                    ov = o.get("player", {}).get(axis)
                    lv = l.get("player", {}).get(axis)
                    if ov is None or lv is None:
                        continue
                    err = abs(ov - lv)
                    if err > max_pos_err:
                        max_pos_err = err
                    if err > args.tolerance:
                        problems.append("player.%s diverged at tick %d: oracle=%r lua=%r (err %g)" % (
                            axis, tick, ov, lv, err))
            elif field == "state":
                ov = o.get("player", {}).get("state")
                lv = l.get("player", {}).get("state")
                if ov != lv:
                    problems.append("player.state diverged at tick %d: oracle=%r lua=%r" % (tick, ov, lv))
            elif field in ("items", "bullets", "lasers"):
                ov = o.get(field)
                lv = l.get(field)
                if not isinstance(ov, list) or not isinstance(lv, list):
                    continue
                if len(ov) != len(lv):
                    problems.append("%s count diverged at tick %d: oracle=%d lua=%d" % (
                        field, tick, len(ov), len(lv)))
                    continue
                for idx, (a, b) in enumerate(zip(ov, lv)):
                    if field == "items":
                        if a.get("type") != b.get("type") or a.get("state") != b.get("state"):
                            problems.append("items[%d] type/state diverged at tick %d: oracle=%r lua=%r" % (
                                idx, tick, a, b))
                            break
                        if abs(a.get("x", 0) - b.get("x", 0)) > args.tolerance or \
                                abs(a.get("y", 0) - b.get("y", 0)) > args.tolerance:
                            problems.append("items[%d] position diverged at tick %d: oracle=%r lua=%r" % (
                                idx, tick, a, b))
                            break
                    elif field == "bullets":
                        if a.get("state") != b.get("state"):
                            problems.append("bullets[%d] state diverged at tick %d: oracle=%r lua=%r" % (
                                idx, tick, a, b))
                            break
                        if any(abs(a.get(k, 0) - b.get(k, 0)) > args.tolerance for k in ("x", "y")) or \
                                any(abs(a.get(k, 0) - b.get(k, 0)) > args.tolerance for k in ("vx", "vy")):
                            problems.append("bullets[%d] position/velocity diverged at tick %d: oracle=%r lua=%r" % (
                                idx, tick, a, b))
                            break
                    else:
                        if a.get("state") != b.get("state"):
                            problems.append("lasers[%d] state diverged at tick %d: oracle=%r lua=%r" % (
                                idx, tick, a, b))
                            break
                        if any(abs(a.get(k, 0) - b.get(k, 0)) > args.tolerance for k in
                               ("x", "y", "angle", "start", "end", "width")):
                            problems.append("lasers[%d] field diverged at tick %d: oracle=%r lua=%r" % (
                                idx, tick, a, b))
                            break
            else:
                ov = o.get(field)
                lv = l.get(field)
                if ov != lv:
                    msg = "%s diverged at tick %d: oracle=%r lua=%r" % (field, tick, ov, lv)
                    k = known.get(field) or known.get("player.state" if field == "state" else "")
                    if k is not None and tick >= k:
                        if len(findings) < 20:
                            findings.append("known " + msg)
                    else:
                        problems.append(msg)

    if not args.quiet:
        if findings:
            print("known/expected divergences:")
            for f in findings[:20]:
                print("  " + f)
            if len(findings) > 20:
                print("  ... (%d more)" % (len(findings) - 20))
        print("compared %d rows, max player coordinate error %.6g" % (common, max_pos_err))
    if problems:
        print("DIVERGENCES (%d):" % len(problems))
        for p in problems[:20]:
            print("  " + p)
        if len(problems) > 20:
            print("  ... (%d more)" % (len(problems) - 20))
        return 1
    if not args.quiet:
        print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
