------------------------------ MODULE LauncherHandshakeToday ------------------------------
\* BROKEN VARIANT: today's code before s10: no remove, no regular-file check, a predictable temp written with >, no self-delete.
\*   view_rex_open   rm -f the launcher path and its temp siblings, then window new
\*   view_rex_start  write a fresh mktemp temp, chmod, mv it to <id>.launch
\*   bootstrap       wait for a regular non-symlink file, exec it; line 2 rm -f "$0"
\*   bin/spawn       drop_launch at exit: rm the launcher and <id>.launch.tmp.*
\*
\* One model action = one command block a reviewer can open in bin/view-rex or
\* bin/spawn. The model's "generation" tags the launcher a run wrote so the
\* bootstrap's choice can be judged; the code does not print a generation.
\*
\* Promise, one sentence: a Rex window runs only the launcher that THIS run's
\* view_rex_start wrote, and no launcher file outlives a clean run.
\*
\* Invariants:
\*  (I1) A bootstrap never executes a file with another generation or a symlink.
\*       INVARIANT BootstrapRunsOwnGeneration
\*  (I2) After spawn's cleanup the launcher path and that run's temp are gone.
\*       INVARIANT NoLauncherAfterCleanRun
\*  (I3) A start's temp write never follows a pre-planted symlink.
\*       INVARIANT TempNeverFollowsSymlink
\*
\* Code map (bin/view-rex and bin/spawn in this repo; s10's lines marked NEW):
\*  view_rex_open rm      view_rex_open, before window new   OpenRemove   (NEW)
\*  window new            bin/view-rex:56                    OpenWindow
\*  bootstrap wait+exec   bin/view-rex:35                    BootstrapRun
\*  launcher line 2       rm -f -- "$0"                      (NEW; part of BootstrapRun)
\*  temp write            bin/view-rex:71-79                 StartTmp
\*  chmod + mv            bin/view-rex:80-81                 StartPublish
\*  drop_launch           bin/spawn:449, called at :479      Cleanup
\*  window close          bin/spawn:477                      (part of Cleanup)
\*  process death         any kill -9 (no EXIT trap)         Kill9
\*  planted symlinks      write access to the run dir        PlantLauncherLink, PlantTmpLink
\* -------------------------------------------------------------------------
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS Generations, TmpNames, FixedName, NoGen, Inits

VARIABLES phase, boot, bgen, ran, launcher, tmp, tmpname, followed

vars == <<phase, boot, bgen, ran, launcher, tmp, tmpname, followed>>

\* Two runs of the same id are serialized: bin/spawn's claim_id refuses a second
\* live spawn, so run 2 starts only after run 1 is clean or dead.
Preceded(g) == \A h \in Generations : h < g => phase[h] \in {"clean", "dead"}

Absent   == [kind |-> "absent", gen |-> NoGen]
Link(g)  == [kind |-> "link",   gen |-> g]
File(g)  == [kind |-> "file",   gen |-> g]
TmpLink  == Link(NoGen)

IsRunFile(f) == f.kind = "file"
RunGen(f)   == f.gen
RanLink == 99  \* the bootstrap executed a symlink, not a run's file

\* -------------------------------------------------------------------------
\* Initial states. The launcher path may hold a leftover file from an earlier
\* killed run (tag 0, no live run), a planted symlink, or nothing; a temp
\* symlink may already sit at the predictable name.
InitBase ==
  /\ phase   = [g \in Generations |-> "idle"]
  /\ boot    = "none"
  /\ bgen    = NoGen
  /\ ran     = NoGen
  /\ tmpname = [g \in Generations |-> NoGen]
  /\ followed = FALSE

InitClean ==
  /\ launcher = Absent
  /\ tmp = [n \in TmpNames |-> Absent]

InitStale ==
  /\ launcher = File(0)
  /\ tmp = [n \in TmpNames |-> Absent]

InitLauncherLink ==
  /\ launcher = Link(0)
  /\ tmp = [n \in TmpNames |-> Absent]

InitTmpLink ==
  /\ launcher = Absent
  /\ tmp = [n \in TmpNames |-> IF n = FixedName THEN TmpLink ELSE Absent]

Init ==
  /\ InitBase
  /\ \/ ("clean" \in Inits /\ InitClean)
     \/ ("stale" \in Inits /\ InitStale)
     \/ ("launcherlink" \in Inits /\ InitLauncherLink)
     \/ ("tmplink" \in Inits /\ InitTmpLink)

\* -------------------------------------------------------------------------
\* view_rex_open at the NEW rm -f, before window new: the launcher path and
\* its temp siblings are gone before any window can see them.
OpenRemove(g) ==
  /\ phase[g] = "idle"
  /\ Preceded(g)
  /\ launcher' = launcher
  /\ tmp' = tmp
  /\ phase' = [phase EXCEPT ![g] = "removed"]
  /\ UNCHANGED <<boot, bgen, ran, tmpname, followed>>

\* bin/view-rex:56 window new: a fresh bootstrap waits for this run's launcher.
\* A window left by a killed run is not tracked: see the exclusions.
OpenWindow(g) ==
  /\ phase[g] = "removed"
  /\ boot' = "wait"
  /\ bgen' = g
  /\ ran' = NoGen
  /\ phase' = [phase EXCEPT ![g] = "opened"]
  /\ UNCHANGED <<launcher, tmp, tmpname, followed>>

\* bin/view-rex:71-79 under umask 077: mktemp picks a fresh name (O_EXCL), so a
\* pre-planted symlink is never the name written.
StartTmp(g) ==
  /\ phase[g] = "opened"
  /\ tmpname' = [tmpname EXCEPT ![g] = FixedName]
  /\ \/ /\ tmp[FixedName].kind = "link"
        /\ followed' = TRUE
        /\ tmp' = tmp
     \/ /\ tmp[FixedName].kind # "link"
        /\ followed' = followed
        /\ tmp' = [tmp EXCEPT ![FixedName] = File(g)]
  /\ phase' = [phase EXCEPT ![g] = "wrote"]
  /\ UNCHANGED <<boot, bgen, ran, launcher>>

\* bin/view-rex:80-81: chmod the private temp, then mv -f it to the launcher.
\* A successful chmod + mv is one publish step; the failure path removes the
\* temp and returns, which never publishes a launcher.
TmpAt(n) == IF n \in TmpNames THEN tmp[n] ELSE Absent
StartPublish(g) ==
  LET n == tmpname[g] IN
  /\ phase[g] = "wrote"
  /\ n \in TmpNames
  /\ \/ /\ TmpAt(n) = File(g)
        /\ launcher' = File(g)
     \/ /\ TmpAt(n).kind = "link"
        /\ launcher' = Link(g)
  /\ tmp' = [tmp EXCEPT ![n] = Absent]
  /\ phase' = [phase EXCEPT ![g] = "published"]
  /\ UNCHANGED <<boot, bgen, ran, tmpname, followed>>

\* bin/view-rex:35: wait, then run a regular non-symlink file. The launcher's
\* line 2 deletes itself once read, so the file does not outlive the read.
BootstrapRun ==
  /\ boot = "wait"
  /\ launcher.kind \in {"file", "link"}
  /\ ran' = IF launcher.kind = "file" THEN RunGen(launcher) ELSE RanLink
  /\ launcher' = launcher
  /\ boot' = "ran"
  /\ UNCHANGED <<phase, bgen, tmp, tmpname, followed>>

\* bin/spawn:477 closes the window and :479 drop_launch removes the launcher and
\* its temp siblings on every ordinary exit path.
Cleanup(g) ==
  /\ phase[g] \in {"removed", "opened", "wrote", "published"}
  /\ launcher' = Absent
  /\ tmp' = [n \in TmpNames |-> Absent]
  /\ boot' = IF bgen = g THEN "gone" ELSE boot
  /\ phase' = [phase EXCEPT ![g] = "clean"]
  /\ UNCHANGED <<bgen, ran, tmpname, followed>>

\* kill -9 at any step: no trap runs, so no cleanup and no window close.
Kill9(g) ==
  /\ phase[g] \in {"idle", "removed", "opened", "wrote", "published"}
  /\ phase' = [phase EXCEPT ![g] = "dead"]
  /\ boot' = IF bgen = g THEN "gone" ELSE boot
  /\ UNCHANGED <<launcher, tmp, tmpname, bgen, ran, followed>>

\* An attacker with write access to the run dir plants a symlink at the launcher
\* path after open and before start. [ ! -L "$1" ] is the guard; a regular file
\* planted there is the unpreventable case listed in the exclusions.
PlantLauncherLink ==
  \E g \in Generations :
    /\ phase[g] = "opened"
    /\ launcher = Absent
    /\ launcher' = Link(g)
    /\ UNCHANGED <<phase, boot, bgen, ran, tmp, tmpname, followed>>

\* The same attacker plants a symlink at the predictable temp name. mktemp picks
\* another name; a plain "> $tmp" with a fixed name follows the link.
PlantTmpLink ==
  /\ tmp[FixedName] = Absent
  /\ tmp' = [tmp EXCEPT ![FixedName] = TmpLink]
  /\ UNCHANGED <<phase, boot, bgen, ran, launcher, tmpname, followed>>

Next ==
  \/ \E g \in Generations :
       OpenRemove(g) \/ OpenWindow(g) \/ StartTmp(g) \/ StartPublish(g)
       \/ BootstrapRun \/ Cleanup(g) \/ Kill9(g)
  \/ PlantLauncherLink
  \/ PlantTmpLink

Spec == Init /\ [][Next]_vars

\* -------------------------------------------------------------------------
\* I1: the bootstrap of the current window runs only a file this run's start
\* wrote, never a stale generation and never a symlink (a symlink run is 99).
BootstrapRunsOwnGeneration ==
  ran = NoGen \/ (\E g \in Generations : ran = g /\ bgen = g)

\* I2: once a run is clean, its launcher and its temp are gone. A later run's
\* launcher is allowed, because that run has not cleaned yet.
NoLauncherAfterCleanRun ==
  \A g \in Generations :
    phase[g] = "clean" =>
      /\ \/ launcher = Absent
         \/ (\E h \in Generations : h # g /\ phase[h] # "clean"
              /\ (launcher = File(h) \/ launcher = Link(h)))
      /\ \A n \in TmpNames : tmp[n] # File(g)

\* I3: no temp write followed a pre-planted symlink.
TempNeverFollowsSymlink ==
  followed = FALSE
==============================================================================
