"""Compares the two runs of test/compare.sh. usage: compare.py DIR"""
import json
import os
import sys

d = sys.argv[1]


def retained(name):
    out = {}
    for line in open(os.path.join(d, name + ".retained"), encoding="utf-8"):
        topic, _, value = line.rstrip("\n").partition(" ")
        out[topic] = json.loads(value) if topic.endswith("/config") else value
    return out


def radio(name):
    return [line.strip() for line in open(os.path.join(d, name + ".radio"))]


ok = True
py, go = retained("py"), retained("go")
for t in sorted(set(py) | set(go)):
    if py.get(t) != go.get(t):
        ok = False
        print(f"MQTT {t}:\n  python: {py.get(t)!r}\n  go:     {go.get(t)!r}")
rp, rg = radio("py"), radio("go")
if rp != rg:
    ok = False
    import difflib
    print("radio commands differ:")
    print("\n".join(difflib.unified_diff(rp, rg, "python", "go", lineterm="", n=1)))
# What "Keep on BT audio" must do in compare.sh's steps: put FM back, select once on connect, leave AM.
want = ["06 14", "03 02", "06 14", "06 14", "03 01"]
got = [line.split("[")[1].rstrip("]") for line in rg if line.startswith("11 01 ")]
if got != want:
    ok = False
    print(f"source selects: {got}, want {want}")
print(f"{len(py)} retained topics, {len(rp)} radio commands each:", "SAME" if ok else "DIFFERENT OR WRONG")
for k in ("volume", "volume_percent", "fader", "balance", "eq_preset", "eq_band_03", "eq_band_05", "loudness",
          "bass_boost", "bass_extend", "source", "tuner", "rds", "title", "artist", "remote_link", "keep_bt", "connected"):
    print(f"  {k:15} {go.get('jvc2mqtt/jvc_radio/' + k)!r}")
sys.exit(0 if ok else 1)
