#!/usr/bin/env bash
# Repro: a phase-"view" ledger row written by spawn after the parent's `done`
# reopens the closed task. Real bin/ledger, bin/reconcile and bin/stop-gate, a
# scratch DEVKIT_DIR; the repo is read-only.
#
# Open bug (models/stop-gate/README.md, "What the timing exclusions leave out"):
#   bin/ledger:57 open_task and bin/reconcile:21,47 take the last non-prune row's
#   phase as the task state. Only "prune" is exempt, so a view row after `done`
#   makes a closed task open, the session pointer returns it, and the Stop hook
#   stops honouring the closed branch (reconcile:47, :31).
#
# D1: close with every worker accepted, then a view row: the task reopens.
# D2: close with a finished worker never accepted (the fail-open path), then a
#     view row: the same stop that passed before the row now holds.
#
# exit 0 = the bug is reproduced (delete this script when the fix lands);
# exit 1 = not reproduced, so the fix (or a behaviour change) is in place.
# usage: bash repro-view-reopen.sh
set -u
unset DEVKIT_DEPTH DEVKIT_TASK DEVKIT_WORKER
here=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$here/../.." && pwd)
[ -x "$REPO/bin/ledger" ] || { echo "repro: no bin/ledger in $REPO" >&2; exit 2; }
SC=$here/scratch/view-reopen # under the ignored scratch/ (models/.gitignore)
rm -rf "$SC"; mkdir -p "$SC"
cd "$SC" || exit 2
git init -q . && echo base > f.txt && git add f.txt && git -c user.name=t -c user.email=t@t commit -qm init
export DEVKIT_DIR=$SC/dk DEVKIT_MODE=headless DEVKIT_VIEW=off DEVKIT_TIMEOUT=0 HOME=$SC/home CLAUDE_CODE_SESSION_ID=sess
mkdir -p "$SC/home" "$DEVKIT_DIR/run"
ok=0; bad=0
ck() { if eval "$2"; then ok=$((ok+1)); printf 'ok   %s\n' "$1"; else bad=$((bad+1)); printf 'MISS %s\n' "$1"; fi; }

newtask() { T=$("$REPO/bin/ledger" start "$1" x); export DEVKIT_TASK=$T; D=$DEVKIT_DIR/tasks/$T
  mkdir -p "$D/run" "$D/handoffs"; echo handoff > "$D/handoffs/w1.md"
  echo "done 999999 $(date +%s)" > "$D/run/w1.status"; echo sess > "$D/run/w1.session"; } # a finished run: dead pid
lastrow() { awk -F'\t' 'NR>1 && $2!="prune"{p=$2} END{print p}' "$D/ledger.tsv"; }
gate() { gout=$("$REPO/bin/reconcile" --gate --session sess 2>&1); grc=$?; }
hook() { rm -f "$DEVKIT_DIR/run/gate-sess.count"
  hout=$(printf '{"session_id":"sess"}' | "$REPO/bin/stop-gate" 2>&1); hrc=$?
  held=0; case $hout in *additionalContext*) held=1;; esac; }
view() { "$REPO/bin/ledger" -t "$T" view "$1 $2" "$3"; } # the call spawn makes (bin/spawn:473)

echo "## D0 an open task: a view row becomes the task state in the one-line list"
newtask d0
"$REPO/bin/ledger" -t "$T" spawn "w1 running" "cli=fake shape=ship" "" running
ck "D0: the one-line state is the start row" '"$REPO/bin/reconcile" | grep -q "^$T  open  spawn: w1 running "'
view w1 view-state 'from=working to=idle via=rex'
ck "D0: the view row is the last row" '[ "$(lastrow)" = view ]'
ck "D0: the one-line state is now the view row" '"$REPO/bin/reconcile" | grep -q "^$T  open  view: w1 view-state "'
rm -f "$D/run/w1.status" "$D/run/w1.session" # D0 leaves no worker for the session-wide gate below

echo "## D1 an accepted close, then a view row"
newtask d1
"$REPO/bin/ledger" -t "$T" spawn "w1 done" "cli=fake shape=ship" "$D/handoffs/w1.md" done
"$REPO/bin/ledger" -t "$T" accept "w1 accepted" "read the handoff"
"$REPO/bin/ledger" -t "$T" done "closed with w1 accepted" >/dev/null 2>&1
ck "D1: the last row is done" '[ "$(lastrow)" = done ]'
"$REPO/bin/reconcile" --all | grep -q "^$T  open " && before_open=1 || before_open=0
view w1 view-close 'window=0x1 how=done'
ck "D1: the view row is the last row" '[ "$(lastrow)" = view ]'
ck "D1: reconcile now lists the closed task as open" '[ $before_open -eq 0 ] && "$REPO/bin/reconcile" --all | grep -q "^$T  open "'
ck "D1: the session pointer returns the closed task" '[ "$("$REPO/bin/ledger" current 2>/dev/null)" = "$T" ]'
"$REPO/bin/ledger" feature probe "no -t: lands in the reopened task" >/dev/null 2>&1
ck "D1: a later command with no -t appends to it" '[ "$(awk -F"\t" "\$2==\"feature\"" "$D/ledger.tsv" | tail -1 | cut -f3)" = "probe" ]'

echo "## D2 a closed task with one finished worker never accepted, then a view row"
newtask d2
"$REPO/bin/ledger" -t "$T" spawn "w1 done" "cli=fake shape=ship" "$D/handoffs/w1.md" done
"$REPO/bin/ledger" -t "$T" done "closed after fail-open, w1 never accepted" >/dev/null 2>&1
gate; ck "D2: while closed, the gate passes (running only)" '[ $grc -eq 0 ]'
hook; ck "D2: the stop hook passes before the view row" '[ $hrc -eq 0 ] && [ $held -eq 0 ]'
view w1 view-close 'window=0x1 how=done'
view w1 view-state 'from=working to=idle via=rex'
gate; ck "D2: after the view row the gate reports the old worker" '[ $grc -eq 1 ] && printf "%s" "$gout" | grep -q "w1 done, unaccepted"'
hook; ck "D2: the stop hook now holds" '[ $hrc -eq 0 ] && [ $held -eq 1 ]'
gout_w=$("$REPO/bin/reconcile" --wait --session sess 2>&1); grc_w=$?
ck "D2: the waiter still exits (no running worker), wake unchanged" '[ $grc_w -eq 1 ] && printf "%s" "$gout_w" | grep -q "unaccepted"'

echo "## result: $ok reproduced, $bad missed"
[ $bad -eq 0 ] || { echo "repro: the bug is not reproduced; delete this script if the fix landed" >&2; exit 1; }
echo "repro: a view row after done reopens a closed task and flips the Stop gate"
exit 0
