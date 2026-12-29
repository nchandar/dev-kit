#!/usr/bin/env bash
# Regression guard: a view signal is one line in <task>/view.log, never a ledger row.
# Bug closed in bin/spawn: bin/ledger:57 open_task and bin/reconcile:21,47 read
# the last non-prune ledger row as the task state, so a phase-"view" row used to
# become that state. view_signal (bin/spawn:478-483) now appends to view.log.
#
# D0: an open task keeps its decision in the one-line list after a view signal.
# D1: close with every worker accepted, then a view signal: the task stays closed.
# D2: close with a finished worker never accepted (the fail-open path), then a
#     view signal: the gate and the Stop hook stay clear.
#
# Real bin/ledger, bin/reconcile and bin/stop-gate, a scratch DEVKIT_DIR; the
# repo is read-only. The boundary stays modelled by broken-ViewRow
# (VIEWROWEXIT=TRUE) and replay C9b: a phase-view row counted as an exit.
#
# exit 0 = the bug stays closed (0 reproduced); exit 1 = a view signal changed
# the task state again.
# usage: bash repro-view-reopen.sh
set -u
unset DEVKIT_DEPTH DEVKIT_TASK DEVKIT_WORKER
here=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$here/../.." && pwd)
[ -x "$REPO/bin/ledger" ] || { echo "repro: no bin/ledger in $REPO" >&2; exit 2; }
SC=$here/scratch/view-reopen # under the ignored scratch/ (models/.gitignore)
LD=$here/scratch/view-reopen-learn # done queues learnings; keep the inbox outside the scratch repo
rm -rf "$SC" "$LD"; mkdir -p "$SC"
cd "$SC" || exit 2
git init -q . && echo base > f.txt && git add f.txt && git -c user.name=t -c user.email=t@t commit -qm init
export DEVKIT_DIR=$SC/dk DEVKIT_LEARN_DIR=$LD DEVKIT_MODE=headless DEVKIT_VIEW=off DEVKIT_TIMEOUT=0 HOME=$SC/home CLAUDE_CODE_SESSION_ID=sess
mkdir -p "$SC/home" "$DEVKIT_DIR/run"
ok=0; rep=0
ck() { if eval "$2"; then ok=$((ok+1)); printf 'ok   %s\n' "$1"; else rep=$((rep+1)); printf 'REPRO %s\n' "$1"; fi; }

newtask() { T=$("$REPO/bin/ledger" start "$1" x); export DEVKIT_TASK=$T; D=$DEVKIT_DIR/tasks/$T
  mkdir -p "$D/run" "$D/handoffs"; echo handoff > "$D/handoffs/w1.md"
  echo "done 999999 $(date +%s)" > "$D/run/w1.status"; echo sess > "$D/run/w1.session"; } # a finished run: dead pid
lastrow() { awk -F'\t' 'NR>1 && $2!="prune"{p=$2} END{print p}' "$D/ledger.tsv"; }
gate() { gout=$("$REPO/bin/reconcile" --gate --session sess 2>&1); grc=$?; }
hook() { rm -f "$DEVKIT_DIR/run/gate-sess.count"
  hout=$(printf '{"session_id":"sess"}' | "$REPO/bin/stop-gate" 2>&1); hrc=$?
  held=0; case $hout in *additionalContext*) held=1;; esac; }
view() { printf '%s\t%s\t%s\t%s\n' "$(date +%s)" "$1" "$2" "$3" >> "$D/view.log"; } # spawn's writer (bin/spawn:478)

echo "## D0 an open task: a view signal leaves the decision as the task state"
newtask d0
"$REPO/bin/ledger" -t "$T" spawn "w1 running" "cli=fake shape=ship" "" running
ck "D0: the one-line state is the start row" '"$REPO/bin/reconcile" | grep -q "^$T  open  spawn: w1 running "'
view w1 view-state 'from=working to=idle via=rex'
ck "D0: the view signal is a view.log line, not a ledger row" '[ "$(lastrow)" = spawn ] && grep -q "	w1	view-state	from=working to=idle via=rex$" "$D/view.log"'
ck "D0: the one-line state is still the decision" '"$REPO/bin/reconcile" | grep -q "^$T  open  spawn: w1 running "'
rm -f "$D/run/w1.status" "$D/run/w1.session" # D0 leaves no worker for the session-wide gate below

echo "## D1 an accepted close, then a view signal"
newtask d1
"$REPO/bin/ledger" -t "$T" spawn "w1 done" "cli=fake shape=ship" "$D/handoffs/w1.md" done
"$REPO/bin/ledger" -t "$T" accept "w1 accepted" "read the handoff"
"$REPO/bin/ledger" -t "$T" done "closed with w1 accepted" >/dev/null 2>&1
ck "D1: the last ledger row is done" '[ "$(lastrow)" = done ]'
view w1 view-close 'window=0x1 how=done'
ck "D1: the view signal is a view.log line, not a ledger row" '[ "$(lastrow)" = done ] && grep -q "	w1	view-close	window=0x1 how=done$" "$D/view.log"'
ck "D1: reconcile still lists the task as done" '"$REPO/bin/reconcile" --all | grep -q "^$T  done " && ! "$REPO/bin/reconcile" --all | grep -q "^$T  open "'
ck "D1: the session pointer returns nothing" '! "$REPO/bin/ledger" current >/dev/null 2>&1'
( unset DEVKIT_TASK; "$REPO/bin/ledger" feature probe "no -t: the closed task stays closed" ) >/dev/null 2>&1; frc=$?
ck "D1: a later command with no -t is refused, not appended" '[ $frc -ne 0 ] && ! awk -F"\t" "\$2==\"feature\"" "$D/ledger.tsv" | grep -q probe'

echo "## D2 a closed task with one finished worker never accepted, then a view signal"
newtask d2
"$REPO/bin/ledger" -t "$T" spawn "w1 done" "cli=fake shape=ship" "$D/handoffs/w1.md" done
"$REPO/bin/ledger" -t "$T" done "closed after fail-open, w1 never accepted" >/dev/null 2>&1
gate; ck "D2: while closed, the gate passes (running only)" '[ $grc -eq 0 ]'
hook; ck "D2: the stop hook passes before the view signal" '[ $hrc -eq 0 ] && [ $held -eq 0 ]'
view w1 view-close 'window=0x1 how=done'
view w1 view-state 'from=working to=idle via=rex'
gate; ck "D2: the gate still passes after the view signals" '[ $grc -eq 0 ] && [ -z "$gout" ]'
hook; ck "D2: the stop hook still passes" '[ $hrc -eq 0 ] && [ $held -eq 0 ]'
gout_w=$("$REPO/bin/reconcile" --wait --session sess 2>&1); grc_w=$?
ck "D2: the waiter exits clear, wake unchanged" '[ $grc_w -eq 0 ] && [ -z "$gout_w" ]'

echo "## result: $rep reproduced, $ok closed"
[ "$rep" -eq 0 ] || { echo "repro: a view signal changed the task state again" >&2; exit 1; }
echo "repro: view signals stay in view.log; a closed task stays closed"
exit 0
