#!/usr/bin/env python3
"""Generate the broken variants from LauncherHandshake.tla.

Each break is a precondition swap or a removed command, never a new step; the
module name follows the file name, as TLA+ requires. Run from anywhere: paths
resolve from this file."""
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
BASE = (HERE / "LauncherHandshake.tla").read_text()
HEAD = (
    "\\* A model of the Rex view launcher handshake as s10 fixes it:"
)
if HEAD not in BASE:
    sys.exit("LauncherHandshake.tla: base header line moved; update HEAD")


def write(name, why, pairs):
    s = BASE.replace(
        "MODULE LauncherHandshake ---", "MODULE %s ---" % name
    )
    s = s.replace(HEAD, "\\* %s" % why, 1)
    for old, new in pairs:
        if old not in s:
            sys.exit("%s: patch target missing:\n%s" % (name, old))
        s = s.replace(old, new, 1)
    (HERE / (name + ".tla")).write_text(s)


# Today's code (the pre-fix tree): no remove before open, [ -f ] only (a symlink
# runs), a predictable temp name written with ">", no self-delete.
NO_REMOVE = (
    """  /\\ launcher' = Absent
  /\\ tmp' = [n \\in TmpNames |-> Absent]
  /\\ phase' = [phase EXCEPT ![g] = "removed"]""",
    """  /\\ launcher' = launcher
  /\\ tmp' = tmp
  /\\ phase' = [phase EXCEPT ![g] = "removed"]""",
)

NO_CHECK = (
    """  /\\ boot = "wait"
  /\\ IsRunFile(launcher)
  /\\ ran' = RunGen(launcher)""",
    """  /\\ boot = "wait"
  /\\ launcher.kind \\in {"file", "link"}
  /\\ ran' = IF launcher.kind = "file" THEN RunGen(launcher) ELSE RanLink""",
)

PREDICTABLE = (
    """StartTmp(g) ==
  \\E n \\in TmpNames :
    /\\ phase[g] = "opened"
    /\\ tmp[n] = Absent
    /\\ tmpname' = [tmpname EXCEPT ![g] = n]
    /\\ tmp' = [tmp EXCEPT ![n] = File(g)]
    /\\ phase' = [phase EXCEPT ![g] = "wrote"]
    /\\ UNCHANGED <<boot, bgen, ran, launcher, followed>>""",
    """StartTmp(g) ==
  /\\ phase[g] = "opened"
  /\\ tmpname' = [tmpname EXCEPT ![g] = FixedName]
  /\\ \\/ /\\ tmp[FixedName].kind = "link"
        /\\ followed' = TRUE
        /\\ tmp' = tmp
     \\/ /\\ tmp[FixedName].kind # "link"
        /\\ followed' = followed
        /\\ tmp' = [tmp EXCEPT ![FixedName] = File(g)]
  /\\ phase' = [phase EXCEPT ![g] = "wrote"]
  /\\ UNCHANGED <<boot, bgen, ran, launcher>>""",
)

NO_SELF_DELETE = (
    """  /\\ ran' = IF launcher.kind = "file" THEN RunGen(launcher) ELSE RanLink
  /\\ launcher' = Absent
  /\\ boot' = "ran\"""",
    """  /\\ ran' = IF launcher.kind = "file" THEN RunGen(launcher) ELSE RanLink
  /\\ launcher' = launcher
  /\\ boot' = "ran\"""",
)

NO_CLEANUP = (
    """Cleanup(g) ==
  /\\ phase[g] \\in {"removed", "opened", "wrote", "published"}
  /\\ launcher' = Absent
  /\\ tmp' = [n \\in TmpNames |-> Absent]
  /\\ boot' = IF bgen = g THEN "gone" ELSE boot""",
    """Cleanup(g) ==
  /\\ phase[g] \\in {"removed", "opened", "wrote", "published"}
  /\\ launcher' = launcher
  /\\ tmp' = tmp
  /\\ boot' = IF bgen = g THEN "gone" ELSE boot""",
)

RAN_LINK = (
    "RunGen(f)   == f.gen",
    "RunGen(f)   == f.gen\nRanLink == 99  \\* the bootstrap executed a symlink, not a run's file",
)

write(
    "LauncherHandshakeNoRemove",
    "BROKEN VARIANT: view_rex_open does not rm the launcher before window new, "
    "so a leftover file runs at once.",
    [NO_REMOVE],
)

write(
    "LauncherHandshakeNoRegularCheck",
    "BROKEN VARIANT: the bootstrap runs [ -f ] only, so a planted symlink runs.",
    [RAN_LINK, NO_CHECK],
)

write(
    "LauncherHandshakePredictableTmp",
    "BROKEN VARIANT: a fixed temp name written with > follows a planted symlink.",
    [PREDICTABLE],
)

write(
    "LauncherHandshakeNoCleanup",
    "BROKEN VARIANT: cleanup leaves the launcher and its temp behind.",
    [NO_CLEANUP],
)

write(
    "LauncherHandshakeToday",
    "BROKEN VARIANT: today's code before s10: no remove, no regular-file check, "
    "a predictable temp written with >, no self-delete.",
    [NO_REMOVE, RAN_LINK, NO_CHECK, PREDICTABLE, NO_SELF_DELETE],
)
