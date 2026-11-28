#!/usr/bin/env python3
"""Summarize an `xctrace export` of the `time-profile` table.

Usage:
  xcrun xctrace export --input X.trace \
    --xpath '/trace-toc/run[1]/data/table[@schema="time-profile"]' > tp.xml
  python3 analyze_time_profile.py tp.xml [needle ...]

Prints main-thread CPU time (1 sample = 1 ms), and for each needle the main-thread time spent
in any stack containing that symbol substring. Also the heaviest leaf-adjacent app symbols.
"""
import sys
import xml.etree.ElementTree as ET
from collections import Counter


def main():
    path = sys.argv[1]
    needles = sys.argv[2:] or ["glowImage", "CIContext"]
    root = ET.parse(path).getroot()
    frames = {}
    threads = {}
    weights = {}
    main_ms = 0.0
    total_ms = 0.0
    needle_ms = Counter()
    top_app = Counter()

    def frame_name(fr):
        i = fr.get("id")
        if i is not None:
            frames[i] = fr.get("name", "")
            return frames[i]
        return frames.get(fr.get("ref"), "")

    for row in root.iter("row"):
        th = row.find("thread")
        if th is not None:
            if th.get("id"):
                threads[th.get("id")] = th.get("fmt", "")
            tname = threads.get(th.get("id") or th.get("ref"), "")
        else:
            tname = ""
        w = row.find("weight")
        if w is not None:
            if w.get("id"):
                weights[w.get("id")] = int(w.text)
            wt = weights.get(w.get("id") or w.get("ref"), 1_000_000)
        else:
            wt = 1_000_000
        ms = wt / 1e6
        bt = row.find("backtrace")
        names = [frame_name(f) for f in bt.iter("frame")] if bt is not None else []
        total_ms += ms
        if not tname.startswith("Main Thread"):
            continue
        main_ms += ms
        for n in needles:
            if any(n in x for x in names):
                needle_ms[n] += ms
        for x in names:
            if "FeatureLibrary" in x or "Cadence" in x:
                top_app[x] += ms
                break

    print(f"all-thread CPU: {total_ms:.0f} ms | main-thread CPU: {main_ms:.0f} ms")
    for n in needles:
        print(f"main-thread ms in stacks containing '{n}': {needle_ms[n]:.0f}")
    print("heaviest app frames on main thread (innermost app frame):")
    for name, ms in top_app.most_common(6):
        print(f"  {ms:6.0f} ms  {name[:110]}")


if __name__ == "__main__":
    main()
