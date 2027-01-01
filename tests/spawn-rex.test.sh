#!/usr/bin/env bash
# Tests for bin/spawn with the Rex view backend: a stub rex and a stub CLI, no tokens, no real rex or window.
# The scenarios mirror tests/spawn-interactive.test.sh (same states, same failure outcomes) on the Rex driver.
# Sections are independent (own scratch repo, DEVKIT_DIR, task and logs) and run side by side; the logs
# merge in a fixed order so the output and the passed/failed count stay deterministic.
# Usage: tests/spawn-rex.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_MODEL DEVKIT_SAFE DEVKIT_DRYRUN DEVKIT_MAX_WORKERS DEVKIT_MAX_DEPTH DEVKIT_CHILD_WAIT DEVKIT_TIMEOUT DEVKIT_VIEW DEVKIT_VIEW_KEEP DEVKIT_VIEW_NOTIFY DEVKIT_MODE DEVKIT_POLL DEVKIT_GRACE DEVKIT_IDLE_WAIT DEVKIT_NUDGE_WAIT DEVKIT_VIEW_READY REX_SESSION VIEW_RUN_DIR DEVKIT_SETTINGS
unset CLAUDE_CODE_SESSION_ID # a developer's real session pointer must not leak into scratch repos
unset REX_BLOCK # a developer's own Rex pane would make the selection probe list sessions
unset GIT_CONFIG_COUNT # a worker env carries the push guard: a scratch git repo must not inherit it
for i in 0 1 2 3 4 5 6 7 8 9; do unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"; done
export REX_SESSION=ses_s4 DEVKIT_VIEW=rex
export WID=window:01a2247b-1c90-7ca6-8258-713f6cf52bdf # the stub's Rex window id, in the shape real rex reports
here=$(cd "$(dirname "$0")/.." && pwd); spawn="$here/bin/spawn"
pass=0; fail=0
t=$(mktemp -d); trap 'pkill -f "$t/stub/claude" 2>/dev/null; rm -rf "$t"' EXIT
cat > "$t/kit.conf" <<'K'
feature.always-on = off
feature.always-on.limit = 0
feature.speed-gate = off
feature.lean = off
view = herdr
K
export DEVKIT_SETTINGS="$t/kit.conf"
export HOME="$t/home"; mkdir -p "$HOME"
export DEVKIT_VIEW_CLOSE_DELAY=0 DEVKIT_POLL=1 DEVKIT_GRACE=0 DEVKIT_VIEW_READY=2 # a stuck readiness case waits 2 s, not the 60 s default
echo "do the thing" > "$t/brief.md"
# one prebuilt scratch repo: each section copies it, so no section builds or mutates a repo the others use
tmpl="$t/tmpl"
( cd "$t" && mkdir tmpl && cd tmpl && git init -q && echo base > f.txt && git add -A \
  && git -c user.name=t -c user.email=t@t commit -qm init && git remote add origin "$t/remote.git" ) \
  || { echo "could not build the scratch repo template"; exit 1; }

# stub rex: records every call; window new answers JSON and runs the command (the bootstrap waits for the
# launcher, then execs the stub CLI); send drops the handoff and follows the same STUB_* knobs the herdr stub has
hs="$t/stub"; mkdir -p "$hs"
export DEVKIT_VIEW_OSASCRIPT="$hs/osascript" # notifications go to the stub, never the machine
cat > "$hs/rex" <<'S'
#!/usr/bin/env bash
[ "${1:-}" = --timeout ] && shift 2
echo "$*" >> "$REX_LOG"
[ "${1:-}" != new ] || { echo "FORBIDDEN new $*" >> "$REX_LOG"; exit 9; }
[ ! -e "$REX_LOG.dead" ] || exit 1 # STUB_DIE: rex is gone once the prompt was sent
case "${1:-}" in
  --version) echo "${STUB_REX_VERSION:-rex 9.9.9}"; exit;;
  --help) if [ -n "${STUB_REX_HELP:-}" ]; then cat "$STUB_REX_HELP"; else printf 'Other:\n  capture     Print a screen\n  send-key    Send keys\n'; fi; exit;;
  session) case "${2:-}" in
    inspect) [ -z "${STUB_REX_DOWN:-}" ] || exit 1;;
    help|--help|-h) if [ -n "${STUB_REX_HELP:-}" ]; then cat "$STUB_REX_HELP"; else printf 'Commands:\n  inspect   Inspect a session\n'; fi; exit;;
    *) exit 3;; esac;;
  window) case "${2:-}" in
    new) [ -z "${STUB_OPEN_FAIL:-}" ] || { echo "${STUB_OPEN_OUT:-boom: window new}" >&2; exit 1; }
      shift 2; wid=${STUB_WID:-$WID} bid=${STUB_BID:-blk1} cwd=; cmd=()
      while [ $# -gt 0 ]; do case $1 in
        -s|-c) [ "$1" = -c ] && cwd=$2; shift 2;;
        --) shift; while [ $# -gt 0 ]; do cmd+=("$1"); shift; done;;
        *) shift;;
      esac; done
      [ -z "${STUB_NO_BLOCK:-}" ] || bid=
      if [ -z "$bid" ]; then echo "{\"window_id\":\"$wid\",\"block_ids\":[]}"
      else echo "{\"window_id\":\"$wid\",\"block_ids\":[\"$bid\"]}"; fi
      if [ ${#cmd[@]} -gt 0 ]; then # like a real window: run the bootstrap now, detached from this call
        ( cd "$cwd" 2>/dev/null && exec "${cmd[@]}" ) >/dev/null 2>&1 &
        echo $! > "$REX_LOG.win.$wid"
      fi;;
    help|--help|-h) if [ -n "${STUB_REX_HELP:-}" ]; then cat "$STUB_REX_HELP"; else printf 'Commands:\n  new       Create a window\n'; fi; exit;;
    close) wid=${!#}; p="$REX_LOG.win.$wid"
      [ ! -s "$p" ] || { kill "$(cat "$p")" 2>/dev/null; rm -f "$p"; };;
    *) exit 3;;
  esac;;
  block) case "${2:-}" in
    call) case " $* " in *" program_status "*) ;; *) exit 3;; esac
      [ -z "${STUB_STATUS_FAIL:-}" ] || exit 4
      if [ -n "${STUB_TOGGLE:-}" ]; then # a state that flips on every call, for the signal cap
        if [ -n "${STUB_TOGGLE_CAP:-}" ]; then
          n=$(cat "$STUB_TOGGLE.count" 2>/dev/null || echo 0)
          if [ "$n" -ge "$STUB_TOGGLE_CAP" ]; then st=$(cat "$STUB_TOGGLE" 2>/dev/null); printf '{"records":[{"id":"","state":"%s","app":"claude"}]}\n' "${st:-idle}"; exit; fi
          echo $((n+1)) > "$STUB_TOGGLE.count"
        fi
        if [ "$(cat "$STUB_TOGGLE" 2>/dev/null)" = working ]; then st=idle; else st=working; fi
        printf '%s\n' "$st" > "$STUB_TOGGLE"
        printf '{"records":[{"id":"","state":"%s","app":"claude"}]}\n' "$st"; exit
      fi
      if [ -n "${STUB_STATUS_JSON:-}" ]; then [ ! -s "$STUB_STATUS_JSON" ] || cat "$STUB_STATUS_JSON"; exit; fi
      st=${STUB_AGENT_STATUS:-idle}
      [ -z "${STUB_STATUS_FILE:-}" ] || [ ! -s "$STUB_STATUS_FILE" ] || st=$(cat "$STUB_STATUS_FILE")
      printf '{"records":[{"id":"","state":"%s","app":"claude"}]}\n' "$st";;
    inspect) [ -z "${STUB_GONE:-}" ] || exit 1;;
    help|--help|-h) if [ -n "${STUB_REX_HELP:-}" ]; then cat "$STUB_REX_HELP"; else printf 'Commands:\n  call      Call a block method\n'; fi; exit;;
    *) exit 3;;
  esac;;
  capture) printf '%s\n' "${STUB_PANE:-last screen line}";;
  send) [ -z "${STUB_SEND_FAIL:-}" ] || exit 5
    txt=${!#}
    i=0; while [ $i -lt 200 ] && [ ! -e "$REX_LOG.cli.up" ]; do sleep 0.05; i=$((i+1)); done # sleep-ok: bounded wait for the launcher's CLI
    [ -z "${STUB_AFTER_SEND_STATUS:-}" ] || [ -z "${STUB_STATUS_FILE:-}" ] || printf '%s\n' "$STUB_AFTER_SEND_STATUS" > "$STUB_STATUS_FILE"
    [ -z "${STUB_AFTER_SEND_JSON:-}" ] || [ -z "${STUB_STATUS_JSON:-}" ] || printf '%s\n' "$STUB_AFTER_SEND_JSON" > "$STUB_STATUS_JSON"
    pf=$(printf '%s' "$txt" | sed -n 's/^Read \(.*\) and follow it.*/\1/p')
    [ -z "${STUB_EDIT:-}" ] || echo edited >> f.txt
    # STUB_FIX: the idle nudge (a prompt naming the final handoff) makes the worker finish
    if [ -n "${STUB_FIX:-}" ] && printf '%s' "$txt" | grep -q "without a final handoff"; then
      fh=$(printf '%s' "$txt" | sed -n 's/.* to \(\/[^ ]*\)\.$/\1/p'); printf 'fixed\n## Checklist\n- [x] 1. done\n' > "$fh"
    fi
    if [ -n "${STUB_DROP:-}" ] && [ -f "$pf" ]; then
      hf=$(sed -n 's/.*to this absolute path: \(.*\)$/\1/p' "$pf" | head -1)
      hbody='stub handoff\n## Checklist\n- [x] 1. done\n'; [ -z "${STUB_DRAFT:-}${STUB_LATE:-}" ] || hbody='stub handoff\n'
      if [ -n "${STUB_DROP_SEEN:-}" ]; then # drop once the run has logged this state, however slow the machine is
        ( i=0; while [ $i -lt 600 ] && ! grep -qF "$STUB_DROP_SEEN" "$STUB_VIEW_LOG" 2>/dev/null; do sleep 0.05; i=$((i+1)); done; printf "$hbody" > "$hf" ) >/dev/null 2>&1 & # sleep-ok: bounded poll for the run's own view.log line
      elif [ "$STUB_DROP" = 0 ]; then printf "$hbody" > "$hf"
      else ( sleep "$STUB_DROP"; printf "$hbody" > "$hf" ) >/dev/null 2>&1 & fi
      [ -z "${STUB_LATE:-}" ] || ( sleep "$STUB_LATE"; printf '\n## Checklist\n- [x] 1. done\n' >> "$hf" ) >/dev/null 2>&1 &
    fi;;
  send-key) [ -z "${STUB_KEY_FAIL:-}" ] || exit 6; [ -z "${STUB_DIE:-}" ] || touch "$REX_LOG.dead";;
  *) exit 3;;
esac
:
S
chmod +x "$hs/rex"
# stub CLI: logs argv, env and cwd; headless writes the handoff; the TUI waits to be killed with its window
cat > "$hs/claude" <<'S'
#!/usr/bin/env bash
printf 'argv: %s\n' "$*" >> "$REX_LOG.cli"
printf 'env: task=%s depth=%s worker=%s dir=%s safe=%s model=%s cwd=%s\n' "${DEVKIT_TASK:-}" "${DEVKIT_DEPTH:-}" "${DEVKIT_WORKER:-}" "${DEVKIT_DIR:-}" "${DEVKIT_SAFE:-}" "${DEVKIT_MODEL:-}" "$PWD" >> "$REX_LOG.cli"
printf 'list=%s\n' "${CLAUDE_CODE_TASK_LIST_ID:-unset}" >> "$REX_LOG.cli"
printf 'view_run_dir=%s\n' "${VIEW_RUN_DIR:-unset}" >> "$REX_LOG.cli"
: > "$REX_LOG.cli.up"
case " $* " in
  *" -p "*) hf=$(printf '%s\n' "$*" | sed -n 's/.*to this absolute path: \(.*\)$/\1/p' | head -1)
    [ -z "$hf" ] || printf 'headless handoff\n## Checklist\n- [x] 1. done\n' > "$hf";;
  *) while :; do sleep 0.2; done;; # sleep-ok: the stub TUI lives until the stub window close kills it
esac
S
chmod +x "$hs/claude"
cat > "$hs/opencode" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$0" >> "$REX_LOG.bin"
printf '%s\n' "$*" >> "$REX_LOG.cli"
hf=$(printf '%s\n' "$*" | sed -n 's/.*to this absolute path: \(.*\)$/\1/p' | head -1)
[ -z "$hf" ] || printf 'opencode handoff\n## Checklist\n- [x] 1. done\n' > "$hf"
:
S
chmod +x "$hs/opencode"
cat > "$hs/herdr" <<'S'
#!/usr/bin/env bash
echo "$*" >> "$HERDR_LOG"
exit 1 # down, so DEVKIT_VIEW=herdr/unset selects headless or fails loudly; its calls still show in the log
S
chmod +x "$hs/herdr"
cat > "$hs/osascript" <<'S'
#!/usr/bin/env bash
echo "osascript $*" >> "$OSA_LOG"
S
chmod +x "$hs/osascript"
irun() { : > "$REX_LOG"; : > "$HERDR_LOG"; : > "$OSA_LOG"; rm -f "$REX_LOG.dead" "$REX_LOG.cli" "$REX_LOG.cli.up" "$REX_LOG.bin"; ( export PATH="$hs:$PATH"; "$@" ); }
# bounded polls replace fixed sleeps: they end as soon as the thing happens, so the wait is a guard, not a cost
waitlog() { local n=0; while [ $n -lt 200 ] && ! grep -q "$1" "${2:-$REX_LOG}" 2>/dev/null; do sleep 0.05; n=$((n+1)); done; } # sleep-ok: bounded poll (200 tries) for a rex log line
waitlive() { local n=0; while [ $n -lt 600 ] && ! grep -q "$1" "${2:-$REX_LOG}" 2>/dev/null && kill -0 "$3" 2>/dev/null; do sleep 0.05; n=$((n+1)); done; grep -q "$1" "${2:-$REX_LOG}" 2>/dev/null; } # sleep-ok: bounded poll (600 tries) for a line while its spawn lives
waitfile() { local n=0; while [ $n -lt 200 ] && [ ! -s "$1" ]; do sleep 0.05; n=$((n+1)); done; } # sleep-ok: bounded poll (200 tries) for a non-empty file
# the run's own view signals: worker, event name and fields from view.log (never a ledger row)
vhas() { awk -F'\t' -v id="$1" -v ev="$2" -v pat="$3" '$2==id && $3==ev && index($4,pat){f=1} END{exit !f}' "$TD/view.log"; }
vcount() { awk -F'\t' -v id="$1" -v ev="$2" '$2==id && $3==ev{n++} END{print n+0}' "$TD/view.log"; }
vwaited() { awk -F'\t' -v id="$1" '$2==id && $3=="view-notready"{print $4}' "$TD/view.log" | sed -n 's/.*waited=\([0-9][0-9]*\)s.*/\1/p' | head -1; }

# --- happy path: one window, launcher env, prompt, handoff, close
sec_happy() {
CLAUDE_CODE_TASK_LIST_ID=parent-list STUB_DROP=0 irun "$spawn" c1 claude "$t/brief.md"; rc=$?
ok "rex: interactive run succeeds and writes the handoff" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/c1.status && grep -q "^## Checklist" $TD/handoffs/c1.md'
wn=$(grep '^window new' "$REX_LOG")
ok "rex: window new names the session, label, cwd, no focus, keep-open, json" 'echo "$wn" | grep -q -- "-s ses_s4 c1 · claude · ship -c $tp --focus=false --keep-open --json --"'
ok "rex: the session is inspected, never rex new" 'grep -q "^session inspect ses_s4$" "$REX_LOG" && ! grep -q "^FORBIDDEN" "$REX_LOG"'
ok "rex: the launcher starts the CLI in the workdir with DEVKIT_TASK, DEPTH and WORKER" 'grep -q "^env: task=$TA depth=1 worker=c1 .* cwd=$tp$" "$REX_LOG.cli"'
ok "rex: a claude worker inherits its own task-list id, never the parent's" 'grep -q "^list=devkit-$TA-c1$" "$REX_LOG.cli" && ! grep -q "^list=parent-list$" "$REX_LOG.cli"'
ok "rex: VIEW_RUN_DIR stays in spawn, never the worker env" 'grep -qx "view_run_dir=unset" "$REX_LOG.cli"'
ok "rex: one prompt line points at the prompt file, then enter" 'grep -q "^send -s ses_s4 -b blk1 Read $TD/briefs/c1.prompt and follow it" "$REX_LOG" && grep -q "^send-key -s ses_s4 -b blk1 enter$" "$REX_LOG"'
ok "rex: the handoff drop closes the window; a done run sends no notification" 'grep -q "^window close -s ses_s4 $WID$" "$REX_LOG" && ! grep -q "osascript" "$OSA_LOG"'
ok "rex: no .tab/.be is recorded when the window closes, and the launcher is gone" '[ ! -e $TD/run/c1.tab ] && [ ! -e $TD/run/c1.be ] && [ ! -e $TD/run/c1.launch ] && ! ls $TD/run/c1.launch.tmp.* >/dev/null 2>&1'
}

# --- a stale or planted launcher must never run: open removes it before the window bootstrap starts
sec_stale() {
mkdir -p "$TD/run"; rm -f "$t/stale-ran" "$t/sym-ran"
printf '#!/bin/sh\ntouch %s\n' "$t/stale-ran" > "$TD/run/st1.launch"
STUB_DROP=0 irun "$spawn" st1 claude "$t/brief.md"; rc=$?
ok "rex: a stale launcher is removed, never executed" '[ $rc -eq 0 ] && [ ! -e "$t/stale-ran" ]'
printf '#!/bin/sh\ntouch %s\n' "$t/sym-ran" > "$t/stale-target.sh"
ln -s "$t/stale-target.sh" "$TD/run/st2.launch"
STUB_DROP=0 irun "$spawn" st2 claude "$t/brief.md"; rc=$?
ok "rex: a launcher symlink is not followed; its target is untouched" '[ $rc -eq 0 ] && [ ! -e "$t/sym-ran" ] && grep -q "touch $t/sym-ran" "$t/stale-target.sh"'
}

# --- open and prompt failures: loud, same outcome as the herdr path, no keystroke
sec_failures() {
STUB_OPEN_FAIL=1 STUB_OPEN_OUT='boom: no server' irun "$spawn" n1 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: an open failure is a loud failed run, never a quiet headless one" '[ $rc -ne 0 ] && grep -q "^failed" $TD/run/n1.status && grep -q "tab create failed: boom: no server" $TD/handoffs/n1.md && ! grep -q "^send" "$REX_LOG"'
ok "rex: an open failure has no window to close and no launcher left" '! grep -q "^window close" "$REX_LOG" && [ ! -e $TD/run/n1.launch ]'
STUB_NO_BLOCK=1 irun "$spawn" n3 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: a window with no block fails, closes the window it opened" '[ $rc -ne 0 ] && grep -q "^failed" $TD/run/n3.status && grep -q "rex answered but gave no block" $TD/handoffs/n3.md && grep -q "^window close -s ses_s4 $WID$" "$REX_LOG"'
STUB_SEND_FAIL=1 irun "$spawn" p1 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: a failed send is agent prompt rejected, with no enter sent" '[ $rc -ne 0 ] && grep -q "^failed" $TD/run/p1.status && grep -q "agent prompt rejected" $TD/handoffs/p1.md && grep -q "^send " "$REX_LOG" && ! grep -q "^send-key" "$REX_LOG"'
ok "rex: a prompt failure still closes the window and removes the launcher" 'grep -q "^window close -s ses_s4 $WID$" "$REX_LOG" && [ ! -e $TD/run/p1.launch ]'
}

# --- readiness gate: working, idle and done are ready; a blocked dialog or no record never gets a keystroke
sec_ready() {
echo blocked > "$base/rb1.status"
STUB_STATUS_FILE="$base/rb1.status" DEVKIT_VIEW_READY=1 irun "$spawn" rb1 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: a blocked agent at the readiness deadline fails with state=blocked" '[ $rc -ne 0 ] && grep -q "^failed" $TD/run/rb1.status && grep -q "agent not ready (state=blocked)" $TD/handoffs/rb1.md'
ok "rex: a blocked agent gets no keystroke at all" '! grep -q "^send " "$REX_LOG" && ! grep -q "^send-key" "$REX_LOG"'
echo working > "$base/rb2.status"
STUB_STATUS_FILE="$base/rb2.status" STUB_AFTER_SEND_STATUS=idle STUB_DROP=0 DEVKIT_VIEW_READY=1 irun "$spawn" rb2 claude "$t/brief.md"; rc=$?
ok "rex: a working agent is ready; the prompt is sent while it works" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/rb2.status && grep -q "^send " "$REX_LOG"'
STUB_AGENT_STATUS=done STUB_DROP=0 DEVKIT_VIEW_READY=1 irun "$spawn" rb3 claude "$t/brief.md"; rc=$?
ok "rex: a done state is ready and the run reaches the handoff" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/rb3.status && grep -q "^send " "$REX_LOG"'
STUB_STATUS_FAIL=1 DEVKIT_VIEW_READY=1 irun "$spawn" rb5 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: an unreadable state at the deadline fails with state=unknown" '[ $rc -ne 0 ] && grep -q "agent not ready (state=unknown)" $TD/handoffs/rb5.md && ! grep -q "^send " "$REX_LOG"'
printf '%s\n' '{"records":[{"id":"ses_only","state":"idle","app":"claude"}]}' > "$base/rb6.status"
STUB_STATUS_JSON="$base/rb6.status" DEVKIT_VIEW_READY=1 irun "$spawn" rb6 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: no app-level record (only a session one) waits, then fails with state=unknown" '[ $rc -ne 0 ] && grep -q "agent not ready (state=unknown)" $TD/handoffs/rb6.md && ! grep -q "^send " "$REX_LOG"'
echo blocked > "$base/rb4.status"
( sleep 1; echo idle > "$base/rb4.status.new"; mv "$base/rb4.status.new" "$base/rb4.status" ) >/dev/null 2>&1 & # sleep-ok: the case's own scripted state flip
STUB_STATUS_FILE="$base/rb4.status" STUB_DROP=0 DEVKIT_VIEW_READY=5 irun "$spawn" rb4 claude "$t/brief.md"; rc=$?
ok "rex: a blocked agent that turns idle before the deadline is prompted and finishes" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/rb4.status && grep -q "^send " "$REX_LOG"'
}

# --- idle guard: nudge once, then fail; blocked is never nudged
sec_idle() {
DEVKIT_NUDGE_WAIT=0 DEVKIT_IDLE_WAIT=1 DEVKIT_TIMEOUT=20 STUB_DROP=0 STUB_DRAFT=1 STUB_FIX=1 irun "$spawn" e1 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: idle + draft handoff is nudged once, then finishes done" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/e1.status && grep -q "^## Checklist" $TD/handoffs/e1.md && [ $(grep -c "^send " "$REX_LOG") -eq 2 ]'
ok "rex: the nudge names the handoff path and is ledgered" 'grep "^send " "$REX_LOG" | tail -1 | grep -q "without a final handoff.*$TD/handoffs/e1.md" && grep -q "e1 nudge" $TD/ledger.tsv'
DEVKIT_NUDGE_WAIT=0 DEVKIT_IDLE_WAIT=1 DEVKIT_TIMEOUT=20 STUB_DROP=0 STUB_DRAFT=1 irun "$spawn" e2 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: idle + no final handoff fails after one nudge, the draft kept" '[ $rc -ne 0 ] && grep -q "^failed" $TD/run/e2.status && grep -q "idle without final handoff" $TD/handoffs/e2.log && grep -q "^stub handoff$" $TD/handoffs/e2.md && [ $(grep -c "^send " "$REX_LOG") -eq 2 ]'
echo idle > "$base/ig3.status"
DEVKIT_NUDGE_WAIT=0 DEVKIT_IDLE_WAIT=1 DEVKIT_TIMEOUT=3 STUB_STATUS_FILE="$base/ig3.status" STUB_AFTER_SEND_STATUS=blocked STUB_DROP=0 STUB_DRAFT=1 irun "$spawn" e3 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: a blocked agent is never nudged; the timeout ends it" '[ $rc -ne 0 ] && grep -q "^timeout" $TD/run/e3.status && [ $(grep -c "^send " "$REX_LOG") -eq 1 ]'
}

# --- pane gone and server gone
sec_gone() {
STUB_GONE=1 DEVKIT_TIMEOUT=20 irun "$spawn" g1 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: a gone block with no handoff is failed, with a capture stub" '[ $rc -ne 0 ] && grep -q "^failed" $TD/run/g1.status && grep -q "pane gone" $TD/handoffs/g1.md && grep -q "last screen line" $TD/handoffs/g1.md'
ok "rex: a gone block still closes the window and removes the launcher" 'grep -q "^window close -s ses_s4 $WID$" "$REX_LOG" && [ ! -e $TD/run/g1.launch ]'
STUB_DIE=1 DEVKIT_TIMEOUT=20 irun "$spawn" g2 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: rex dying mid-run is a failed state with a reason, not a hang" '[ $rc -ne 0 ] && grep -q "^failed" $TD/run/g2.status && [ ! -e $TD/run/g2.timedout ] && [ -z "$(ls -d $DEVKIT_DIR/run/slot.* 2>/dev/null)" ]'
}

# --- handoff timing
sec_drop() {
STUB_DROP=1 irun "$spawn" d1 claude "$t/brief.md"; rc=$?
ok "rex: a handoff dropped a second later finishes the run" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/d1.status && [ $(grep -c "^send " "$REX_LOG") -eq 1 ]'
STUB_DROP=0 STUB_DRAFT=1 STUB_LATE=2 STUB_AFTER_SEND_STATUS=working irun "$spawn" d2 claude "$t/brief.md"; rc=$?
ok "rex: an early partial handoff while working does not finish the run" '[ $rc -eq 0 ] && grep -q "^## Checklist" $TD/handoffs/d2.md'
}

# --- timeout and TERM
sec_timeout() {
STUB_AFTER_SEND_STATUS=working DEVKIT_TIMEOUT=2 irun "$spawn" t1 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "rex: timeout is the timeout state, .timedout written, exit non-zero" '[ $rc -ne 0 ] && grep -q "^timeout" $TD/run/t1.status && [ -e $TD/run/t1.timedout ]'
ok "rex: the timeout notifies before it closes the window, no stale .tab" 'grep -q "osascript.*t1 timeout" "$OSA_LOG" && grep -q "^window close -s ses_s4 $WID$" "$REX_LOG" && [ ! -e $TD/run/t1.tab ]'
ok "rex: a timeout leaves no launcher behind" '[ ! -e $TD/run/t1.launch ] && ! ls $TD/run/t1.launch.tmp.* >/dev/null 2>&1'
: > "$REX_LOG"
( export PATH="$hs:$PATH"; exec "$spawn" i1 claude "$t/brief.md" ) 2>/dev/null &
sp=$!; waitlive "^send " "$REX_LOG" "$sp"; kill -TERM $sp; wait $sp 2>/dev/null; waitlog "^window close"
ok "TERM: the window is closed, killed recorded, the capture becomes the handoff stub" 'grep -q "^window close -s ses_s4 $WID$" "$REX_LOG" && grep -q "^killed" $TD/run/i1.status && grep -q "last screen line" $TD/handoffs/i1.md'
ok "TERM: the interrupt is a signal: view-fail interrupted, then view-close how=killed" 'vhas i1 view-fail "reason=interrupted" && vhas i1 view-close "window=$WID how=killed"'
ok "TERM: the launcher and its temp files are removed, the slot freed" '[ ! -e $TD/run/i1.launch ] && ! ls $TD/run/i1.launch.tmp.* >/dev/null 2>&1 && [ -z "$(ls -d $DEVKIT_DIR/run/slot.* 2>/dev/null)" ]'
}

# --- kept windows record their backend; --close-views dispatches on it, defaulting to herdr
sec_keep() {
STUB_DROP=0 DEVKIT_VIEW_KEEP=1 irun "$spawn" k1 claude "$t/brief.md"; rc=$?
ok "rex: DEVKIT_VIEW_KEEP keeps the window and records .tab and .be" '[ $rc -eq 0 ] && ! grep -q "^window close" "$REX_LOG" && [ "$(cat $TD/run/k1.tab)" = "$WID" ] && [ "$(cat $TD/run/k1.be)" = rex ] && [ "$(cat $TD/run/k1.sess)" = ses_s4 ]'
irun "$spawn" --close-views
ok "rex: --close-views closes a kept record through rex window close" 'grep -q "^window close -s ses_s4 $WID$" "$REX_LOG" && [ ! -e $TD/run/k1.tab ] && [ ! -e $TD/run/k1.be ]'
echo X:t9 > "$TD/run/old.tab"
irun "$spawn" --close-views
ok "rex: a .tab with no .be still closes through herdr (an old record)" 'grep -q "^tab close X:t9$" "$HERDR_LOG" && [ ! -e $TD/run/old.tab ]'
STUB_DROP=0 DEVKIT_VIEW_KEEP=1 irun "$spawn" k2 claude "$t/brief.md"; rc=$?
ok "rex: a kept window also records the session it lives in" '[ "$(cat $TD/run/k2.sess)" = ses_s4 ]'
: > "$REX_LOG"
irun env -u REX_SESSION "$spawn" --close-views
ok "rex: --close-views closes a kept window even when this terminal has no REX_SESSION" 'grep -q "^window close -s ses_s4 $WID$" "$REX_LOG" && [ ! -e $TD/run/k2.tab ] && [ ! -e $TD/run/k2.sess ]'
echo win7 > "$TD/run/k3.tab"; echo rex > "$TD/run/k3.be"; : > "$REX_LOG"
irun env -u REX_SESSION "$spawn" --close-views 2>"$base/cv.err"
ok "rex: a kept rex record with no known session is kept and says why, never dropped" '[ -e $TD/run/k3.tab ] && grep -q "k3" "$base/cv.err" && ! grep -q "^window close" "$REX_LOG"'
rm -f "$TD/run/k3.tab" "$TD/run/k3.be"
}

# --- --close-views treats record files as data: only a backend-shaped id is closed, else kept with a reason
sec_records() {
mkdir -p "$TD/run"; : > "$REX_LOG"
printf -- '--bogus\n' > "$TD/run/r1.tab"; echo rex > "$TD/run/r1.be"; echo ses_s4 > "$TD/run/r1.sess"
irun "$spawn" --close-views 2>"$base/r1.err"
ok "close-views: a .tab starting with a dash is refused and kept" '[ -e $TD/run/r1.tab ] && grep -q "r1" "$base/r1.err" && grep -q "kept" "$base/r1.err" && ! grep -q "^window close" "$REX_LOG"'
printf 'window:bad id\n' > "$TD/run/r2.tab"; echo rex > "$TD/run/r2.be"; echo ses_s4 > "$TD/run/r2.sess"
irun "$spawn" --close-views 2>"$base/r2.err"
ok "close-views: a .tab with a space is refused and kept" '[ -e $TD/run/r2.tab ] && grep -q "r2" "$base/r2.err" && grep -q "kept" "$base/r2.err" && ! grep -q "^window close" "$REX_LOG"'
printf '%s\n' "$WID" > "$TD/run/r3.tab"; echo rex > "$TD/run/r3.be"; printf -- '--bogus\n' > "$TD/run/r3.sess"
irun "$spawn" --close-views 2>"$base/r3.err"
ok "close-views: a .sess starting with a dash is refused and kept" '[ -e $TD/run/r3.tab ] && grep -q "r3" "$base/r3.err" && grep -q "kept" "$base/r3.err" && ! grep -q "^window close" "$REX_LOG"'
printf '%s\n' "$WID" > "$TD/run/r4.tab"; echo rex > "$TD/run/r4.be"; echo ses_s4 > "$TD/run/r4.sess"
irun "$spawn" --close-views 2>"$base/r4.err"
ok "close-views: a valid rex window id and session close and are forgotten" 'grep -q "^window close -s ses_s4 $WID$" "$REX_LOG" && [ ! -e $TD/run/r4.tab ] && [ ! -e $TD/run/r4.be ] && [ ! -e $TD/run/r4.sess ]'
}

# --- the env reaches the worker only through the quoted launcher; nothing is evaluated
sec_hostile() {
DEVKIT_SAFE='$(touch '"$t"'/pwned2)' STUB_DROP=0 irun "$spawn" --model '$(touch '"$t"'/pwned)' h1 claude "$t/brief.md"; rc=$?
ok "rex: an env value and a model with \$(...) still finish the run" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/h1.status'
ok "rex: no hostile env value or model is ever executed" '[ ! -e "$t/pwned" ] && [ ! -e "$t/pwned2" ]'
ok "rex: the CLI received the values byte for byte" 'grep -q -F -- "--model \$(touch $t/pwned)" "$REX_LOG.cli" && grep -q -F "safe=\$(touch $t/pwned2)" "$REX_LOG.cli"'
ok "rex: the hostile run removes its launcher too" '[ ! -e $TD/run/h1.launch ]'
}

# --- selection: the default stays herdr; a forced Rex with no session or no server is loud
sec_select() {
( unset DEVKIT_VIEW; STUB_DROP=0 irun "$spawn" s1 claude "$t/brief.md" ); rc=$?
ok "select: with DEVKIT_VIEW unset and herdr down the run is headless and calls no rex" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/s1.status && [ ! -s "$REX_LOG" ] && grep -q "^tab list$" "$HERDR_LOG"'
DEVKIT_VIEW=off irun "$spawn" s2 claude "$t/brief.md"; rc=$?
ok "select: DEVKIT_VIEW=off is headless even with rex up" '[ $rc -eq 0 ] && [ ! -s "$REX_LOG" ] && grep -q "^done" $TD/run/s2.status'
( unset REX_SESSION; DEVKIT_VIEW=rex irun "$spawn" s3 claude "$t/brief.md" ) 2>/dev/null; rc=$?
ok "select: DEVKIT_VIEW=rex without REX_SESSION exits 2, calls nothing" '[ $rc -eq 2 ] && [ ! -s "$REX_LOG" ]'
STUB_REX_DOWN=1 DEVKIT_VIEW=rex irun "$spawn" s4 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "select: a forced rex with no server exits 2, never falls back" '[ $rc -eq 2 ] && [ ! -e $TD/run/s4.status ]'
DEVKIT_VIEW=off DEVKIT_MODE=interactive irun "$spawn" s5 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "select: DEVKIT_MODE=interactive with no backend exits 2" '[ $rc -eq 2 ]'
printf 'view = rex\n' > "$base/kit-rex.conf"
( unset DEVKIT_VIEW; DEVKIT_SETTINGS="$base/kit-rex.conf" STUB_DROP=0 irun "$spawn" s6 claude "$t/brief.md" ) 2>/dev/null; rc=$?
ok "select: unset DEVKIT_VIEW takes view=rex from the kit settings" '[ $rc -eq 0 ] && grep -q "^window new" "$REX_LOG" && grep -q "^done" $TD/run/s6.status'
printf 'view = off\n' > "$DEVKIT_DIR/settings.conf"
( DEVKIT_VIEW=rex STUB_DROP=0 irun "$spawn" s7 claude "$t/brief.md" ) 2>/dev/null; rc=$?
ok "select: DEVKIT_VIEW set wins over the settings view" '[ $rc -eq 0 ] && grep -q "^window new" "$REX_LOG" && grep -q "^done" $TD/run/s7.status'
rm -f "$DEVKIT_DIR/settings.conf"
}

# --- interactive prompts carry paths: a control character would type into the TUI, so refuse it first
sec_paths() {
nl="$base/nl"$'\n'"dir"; mkdir -p "$nl"
tn=$(DEVKIT_DIR="$nl/.devkit" "$here/bin/ledger" start ctl y)
: > "$REX_LOG"
irun env DEVKIT_DIR="$nl/.devkit" DEVKIT_TASK="$tn" STUB_DROP=0 "$spawn" c1 claude "$t/brief.md" 2>"$base/c1.err"; rc=$?
ok "interactive: a newline in DEVKIT_DIR is refused before a window or a send" '[ $rc -eq 2 ] && grep -q "control character" "$base/c1.err" && ! grep -q "^window new" "$REX_LOG" && ! grep -q "^send" "$REX_LOG"'
}

# --- signals: one view.log line per decision point, read from the run's own task dir
sec_signals() {
local tab=$'\t'
STUB_VIEW_LOG="$TD/view.log" STUB_DROP_SEEN="v1$tab"view-state STUB_AGENT_STATUS=idle STUB_DROP=1 irun "$spawn" v1 claude "$t/brief.md"; rc=$?
ok "signals: a done run opens with backend, window, block and label" 'vhas v1 view-open "view=rex window=$WID block=blk1 label=v1 · claude · ship"'
ok "signals: the first observed state is a change from unknown" 'vhas v1 view-state "from=unknown to=idle via=rex"'
ok "signals: a done run closes with how=done" 'vhas v1 view-close "window=$WID how=done"'
ok "signals: no row carries brief text" '! grep -q "do the thing" $TD/ledger.tsv && ! grep -q "do the thing" $TD/view.log'
echo working > "$base/v2.status"
( waitlog "from=unknown to=working via=rex" "$TD/view.log"; echo idle > "$base/v2.status.new"; mv "$base/v2.status.new" "$base/v2.status" ) >/dev/null 2>&1 & # sleep-ok: bounded wait on the run's own view.log line
STUB_VIEW_LOG="$TD/view.log" STUB_DROP_SEEN="from=working to=idle" STUB_STATUS_FILE="$base/v2.status" STUB_DROP=1 DEVKIT_TIMEOUT=20 irun "$spawn" v2 claude "$t/brief.md"; rc=$?
ok "signals: a state change logs from=working to=idle via=rex" 'vhas v2 view-state "from=unknown to=working via=rex" && vhas v2 view-state "from=working to=idle via=rex"'
ok "signals: the state-change run still ends done on the handoff" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/v2.status'
STUB_STATUS_FAIL=1 DEVKIT_VIEW_READY=1 irun "$spawn" v3 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "signals: the not-ready gate records the state it saw" 'vhas v3 view-notready "state=unknown"'
ok "signals: the not-ready gate records the real wait, at least 1s" '[ "$(vwaited v3)" -ge 1 ]'
ok "signals: a prompt failure records its reason" 'vhas v3 view-fail "reason=agent prompt rejected"'
ok "signals: the failed run closes with how=failed" 'vhas v3 view-close "window=$WID how=failed"'
STUB_OPEN_FAIL=1 STUB_OPEN_OUT="boom: no server" irun "$spawn" v4 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "signals: an open failure records the reason and no window" 'vhas v4 view-fail "reason=tab create failed: boom: no server" && ! vhas v4 view-close "window="'
echo idle > "$base/v5.toggle"
# reach the cap first, then drop a handoff: the row count no longer depends on a timeout racing the polls
# 41 flips: the prompt gate reads state once before the loop, then the loop needs 40 changes
( i=0; while [ "$i" -lt 600 ] && [ "$(awk -F'\t' '$2=="v5" && $3=="view-state"{n++} END{print n+0}' "$TD/view.log" 2>/dev/null)" -lt 40 ]; do sleep 0.05; i=$((i+1)); done # sleep-ok: bounded wait on the run's own view-state rows
  printf 'stub handoff\n## Checklist\n- [x] 1. done\n' > "$TD/handoffs/v5.md" ) >/dev/null 2>&1 &
STUB_TOGGLE="$base/v5.toggle" STUB_TOGGLE_CAP=41 DEVKIT_POLL=0 DEVKIT_IDLE_WAIT=0 DEVKIT_NUDGE_WAIT=0 DEVKIT_TIMEOUT=30 irun "$spawn" v5 claude "$t/brief.md" 2>/dev/null; rc=$?
ok "signals: view-state stops at 40 rows per worker" '[ $rc -eq 0 ] && [ "$(vcount v5 view-state)" -eq 40 ]'
}

# --- poll cost (AC9): a poll cycle spends one state call and one alive call, never a third
sec_poll() {
STUB_AGENT_STATUS=idle DEVKIT_POLL=1 DEVKIT_IDLE_WAIT=0 DEVKIT_NUDGE_WAIT=0 DEVKIT_TIMEOUT=6 irun "$spawn" pc1 claude "$t/brief.md" 2>/dev/null; rc=$?
sn=$(grep -n "^send-key" "$REX_LOG" | head -1 | cut -d: -f1) # the initial prompt: the idle nudge would add a second one
st_n=$(awk -v n="${sn:-0}" 'NR>n && /^block call .* program_status/' "$REX_LOG" | wc -l | tr -d ' ')
al_n=$(awk -v n="${sn:-0}" 'NR>n && /^block inspect/' "$REX_LOG" | wc -l | tr -d ' ')
ok "poll cost: state=$st_n alive=$al_n, at most 2 per cycle" '[ $rc -ne 0 ] && [ "$al_n" -ge 2 ] && [ "$st_n" -le "$al_n" ] && [ $(( al_n - st_n )) -le 1 ]'
}

# --- opencode in a tail window: spawn resolves the binary once and the attach uses that quoted path
sec_opencode() {
DEVKIT_MODE=headless irun "$spawn" oc1 opencode "$t/brief.md"; rc=$?
sid_oc=$(grep -o 'ses_dk_[A-Za-z0-9_]*' "$REX_LOG.cli" | head -1)
ocbin="$hs/opencode"; ocbinpat="exec '$ocbin' -s '$sid_oc'"; oclistpat="'$ocbin' session list"; logpat="exec tail -n +1 -f '$TD/handoffs/oc1.log'"
ok "rex: headless opencode runs the resolved binary" '[ $rc -eq 0 ] && grep -q "^done" $TD/run/oc1.status && grep -qx "$ocbin" "$REX_LOG.bin"'
ok "rex: opencode attach uses the resolved quoted path for session list and -s" '[ -n "$sid_oc" ] && grep -qF "$oclistpat" "$REX_LOG" && grep -qF "$ocbinpat" "$REX_LOG"'
ok "rex: opencode attach still falls back to the log" 'grep -qF "$logpat" "$REX_LOG"'
}
# --- doctor: an optional rex line, its version, and a WARN for a missing subcommand
sec_doctor() {
# the doctor asks the real CLIs for --help and --version, and a clean HOME makes the real ones start services
# or hang: it runs on stub CLIs, the system tools and the rex stub only (same isolation as spawn.test.sh)
ds="$base/ds"; mkdir -p "$ds"
for c in claude codex opencode; do
  printf '#!/bin/sh\ncase "$1 $2" in "service status") echo http://127.0.0.1:1; exit;; esac\necho "stub 1"\necho "-p --permission-mode --allowedTools --add-dir --no-session-persistence --model --dangerously-skip-permissions"\necho "-C -s --skip-git-repo-check --ephemeral -o -m --dangerously-bypass-approvals-and-sandbox --auto --title"\n' > "$ds/$c"; chmod +x "$ds/$c"
done
mkdir -p "$base/h"
out=$( export PATH="$ds:$hs:/usr/bin:/bin" HOME="$base/h"; "$spawn" --doctor 2>&1 ); rc=$?
ok "doctor: rex is reported with its version and ok" 'echo "$out" | grep -qE "^rex +rex 9\.9\.9 +ok$"'
out=$( export PATH="$ds:/usr/bin:/bin" HOME="$base/h"; "$spawn" --doctor 2>&1 ); rc=$?
ok "doctor: a missing rex is not an error (optional tool)" '[ $rc -eq 0 ] && echo "$out" | grep -q "^rex.*not installed (optional)"'
printf 'Commands:\n  new       Create a window\n  inspect   Inspect a session\nOther:\n  capture\n  send-key\n' > "$base/help.txt"
out=$( export PATH="$ds:$hs:/usr/bin:/bin" HOME="$base/h"; STUB_REX_HELP="$base/help.txt" "$spawn" --doctor 2>&1 ); rc=$?
ok "doctor: an old rex warns by name without failing" 'echo "$out" | grep -qE "^rex +.*WARN lacks .block call." && [ $rc -eq 0 ]'
}

# --- one section: own scratch repo, DEVKIT_DIR, task and logs; a section that dies without a count fails the suite
section() { # name fn: counters named past the section bodies so a body cannot clobber them
  ( sec_pass=0; sec_fail=0
    name=$1; base="$t/$1"
    mkdir -p "$base"
    cp -R "$tmpl" "$base/repo" || { echo "FAIL section $name could not copy the scratch repo"; sec_fail=1; }
    cd "$base/repo" 2>/dev/null || { echo "FAIL section $name could not enter its scratch repo"; sec_fail=1; }
    tp=$(pwd -P)
    DEVKIT_DIR="$base/.devkit"; export DEVKIT_DIR
    export REX_LOG="$base/rex.log" HERDR_LOG="$base/herdr.log" OSA_LOG="$base/osa.log"
    TA=$("$here/bin/ledger" start rex x) && export DEVKIT_TASK=$TA && TD="$DEVKIT_DIR/tasks/$TA"
    ok() { if eval "$2"; then sec_pass=$((sec_pass+1)); echo "ok   $1"; else sec_fail=$((sec_fail+1)); echo "FAIL $1   [$2]"; fi; }
    if type "$2" >/dev/null 2>&1; then "$2"; else echo "FAIL section $name has no such section function"; sec_fail=1; fi
    echo "$sec_pass $sec_fail" > "$t/$1.cnt" ) > "$t/$1.log" 2>&1
}
group() { for s in "$@"; do section "$s" "sec_$s"; done; }

group happy failures stale records keep timeout &
group idle gone hostile &
group ready drop select paths &
group signals &
group poll doctor opencode &
wait

# fixed merge order: the log order and the count do not depend on which group finished first
for s in happy failures stale records ready idle gone drop timeout keep hostile doctor opencode select paths signals poll; do
  cat "$t/$s.log"
  if read -r sec_pass sec_fail < "$t/$s.cnt" 2>/dev/null; then pass=$((pass+sec_pass)); fail=$((fail+sec_fail)); else fail=$((fail+1)); echo "FAIL section $s crashed"; fi
done
# one cross-section rule: rex new must never be called in any scenario
if grep -rq '^FORBIDDEN' "$t"/*/rex.log 2>/dev/null; then fail=$((fail+1)); echo "FAIL rex new was called in a scenario"; else pass=$((pass+1)); echo "ok   rex: no scenario ever calls rex new"; fi
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
