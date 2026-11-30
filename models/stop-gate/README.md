# Stop-gate accept protocol

TLA+ model of the Claude Code Stop hook: the parent may not end its turn while
a worker it spawned is running or its latest run has no accept newer than its
exit row, except that a live host-tracked waiter lets it park the turn until the
waiter exits and wakes it.

Code under test: `bin/stop-gate` as of a5d8c39 (the Rex view backend):
`bin/stop-gate:12,35` (block counter), `:31-33` (reconcile exit: 0 passes and
clears the counter), `:49-64` (hold text), `:65-70` (fail-open and its ledger
row), `:19-30,34` (the tracked-waiter pass), `bin/reconcile:24-34` (`gate_task`:
`:30` running check, `:33` accept newer than the newest exit row), `:47` (a
closed task gates only its running workers), `:59-71` (`--wait` polls until
nothing runs), `bin/spawn:318-320` (respawn guard), `:442-453` (`claim_id`),
`:532-537` (parent record, start row, status running), `:685,692` (timeout
kill), `:717-720` (exit row before status), `:483-491` (killed rows),
`:470-473` (`view_signal`: phase `view`, second word `view-open`, `view-state`,
`view-close`, `view-fail` or `view-notready`), `bin/ledger:176-196` (accept
append).

## Rules

| Rule | Sentence | Code |
|---|---|---|
| StopNeedsAccept (R1) | A final stop without fail-open needs every spawned worker neither running nor never-accepted. | stop-gate:31-33,49-70; reconcile:30,33 |
| StaleAcceptIgnored (R2) | An accept older than the worker's latest start row never counts. | reconcile:33 `ac>ex`; spawn:534 |
| NoFalseBlock (R3) | A finished worker the parent accepted is not reported outstanding. | reconcile:33; spawn:717-720 |
| FailOpenAfterBlocks (R4) | Fail-open only after `MAX` blocks, and only with work outstanding. | stop-gate:31,35,65-70 |
| NoEndTurnWhileRunningOrUnaccepted (R5) | The parent cannot end its turn while a worker runs or its latest run is unaccepted, unless a tracked waiter is live: that stop is parked, not final, and R6 guards it. | stop-gate:31-33; reconcile:30,33 |
| WaiterWakesParent (R6) | A stop that passes under a waiter is never final while work is outstanding: the turn is over only with a live tracked waiter, whose exit re-invokes the parent. | stop-gate:19-30,34; reconcile:59-71 |

`accepted` is `reconcile:33` exactly: the newest accept row is newer than the
newest row that counts as an exit row, and a running worker is outstanding
whatever its accepts (`reconcile:30`).

`stopped` is a final stop. A stop that passes on a live tracked waiter sets
`parked` instead (`stop-gate:34`): the turn is over, the parent is asleep, its
workers keep running, and the host re-invokes the parent when the waiter exits.
R1 and R5 describe the final stop; the waiter pass is their stated exception and
R6 is the promise that replaces it. `waiter` is `tracked` when the host lists the
task in `background_tasks` (`stop-gate:21-30`) and `untracked` for a nohup or
detached waiter, which exits the same way but never wakes the parent.

## Row types (what counts as an exit row)

`reconcile:33` ignores only the second word `nudge` and `scout`; everything
else with phase `spawn` counts: `running` (start, `:534`), `done|failed|timeout|killed`
(`:718`, `:692`, `:483-491`), `isolation-violation` (`:567`), `owns-overlap`
(`:399`), `route-warning` (`:227`). A worker's own accept is now refused by
`bin/ledger:176-196`, so the gate stays a parent decision; the model already
assumes the parent is the only accept writer. The tracked-waiter pass writes no
row and leaves the counter file alone (`stop-gate:34`), so it neither resets the
hold count nor records a decision.

Phase `view` rows (`spawn:484,491,579,583,593,614,627,672,727,734,746`) are
neither: `reconcile:33` counts a row only when its phase is `spawn` and its
second word is not `nudge`/`scout`, and the accept comparison reads only phase
`accept`. A view row therefore changes no comparison and is a stuttering step
in this model. `VIEWROWEXIT` is the break that makes one count as the run's exit.

## Run

```sh
./run.sh   # every cfg below, one line each; exits 1 on a mismatch
java -XX:+UseParallelGC -cp "${TLA2TOOLS:-$HOME/.local/share/tla/tla2tools.jar}" \
  tlc2.TLC -deadlock -workers 8 -config clean.cfg StopGate.tla
```

Constants: `W={w1,w2,w3}`, `MAXRUNS=2`, `MAXBLOCKS=3`, `TRACKEDONLY=TRUE`,
`VIEWROWEXIT=FALSE` (`broken-ViewRow` sets it TRUE); `broken-R6` sets
`TRACKEDONLY` FALSE; `chart2` uses 2 workers and `CHECK_DEADLOCK FALSE`.

| cfg | expected TLC line |
|---|---|
| clean.cfg, clean-noguard.cfg, clean-nudge.cfg | `Model checking completed. No error has been found.` |
| chart2.cfg | `Model checking completed. No error has been found.` |
| clean-early.cfg | `Error: Invariant NoFalseBlock is violated.` |
| broken-R1.cfg | `Error: Invariant StopNeedsAccept is violated.` |
| broken-R2.cfg | `Error: Invariant StaleAcceptIgnored is violated.` |
| broken-R3.cfg, broken-R3b.cfg | `Error: Invariant NoFalseBlock is violated.` |
| broken-R4.cfg | `Error: Invariant FailOpenAfterBlocks is violated.` |
| broken-R5.cfg | `Error: Invariant StaleAcceptIgnored is violated.` |
| broken-R5b.cfg | `Error: Invariant NoEndTurnWhileRunningOrUnaccepted is violated.` |
| broken-R6.cfg | `Error: Invariant WaiterWakesParent is violated.` |
| broken-ViewRow.cfg | `Error: Invariant NoFalseBlock is violated.` |

`clean-early` is not a pass case: it states the assumption that an accept
written before the exit row is harmless. R3 falsifies it (the gate over-blocks
once and heals on the next accept), which is why the code publishes the row
first.

## Live replay

`replay.sh` copies `bin/` into a scratch `DEVKIT_DIR`, uses a fake CLI, and
drives the real scripts. The repo is read-only. Five injected variants of
`bin/spawn` in the scratch copy are the break tests: a stall before the exit
row, a stall before the status write, the status written before the row
(pre-PR-25), no start row, and a stall before the worker launch. A broken
`bin/reconcile` copy counts a phase `view` row as an exit row (C9b). From this
directory:

```sh
bash replay.sh   # 40 assertions; exit 0 = all pass
```

The replay covers: a mid-run accept is stale (C1), an accept of run 1 does not
cover run 2 (C2/C2b), an early accept is a false block and the broken order is
caught (C3), fail-open after 3 blocks (C4), timeout (C5), killed (C6), the
respawn guard (C7), a signal before the worker launch that writes no row
(C8, breaks no rule; the gate still blocks), and view rows that neither accept
nor exit a run (C9), with a broken `reconcile` copy that counts a view row as an
exit and drops the accept (C9b).

## Known bug: a view row is taken as the task state

`bin/ledger:57` (`open_task`) and `bin/reconcile:21,81,47` take the last non-prune
row's phase as the task state, and only `prune` is exempt. `spawn:470-473` writes
phase `view` rows, so an interactive run rewrites that state: the `reconcile`
one-line list and the `reconcile <task>` recent rows show `view: w1 view-state`
instead of the last decision (and up to 40 view-state rows per worker can push
the decisions out of the last five). Worse, `spawn:727,734,746` writes
`view-close` after the terminal row and the status, so a spawn that outlives the
parent's `done` (the fail-open close, or a backgrounded spawn) leaves a `view`
row on top of a closed task. The task then lists as open, `bin/ledger current`
returns it, a command with no `-t` appends to it, `spawn --prune` without `-t`
acts on it, and `reconcile:47` stops honouring the closed branch: a finished
worker the close was hiding as unaccepted blocks the next turn again. The six
rules above are untouched (the row is not an exit and not an accept), but this
is a real state bug; it is handed off, not fixed here.

```sh
bash repro-view-reopen.sh   # 13 checks; exit 0 = the bug is reproduced
```

## What the timing exclusions leave out

- The status file is read non-atomically; a half-written status is skipped by
  `reconcile:27`, and `spawn:717-720` writes the row before the status.
- The 3-block counter is per session and reset when the gate passes with
  nothing outstanding (`stop-gate:32`); a waiter pass leaves it alone (`:34`).
  The model bounds it at `MAXBLOCKS`.
- Real kills (`kill -9`) run no EXIT trap: the model's `Kill9` writes no row and
  no status, which is why the start row, not the exit row, keeps a respawn
  unreviewed.
- Pane or agent idleness, `DEVKIT_IDLE_WAIT`, `nudge` and view modes are not
  modelled; they only add rows the gate ignores.
- Task open/closed state is not modelled: neither `bin/ledger` `open_task` nor
  `reconcile:47` has a variable, so a view row taken as the task state (the bug
  above) is outside the six rules; `repro-view-reopen.sh` is the replay for it.
- The worker's own handoff/checklist content is not modelled; `done` is a row.
- The hook parses the payload with `sed` (`stop-gate:23-25`): a pretty-printed
  payload, a nested `background_tasks` array or any other parse doubt holds, and
  the model takes the waiter's presence and tracking as a fact.
- The interactive (non-headless) Stop payload was not captured; the docs say it
  has the same shape as the headless one the research logged.
- A same-user spoof passes the stop: any shell task whose command contains
  `reconcile --wait` matches (`stop-gate:29`). This is not a security boundary,
  the same stance as the push guard. The match is also text-only, so a waiter on
  another session passes, and the model treats it as tracked.
- A tracked waiter still live at a clean stop (nothing outstanding) is not
  modelled past `Done`; its exit only re-invokes an idle parent.
- The parent cannot spawn while parked (it is asleep); the worker lifecycle,
  kills and exit rows keep running until the waiter sees nothing running
  (`reconcile:59-71`).
- The `DEVKIT_WAIT` cap (`reconcile:68`) is not modelled: a timed-out waiter
  exits with workers still running, and a tracked one still wakes the parent.
  The model's waiter exits only when nothing runs.
