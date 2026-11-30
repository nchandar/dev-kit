# Launcher handshake model (bin/view-rex + bin/spawn)

TLA+ model of the Rex view launcher handshake as `s10` fixes it: `view_rex_open`
removes the launcher path before the window exists, `view_rex_start` publishes a
fresh `mktemp` file, the window bootstrap runs only a regular non-symlink file
and the file deletes itself once read, and `drop_launch` removes the launcher
and its temp siblings on every ordinary exit.

Code under test at the sync commit: `bin/view-rex:38` (bootstrap), `:61`
(window new), `:71-89` (start), `bin/spawn:470` (drop_launch), `:504-506`
(cleanup order). The sync commit now carries `s10`'s fix; the replay reproduces
the stale-launcher trace on the real function and passes on this tree.

## Promise

A Rex window runs only the launcher that THIS run's `view_rex_start` wrote, and
no launcher file outlives a clean run. If it breaks, a stale or leftover
launcher from a killed or earlier run executes at once with the old env and the
worker's skip-permissions flags.

| # | Promise, one sentence | INVARIANT |
|---|---|---|
| I1 | A window bootstrap never executes a file with another run's generation or a symlink. | `BootstrapRunsOwnGeneration` |
| I2 | After spawn's cleanup the launcher path and that run's temp file are gone. | `NoLauncherAfterCleanRun` |
| I3 | A start's temp write never follows a pre-planted symlink. | `TempNeverFollowsSymlink` |

The code does not carry a generation number: the model's "generation" is the
run that wrote the file, used to judge what the bootstrap executed. The fixed
protocol gets I1 from ordering (remove before the window, publish only after),
not from a token.

## One model action = one code step

| Code at the sync commit | Action |
|---|---|
| `view_rex_open` `rm -f -- "$launcher" "$launcher".tmp.*` before `window new` (`bin/view-rex:37`) | `OpenRemove` |
| `bin/view-rex:61` `rex ... window new` (bootstrap string at `:38`) | `OpenWindow` |
| `bin/view-rex:78` temp write (`mktemp` under `umask 077`) | `StartTmp` |
| `bin/view-rex:87-88` `chmod` + `mv -f` (one publish block; see exclusions) | `StartPublish` |
| `bin/view-rex:38` wait, `[ -f ] [ ! -L ]`, `exec sh`; launcher line 2 `rm -f -- "$0"` (`:81`) | `BootstrapRun` |
| `bin/spawn:504` window close + `:506` `drop_launch` | `Cleanup` |
| any `kill -9` of spawn (no EXIT trap) | `Kill9` |
| an attacker plants a symlink in the run dir | `PlantLauncherLink`, `PlantTmpLink` |

Two runs of the same id are ordered: `bin/spawn`'s `claim_id` refuses a second
live spawn, so run 2 opens only after run 1 is clean or dead.

## Run

```sh
./run.sh   # every cfg below, one line each; exits 1 on a mismatch
java -XX:+UseParallelGC -cp "${TLA2TOOLS:-$HOME/.local/share/tla/tla2tools.jar}" \
  tlc2.TLC -deadlock -workers 4 -config LauncherHandshake-3actors.cfg LauncherHandshake.tla
```

| cfg | spec | expected TLC line |
|---|---|---|
| LauncherHandshake-2actors.cfg (one spawn + bootstrap) | LauncherHandshake | `Model checking completed. No error has been found.` |
| LauncherHandshake-3actors.cfg (two spawns + bootstrap) | LauncherHandshake | `Model checking completed. No error has been found.` |
| LauncherHandshakeChart.cfg | LauncherHandshakeChart | `Model checking completed. No error has been found.` |
| broken-NoRemove-2actors.cfg | LauncherHandshakeNoRemove | `Error: Invariant BootstrapRunsOwnGeneration is violated.` |
| broken-NoRemove-respawn-3actors.cfg | LauncherHandshakeNoRemove | `Error: Invariant BootstrapRunsOwnGeneration is violated.` |
| broken-NoRegularCheck-2actors.cfg | LauncherHandshakeNoRegularCheck | `Error: Invariant BootstrapRunsOwnGeneration is violated.` |
| broken-PredictableTmp-2actors.cfg | LauncherHandshakePredictableTmp | `Error: Invariant TempNeverFollowsSymlink is violated.` |
| broken-NoCleanup-2actors.cfg | LauncherHandshakeNoCleanup | `Error: Invariant NoLauncherAfterCleanRun is violated.` |
| today-stale-2actors.cfg, today-3actors.cfg | LauncherHandshakeToday | `Error: Invariant BootstrapRunsOwnGeneration is violated.` |
| today-temp-2actors.cfg | LauncherHandshakeToday | `Error: Invariant TempNeverFollowsSymlink is violated.` |

The clean runs are 82 and 762 distinct states. `gen-variants.py` writes the
broken copies from `LauncherHandshake.tla`; `gen-chart.py` writes the chart
projection, which drops `Kill9` and the plant actions.

## The broken variants and the rule each proves

| Variant | Removed or reordered mechanism | Failing rule |
|---|---|---|
| `LauncherHandshakeNoRemove` | no `rm -f` before `window new` | `BootstrapRunsOwnGeneration` (a leftover gen 1 file runs in run 2) |
| `LauncherHandshakeNoRegularCheck` | no `[ ! -L ]` in the bootstrap | `BootstrapRunsOwnGeneration` (`ran=99`: a symlink ran) |
| `LauncherHandshakePredictableTmp` | fixed temp name written with `>` | `TempNeverFollowsSymlink` (`followed=TRUE`) |
| `LauncherHandshakeNoCleanup` | cleanup keeps the launcher and temp | `NoLauncherAfterCleanRun` (the temp outlives `wrote`) |
| `LauncherHandshakeToday` | all of the above, no self-delete | both launch rules; `today-stale-*` and `today-temp-*` name each |

Shortest traces from the logs:

```
broken-NoRemove-respawn-3actors (state 9)
  OpenRemove, OpenWindow, StartTmp, StartPublish  -> launcher gen 1
  Kill9                                           -> launcher gen 1 stays
  OpenRemove, OpenWindow                          -> bgen 2, launcher gen 1 stays
  BootstrapRun                                    -> ran 1; I1 fails
broken-NoRegularCheck-2actors (state 6)
  PlantLauncherLink -> Link(1); BootstrapRun -> ran 99; I1 fails
broken-PredictableTmp-2actors (state 5)
  PlantTmpLink -> Link at FixedName; StartTmp -> followed TRUE; I3 fails
broken-NoCleanup-2actors (state 5)
  StartTmp -> temp File(1); Cleanup leaves it; phase clean; I2 fails
```

## The finding and the live replay

`replay.sh` sources the real `bin/view-rex` and gives it a stub `rex` that runs
the window command in the background. Run 1 opens a tail view (no launcher
bootstrap), publishes `gen=1` and is treated as `kill -9`; the launcher stays on
disk with no reader, which is the model's stale state. Run 2 opens the same id
in tui mode, then publishes `gen=2`. Run 1 must leave the file unread: after
`s10`'s self-delete, a launcher a bootstrap has read is already gone. No Rex
session and no real CLI are touched; `HOME` is the scratch dir.

```sh
bash replay.sh auto     # this tree: ok; a pre-fix tree: expected-differ
bash replay.sh today    # force the stale expectation
bash replay.sh fixed    # force the clean expectation
VIEW_REX=/path/to/view-rex bash replay.sh fixed   # another copy
```

On this tree (the `s10` fix merged, sync `8ad1d4a`):

```
run 1: gen=1 written, no window to read it
run 2 before start: no run
run 2 after start:  gen=2 arg=a2  <- new if gen=2
RESULT ok: run 2 ran only gen 2
```

With the `rm -f` before `window new` deleted from a scratch copy of
`bin/view-rex`, the same command fails, because run 2's bootstrap runs the
leftover gen 1 file:

```
run 1: gen=1 written, no window to read it
run 2 before start: gen=1 arg=a1  <- stale if gen=1
run 2 after start:  gen=1 arg=a1  <- new if gen=2
RESULT FAIL: stale=1 new=0; want stale=0 new=1
```

The stale run is the model's shortest trace, one action per line. `bash
replay.sh auto` on this tree prints `RESULT ok`, and `coverage.env`'s sync
commit is at HEAD; the break is dropped after the run.

## Chart

```sh
PATH="$HOME/.bun/bin:$PATH" tlachart LauncherHandshakeChart.tla \
  --config LauncherHandshakeChart.cfg --view view.mjs --out chart-2actors
```

At 2 actors TLC reaches 21 states and draws 9 states and 11 arrows; all three
rules hold. The chart is `chart-2actors/chart.mmd` (git-ignored; regenerate it
with the command above). It shows the stale file being removed before the
window, the temp write, the publish, the bootstrap run and the cleanup.

## What the timing exclusions leave out

- Timers: the bootstrap's 60 s give-up (`seq 1 600`, `sleep 0.1`) and the
  `rex --timeout 3s` calls. The model waits without bound; a timeout only means
  no run, never a wrong run.
- `rm` and `mv` are each one atomic step. The fixed `rm -f` may expand to one
  path and one glob; a crash between them is not modelled.
- `chmod` is folded into `StartPublish`: it touches the private temp, which the
  bootstrap never reads, so it changes no interleaving the window can see.
- An attacker who can write a REGULAR file in the run dir after open and before
  start: the protocol cannot tell that file from its own, so it runs. A
  symlink is distinguishable (`[ ! -L ]`) and is modelled; a temp symlink is
  prevented by `mktemp` and modelled.
- A window orphaned by `kill -9` of spawn: the model drops it with its run. A
  real orphan keeps polling, so it could run a later run's launcher too
  (duplicate execution); the protocol has no generation token and does not
  close windows it did not open. Open question for `s10`/a later change.
- Concurrent spawns of the same id: `claim_id` serializes them; the model
  orders the runs. A lowered or shared run dir is not modelled.
- `Cleanup` closes the window and removes the files as one step. The real gap
  can run only the current run's own file, never another generation, because
  the next run opens only after this one is clean.
- The launcher's environment and arguments are opaque; only the path, its
  kind, and which run wrote it are modelled. Pid reuse and filesystem renames
  beyond one `rm`/`mv` are out.
- Three temp names (`TmpNames`) are enough for one planted symlink and one
  fresh `mktemp` name; a real run dir may hold unrelated temp files.

## Coverage

`coverage.env` records the properties, bounds, exclusions and the sync commit
(`8ad1d4a`, the commit this check was last confirmed against). The model and the
replay describe the `s10` protocol in `bin/view-rex` and `bin/spawn`; rerun
`run.sh` and `replay.sh auto` and advance the sync commit whenever those files
change.
