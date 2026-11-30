#!/usr/bin/env bash
# Replay the model's shortest stale-launcher trace on the REAL bin/view-rex,
# with a stub rex that runs the window bootstrap in the background. No Rex
# session, no real CLI:
#   run 1 opens a tail view (no bootstrap), publishes launcher gen 1; the run
#         is treated as kill -9: no cleanup, so gen 1 stays with no reader
#   run 2 opens the same id in tui mode, then start publishes gen 2
# Today's code: run 2's bootstrap runs the gen 1 file at once (stale), so the
# gen 2 file is never read. The fix: open removes the stale launcher before the
# window exists, so only gen 2 runs.
#
#   bash replay.sh auto    detect: fixed tree -> expect no stale; today -> mark
#                          it expected-to-differ (the fix is not in this tree)
#   bash replay.sh today   force the stale expectation (the bug reproduces)
#   bash replay.sh fixed   force the clean expectation (fix merged or patched)
#   VIEW_REX=/path/to/view-rex bash replay.sh ...   test another copy
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
mode=${1:-auto}
vr=${VIEW_REX:-$repo/bin/view-rex}
[ -f "$vr" ] || { echo "replay: no view-rex at $vr" >&2; exit 2; }

scratch=${SCRATCH:-$here/replay-run}
rm -rf "$scratch"; mkdir -p "$scratch/home" "$scratch/run"
export HOME="$scratch/home"   # never the real HOME: nothing here may touch the user install
export VIEW_RUN_DIR="$scratch/run" REX_SESSION="session:stub"
export EVENTS="$scratch/events" STUB_LOG="$scratch/rex.log" STUB_PIDS="$scratch/pids"
: > "$EVENTS"; : > "$STUB_LOG"; : > "$STUB_PIDS"

cat > "$scratch/fake" <<'F'
#!/bin/sh
printf 'gen=%s arg=%s\n' "${RUN_GEN:-none}" "${1:-}" >> "$EVENTS"
F
chmod +x "$scratch/fake"

# stub rex: record the call, run the window command (after --) in the background
rex() {
  printf '%s\n' "$*" >> "$STUB_LOG"
  local -a a=("$@") i=1
  while [ "$i" -lt "${#a[@]}" ] && [ "${a[$i]}" != "--" ]; do i=$((i+1)); done
  if [ "$i" -lt "${#a[@]}" ]; then
    ( "${a[@]:i+1}" ) >> "$STUB_LOG" 2>&1 &
    echo $! >> "$STUB_PIDS"
  fi
  printf '{"window_id":"window:stub","block_ids":["block:stub"]}\n'
}
herror() { printf '%s' "$1" | head -n 3 | tr '\n' ' '; }

# shellcheck source=/dev/null
. "$vr" || { echo "replay: cannot source $vr" >&2; exit 2; }

# run 1: open a tail view (no launcher bootstrap), publish gen 1, then kill -9
# (no cleanup). The file stays on disk with nobody waiting to read it: the model's
# stale state, a launcher from a run whose window closed before it ran.
view_rex_open lh "$scratch/fake" ship "$scratch" tail "$scratch/worker.log" sid-x "" --env RUN_GEN=1 >/dev/null || { echo "replay: open 1 failed: ${VIEW_ERR:-}" >&2; exit 2; }
view_rex_start lh "$scratch/fake" "$vpane" a1 || { echo "replay: start 1 failed" >&2; exit 2; }
run1="gen=1 written, no window to read it"

# kill -9: no cleanup. Rotate the log so what follows belongs to run 2 only.
: > "$EVENTS"
# run 2: the same id opens again
view_rex_open lh "$scratch/fake" ship "$scratch" tui "$scratch/worker.log" sid-x "" --env RUN_GEN=2 >/dev/null || { echo "replay: open 2 failed: ${VIEW_ERR:-}" >&2; exit 2; }
sleep 1
pre=$(cat "$EVENTS")
view_rex_start lh "$scratch/fake" "$vpane" a2 || { echo "replay: start 2 failed" >&2; exit 2; }
sleep 1
post=$(cat "$EVENTS")

# stop any bootstrap still polling
if [ -s "$STUB_PIDS" ]; then while read -r p; do kill "$p" 2>/dev/null || true; done < "$STUB_PIDS"; fi

stale=0; new=0
case $pre in *"gen=1 "*) stale=1;; esac
case $post in *"gen=2 "*) new=1;; esac

# a tree with the s10 fix carries these markers; the behaviour below decides
fixed_tree=0
if grep -q '\[ ! -L "\$1" \]' "$vr" 2>/dev/null && grep -q 'rm -f -- "\$launcher"' "$vr" 2>/dev/null; then fixed_tree=1; fi
label=$([ "$fixed_tree" = 1 ] && echo "fixed tree" || echo "today's code (no remove, no [ ! -L ])")
echo "replay: mode=$mode view-rex=$label"
echo "run 1: ${run1:-no run}"
echo "run 2 before start: ${pre:-no run}${pre:+  <- stale if gen=1}"
echo "run 2 after start:  ${post:-no run}${post:+  <- new if gen=2}"

case $mode in
  today)
    if [ "$stale" = 1 ]; then echo "RESULT reproduced: a leftover gen 1 launcher ran in run 2"; exit 0; fi
    echo "RESULT FAIL: wanted the stale launcher to run, saw none; the fix is in this tree"; exit 1;;
  fixed)
    if [ "$stale" = 1 ] || [ "$new" != 1 ]; then echo "RESULT FAIL: stale=$stale new=$new; want stale=0 new=1"; exit 1; fi
    echo "RESULT ok: run 2 ran only gen 2"; exit 0;;
  auto)
    if [ "$stale" = 1 ]; then
      if [ "$fixed_tree" = 1 ]; then echo "RESULT FAIL: a fixed tree still ran the stale launcher"; exit 1; fi
      echo "RESULT expected-differ: stale launcher ran; the s10 fix is not in this tree (after the merge this prints ok)"; exit 0
    fi
    if [ "$new" = 1 ]; then echo "RESULT ok: no stale launcher ran; run 2 ran only gen 2"; exit 0; fi
    echo "RESULT FAIL: neither the stale nor the new launcher ran"; exit 1;;
  *) echo "usage: replay.sh auto|today|fixed" >&2; exit 2;;
esac
