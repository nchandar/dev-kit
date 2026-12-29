#!/usr/bin/env bash
# Regression: spawn's view signals are one line each in <task>/view.log, never ledger rows.
# bin/ledger:57 open_task and bin/reconcile:21,47 read the ledger's last non-prune row as the
# task state, so a phase-"view" row after `done` reopens a closed task and can hold the Stop
# gate; the ledger's decisions must also stay in reconcile's recent rows.
# Real bin/ledger, bin/reconcile and bin/stop-gate in a scratch repo; a stub rex and a stub CLI
# stand in for the view backend and the agent. Sections run in parallel, each with its own dir.
# Usage: tests/spawn-viewlog.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_MODEL DEVKIT_SAFE DEVKIT_DRYRUN DEVKIT_MAX_WORKERS DEVKIT_MAX_DEPTH DEVKIT_CHILD_WAIT DEVKIT_TIMEOUT DEVKIT_VIEW DEVKIT_VIEW_KEEP DEVKIT_VIEW_NOTIFY DEVKIT_MODE DEVKIT_POLL DEVKIT_GRACE DEVKIT_IDLE_WAIT DEVKIT_NUDGE_WAIT DEVKIT_VIEW_READY DEVKIT_VIEW_CLOSE_DELAY REX_SESSION VIEW_RUN_DIR
unset CLAUDE_CODE_SESSION_ID REX_BLOCK DEVKIT_TASK # a developer's real session, pane or task must not leak in
unset GIT_CONFIG_COUNT # a worker env carries the push guard: a scratch git repo must not inherit it
for i in 0 1 2 3 4 5 6 7 8 9; do unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"; done
export REX_SESSION=ses_vlog DEVKIT_VIEW=rex WID=window:01a2247b-1c90-7ca6-8258-713f6cf52bdf CLAUDE_CODE_SESSION_ID=sess
here=$(cd "$(dirname "$0")/.." && pwd); spawn="$here/bin/spawn"
pass=0; fail=0
t=$(mktemp -d); trap 'pkill -f "$t/stub/claude" 2>/dev/null; rm -rf "$t"' EXIT
export DEVKIT_LEARN_DIR="$t/learn" # a done queues learnings: keep them out of the real inbox
export DEVKIT_VIEW_CLOSE_DELAY=0 DEVKIT_POLL=1 DEVKIT_GRACE=0 DEVKIT_VIEW_READY=2
echo "do the thing" > "$t/brief.md"
tmpl="$t/tmpl"
( cd "$t" && mkdir tmpl && cd tmpl && git init -q && echo base > f.txt && git add -A \
  && git -c user.name=t -c user.email=t@t commit -qm init ) \
  || { echo "could not build the scratch repo template"; exit 1; }

# stub rex: window new answers JSON and runs the command; a state call flips on every poll when
# TOGGLE is set; close kills the window's process. Every call is recorded, never a real rex.
hs="$t/stub"; mkdir -p "$hs"
cat > "$hs/rex" <<'S'
#!/usr/bin/env bash
[ "${1:-}" = --timeout ] && shift 2
echo "$*" >> "$REX_LOG"
case "${1:-}" in
  --version) echo "rex 9.9.9"; exit;;
  --help) printf 'Other:\n  capture     Print a screen\n  send-key    Send keys\n  block\n'; exit;;
  session) [ "${2:-}" = inspect ] && exit; exit 3;;
  window) case "${2:-}" in
    new) shift 2; wid=${WID:-window:stub} bid=blk1 cwd=; cmd=()
      while [ $# -gt 0 ]; do case $1 in
        -s) shift 2;; -c) cwd=$2; shift 2;;
        --) shift; while [ $# -gt 0 ]; do cmd+=("$1"); shift; done;;
        *) shift;; esac; done
      echo "{\"window_id\":\"$wid\",\"block_ids\":[\"$bid\"]}"
      if [ ${#cmd[@]} -gt 0 ]; then ( cd "$cwd" 2>/dev/null && exec "${cmd[@]}" ) >/dev/null 2>&1 & echo $! > "$REX_LOG.win.$wid"; fi;;
    close) wid=${!#}; p="$REX_LOG.win.$wid"
      [ ! -s "$p" ] || { kill "$(cat "$p")" 2>/dev/null; rm -f "$p"; };;
    *) exit 3;; esac;;
  block) case "${2:-}" in
    call) case " $* " in *" program_status "*) ;; *) exit 3;; esac
      if [ -n "${TOGGLE:-}" ]; then
        if [ "$(cat "$TOGGLE" 2>/dev/null)" = working ]; then st=idle; else st=working; fi
        printf '%s\n' "$st" > "$TOGGLE"
      else st=${AGENT_STATUS:-idle}; fi
      printf '{"records":[{"id":"","state":"%s","app":"claude"}]}\n' "$st";;
    inspect) exit;;
    *) exit 3;; esac;;
  capture) echo "last screen line";;
  send|send-key) exit;;
  *) exit 3;;
esac
S
chmod +x "$hs/rex"
# stub CLI: headless writes the handoff; the TUI lives until its window closes.
cat > "$hs/claude" <<'S'
#!/usr/bin/env bash
case " $* " in
  *" -p "*) hf=$(printf '%s\n' "$*" | sed -n 's/.*to this absolute path: \(.*\)$/\1/p' | head -1)
    [ -z "$hf" ] || printf 'headless handoff\n## Checklist\n- [x] 1. done\n' > "$hf";;
  *) while :; do sleep 0.2; done;; # sleep-ok: the stub TUI lives until the stub window close kills it
esac
S
chmod +x "$hs/claude"
printf '#!/usr/bin/env bash\nexit 1\n' > "$hs/herdr"; chmod +x "$hs/herdr"
irun() { : > "$REX_LOG"; ( export PATH="$hs:$PATH"; "$@" ); }
# view.log columns: epoch, worker, event, fields; never a ledger row
vcount() { awk -F'\t' -v id="$1" -v ev="$2" '$2==id && $3==ev{n++} END{print n+0}' "$TD/view.log" 2>/dev/null; }
vhas() { awk -F'\t' -v id="$1" -v ev="$2" -v pat="$3" '$2==id && $3==ev && index($4,pat){f=1} END{exit !f}' "$TD/view.log" 2>/dev/null; }
# GNU first: GNU stat's -f means "filesystem status" and writes a dump to stdout, so a BSD-first
# probe can leak that dump. BSD stat has no -c and fails on stderr.
mode_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null; }
# the one rule every case checks: no phase "view" row ever reaches the ledger
noview() { ! awk -F'\t' 'NR>1 && $2=="view"{f=1} END{exit !f}' "$TD/ledger.tsv"; }
waitfile() { local n=0 f=${2:-$TD/run/$1.status}; while [ $n -lt 400 ] && ! grep -qE '^(done|failed|timeout|killed|violation) ' "$f" 2>/dev/null; do sleep 0.05; n=$((n+1)); done; } # sleep-ok: bounded poll for the terminal status

# --- a real interactive run: 40 view-state events stay out of the ledger and the decisions stay visible
sec_signals() {
  echo idle > "$base/toggle"
  ( i=0; while [ $i -lt 200 ]; do
      n=$(awk -F'\t' '$2=="v1" && $3=="view-state"{n++} END{print n+0}' "$TD/view.log" 2>/dev/null)
      [ "$n" -ge 40 ] && break
      sleep 0.05; i=$((i+1)) # sleep-ok: bounded wait for the run's own view-state rows
    done
    printf 'stub handoff\n## Checklist\n- [x] 1. done\n' > "$TD/handoffs/v1.md" ) >/dev/null 2>&1 &
  TOGGLE="$base/toggle" DEVKIT_POLL=0 DEVKIT_IDLE_WAIT=0 DEVKIT_NUDGE_WAIT=0 DEVKIT_TIMEOUT=20 irun "$spawn" v1 claude "$t/brief.md" 2>/dev/null; rc=$?
  ok "signals: the interactive run still ends done on the handoff" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/v1.status'
  ok "signals: 40 view-state events name the worker and the run, not a ledger row" '[ "$(vcount v1 view-state)" -eq 40 ] && noview'
  ok "signals: the open and close events keep their fields" 'vhas v1 view-open "view=rex window=$WID block=blk1 label=v1 · claude · ship" && vhas v1 view-close "window=$WID how=done"'
  printf x > "$base/m700"; printf x > "$base/m644"; chmod 700 "$base/m700"; chmod 644 "$base/m644"
  ok "signals: the mode read reports the real 0700 and 0644, not a constant" '[ "$(mode_of "$base/m700")" = 700 ] && [ "$(mode_of "$base/m644")" = 644 ]'
  ok "signals: view.log is 0600 and carries no brief text" '[ "$(mode_of $TD/view.log)" = 600 ] && ! grep -q "do the thing" $TD/view.log'
  ok "signals: the run's own ledger holds no view row at all" '! grep -q "view-open" $TD/ledger.tsv && ! grep -q "view-state" $TD/ledger.tsv'
  "$here/bin/ledger" -t "$TA" debug "decisions stay visible" "after 40 view-state events" >/dev/null 2>&1
  rec=$("$here/bin/reconcile" "$TA" 2>/dev/null | awk '/^recent:/{f=1;next} f&&/^[^ ]/{exit} f')
  ok "signals: reconcile keeps the decision in its recent rows after 40 view states" 'printf "%s" "$rec" | grep -q "debug: decisions stay visible" && ! printf "%s" "$rec" | grep -q "view:"'
}

# --- a view signal after the parent's done: the task stays closed and the Stop gate stays clear
sec_closed() {
  DEVKIT_MODE=headless DEVKIT_TIMEOUT=20 DEVKIT_VIEW_CLOSE_DELAY=5 irun "$spawn" w1 claude "$t/brief.md" >/dev/null 2>&1 & sp=$!
  waitfile w1
  open=$("$here/bin/reconcile" --all 2>/dev/null | grep -c "^$TA  open ")
  "$here/bin/ledger" -t "$TA" done --waive "scratch repo regression fixture, no product tree" >/dev/null 2>&1; drc=$?
  wait "$sp"; src=$?
  ok "closed: the spawn finishes and the parent closes the task" '[ $src -eq 0 ] && [ $drc -eq 0 ] && [ "$open" -eq 1 ]'
  ok "closed: the late view-close is a view.log line, never a ledger row" 'vhas w1 view-close "window=$WID how=done" && noview'
  ok "closed: reconcile lists the task as done, never open" '[ $("$here/bin/reconcile" --all | grep -c "^$TA  open ") -eq 0 ] && "$here/bin/reconcile" --all | grep -q "^$TA  done "'
  ok "closed: the session pointer no longer returns the task" '! "$here/bin/ledger" current >/dev/null 2>&1'
  g=$("$here/bin/reconcile" --gate --session sess 2>&1); grc=$?
  ok "closed: the gate passes with a finished, never-accepted worker" '[ $grc -eq 0 ] && [ -z "$g" ]'
  rm -f "$DEVKIT_DIR/run/gate-sess.count"
  hout=$(printf '{"session_id":"sess"}' | "$here/bin/stop-gate" 2>&1); hrc=$?
  case $hout in *additionalContext*) held=1;; *) held=0;; esac
  ok "closed: the Stop hook still passes after the late view signal" '[ $hrc -eq 0 ] && [ $held -eq 0 ]'
}

section() { # name fn: own scratch repo, DEVKIT_DIR, task and log
  ( sec_pass=0; sec_fail=0
    name=$1; base="$t/$1"
    mkdir -p "$base"
    cp -R "$tmpl" "$base/repo" || { echo "FAIL section $name could not copy the scratch repo"; sec_fail=1; }
    cd "$base/repo" 2>/dev/null || { echo "FAIL section $name could not enter its scratch repo"; sec_fail=1; }
    DEVKIT_DIR="$base/.devkit"; export DEVKIT_DIR
    export REX_LOG="$base/rex.log"
    TA=$("$here/bin/ledger" start vlog x) && export DEVKIT_TASK=$TA && TD="$DEVKIT_DIR/tasks/$TA"
    mkdir -p "$TD/handoffs"
    ok() { if eval "$2"; then sec_pass=$((sec_pass+1)); echo "ok   $1"; else sec_fail=$((sec_fail+1)); echo "FAIL $1   [$2]"; fi; }
    if type "$2" >/dev/null 2>&1; then "$2"; else echo "FAIL section $name has no such section function"; sec_fail=1; fi
    echo "$sec_pass $sec_fail" > "$t/$1.cnt" ) > "$t/$1.log" 2>&1
}

section signals sec_signals &
section closed sec_closed &
wait

for s in signals closed; do
  cat "$t/$s.log"
  if read -r sec_pass sec_fail < "$t/$s.cnt" 2>/dev/null; then pass=$((pass+sec_pass)); fail=$((fail+sec_fail)); else fail=$((fail+1)); echo "FAIL section $s crashed"; fi
done
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
