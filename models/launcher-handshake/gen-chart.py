#!/usr/bin/env python3
"""Project LauncherHandshake.tla for the chart: a chart is readable only at a
few dozen states, so the copy drops kill -9 and the attacker plant actions.
The TLC verdicts still stand on the full spec; this copy only draws the flow.

usage: gen-chart.py          write LauncherHandshakeChart.tla
       gen-chart.py --check  say whether it differs
"""
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
BASE = (HERE / "LauncherHandshake.tla").read_text()

HEAD = "\\* A model of the Rex view launcher handshake as s10 fixes it:"
EDITS = [
    ("MODULE LauncherHandshake ---", "MODULE LauncherHandshakeChart ---"),
    (HEAD, "\\* Chart-only projection of LauncherHandshake: 2 actors, no kill -9,\n\\* no attacker plants."),
    ("       \\/ BootstrapRun \\/ Cleanup(g) \\/ Kill9(g)\n  \\/ PlantLauncherLink\n  \\/ PlantTmpLink",
     "       \\/ BootstrapRun \\/ Cleanup(g)"),
]


def build():
    src = BASE
    for old, new in EDITS:
        if src.count(old) != 1:
            raise SystemExit(f"projection: replacement matches {src.count(old)} times: {old[:80]}")
        src = src.replace(old, new, 1)
    return src


if __name__ == "__main__":
    out = HERE / "LauncherHandshakeChart.tla"
    new = build()
    if "--check" in sys.argv:
        print("same" if out.exists() and out.read_text() == new else "would change")
    else:
        out.write_text(new)
        print(f"wrote {out.name}")
