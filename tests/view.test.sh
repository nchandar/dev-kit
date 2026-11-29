#!/usr/bin/env bash
# Tests for the view driver (bin/view, bin/view-herdr, bin/view-headless) against a stub herdr. No tokens, no real herdr.
# Every case sources bin/view in its own subshell with the stub first on PATH, so globals never leak between cases.
# Usage: tests/view.test.sh
set -u
unset DEVKIT_VIEW DEVKIT_VIEW_KEEP DEVKIT_VIEW_NOTIFY DEVKIT_DRYRUN DEVKIT_MODE
here=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export VLOG="$t/herdr.log"; : > "$VLOG"
hs="$t/stub"; mkdir -p "$hs"
cat > "$hs/herdr" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$VLOG"
case "$1 $2" in
  "tab list") exit "${STUB_DOWN:-0}";;
  "tab create") [ -z "${STUB_TAB_OUT:-}" ] || echo "$STUB_TAB_OUT" >&2
    [ -z "${STUB_TAB_FAIL:-}" ] || exit 1
    [ -z "${STUB_NO_PANE:-}" ] || { echo '{"result":{"tab":{"tab_id":"X:t9"}}}'; exit; }
    echo '{"result":{"root_pane":{"pane_id":"X:p9","tab_id":"X:t9"},"tab":{"tab_id":"X:t9"}}}';;
  "agent get") [ -z "${STUB_GET_FAIL:-}" ] || exit 1; echo "{\"result\":{\"agent\":{\"agent_status\":\"${STUB_STATUS:-idle}\"}}}";;
  "pane get") [ -z "${STUB_GONE:-}" ] || exit 1;;
  "pane read") echo "${STUB_PANE:-last screen line}";;
esac
exit
S
chmod +x "$hs/herdr"
# helpers: each one prints the driver's result from inside a subshell
pick() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; if view_pick; then printf 'up:%s' "$VIEW_BE"; else printf 'down:%s' "$VIEW_BE"; fi ); }
plan() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick plan; printf '%s' "$VIEW_BE" ); }
open() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick; view_open "$@"; printf 'rc=%s tab=%s pane=%s err=%s' "$?" "$vtab" "$vpane" "$VIEW_ERR" ); }
dopen() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick plan; view_open "$@"; printf 'rc=%s tab=%s pane=%s err=%s' "$?" "$vtab" "$vpane" "$VIEW_ERR" ); }
hopen() { ( export PATH="$hs:$PATH" DEVKIT_VIEW=off; . "$here/bin/view" || exit 99; view_pick; view_open "$@"; printf 'rc=%s tab=%s pane=%s' "$?" "$vtab" "$vpane" ); }
call() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick; "$@" ); }
dcall() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick plan; "$@" ); }
hcall() { ( export PATH="$hs:$PATH" DEVKIT_VIEW=off; . "$here/bin/view" || exit 99; view_pick; "$@" ); }
title() { printf 'line %s' "$(seq -s ' ' 1 20)"; }

# --- selection: herdr when it answers, headless for DEVKIT_VIEW=off or a down server, and a plan never probes
: > "$VLOG"; ok "view_pick: a live herdr is the backend"        '[ "$(pick)" = up:herdr ] && grep -q "^tab list$" "$VLOG"'
: > "$VLOG"; ok "view_pick: DEVKIT_VIEW=off is headless, no probe" '[ "$(DEVKIT_VIEW=off pick)" = down:headless ] && [ ! -s "$VLOG" ]'
: > "$VLOG"; ok "view_pick: a down herdr is headless"           '[ "$(STUB_DOWN=1 pick)" = down:headless ]'
: > "$VLOG"; ok "view_pick plan: the interactive dry-run plan, no probe" '[ "$(plan)" = herdr ] && [ ! -s "$VLOG" ]'

# --- herdr open, tui: tab plus pane ids, the env pairs, and the failures
: > "$VLOG"; out=$(open o1 claude ship /w tui /log/o1.log "" "" A=1 B=2)
ok "herdr open tui: parses tab and pane, exits 0"      'echo "$out" | grep -q "^rc=0 tab=X:t9 pane=X:p9 "'
ok "herdr open tui: label, cwd, no focus, env pairs"   'grep -qx "tab create --label o1 · claude · ship --cwd /w --no-focus A=1 B=2" "$VLOG"'
out=$(STUB_NO_PANE=1 open o2 claude ship /w tui /log "" "")
ok "herdr open tui: a tab with no pane fails and keeps the tab id" 'echo "$out" | grep -q "^rc=1 tab=X:t9 pane= err=.*herdr answered but gave no pane$"'
out=$(STUB_TAB_FAIL=1 STUB_TAB_OUT="boom: t" open o3 claude ship /w tui /log "" "")
ok "herdr open tui: the call's own text leads the reason, one line" 'echo "$out" | grep -q "^rc=1 tab= pane= err=boom: t; herdr answered but gave no pane$"'

# --- herdr open, tail: the pane follows the log and is reported as an agent
: > "$VLOG"; out=$(open t1 fake ship /w tail /log/t1.log "" "do the thing")
ok "herdr open tail: parses the ids"                   'echo "$out" | grep -q "^rc=0 tab=X:t9 pane=X:p9 "'
ok "herdr open tail: the pane tails the worker log"    'grep -q "^pane run X:p9 tail -n +1 -f .*/log/t1.log." "$VLOG"'
ok "herdr open tail: title, display name and cwd come from the args" 'grep -q -- "--title t1: do the thing --display-agent fake ship X:p9" "$VLOG" && grep -q -- "--cwd /w --no-focus" "$VLOG"'
ok "herdr open tail: reported working with the id in the message" 'grep -qx "pane report-agent --source dev-kit --agent fake --state working --message t1: running X:p9" "$VLOG"'
: > "$VLOG"; open t2 fake ship /w tail /log/t2.log "" "x" >/dev/null
ok "herdr open tail: the pane closes its own tab when the spawn goes" 'grep "^pane run X:p9 " "$VLOG" | grep -q "kill -0 .*tab close .X:t9"'
: > "$VLOG"; DEVKIT_VIEW_KEEP=1 open t3 fake ship /w tail /log/t3.log "" "x" >/dev/null
ok "herdr open tail: DEVKIT_VIEW_KEEP keeps it open (no watcher close)" '! grep "^pane run" "$VLOG" | grep -q "tab close"'
: > "$VLOG"; open t4 opencode ship /w tail /log/t4.log ses_x "x" >/dev/null
ok "herdr open tail: opencode attaches to its session, then falls back to the log" 'grep "^pane run" "$VLOG" | grep -q "exec opencode -s .ses_x." && grep "^pane run" "$VLOG" | grep -q "exec tail -n +1 -f .*/log/t4.log."'
: > "$VLOG"; open t5 fake ship /w tail /log/t5.log "" "$(title)" >/dev/null
ok "herdr open tail: the title is the first line cut to 50 chars" 'grep "report-metadata" "$VLOG" | grep -q -- "--title t5: line 1 2 3 4 5 6 7 8 9 10 11 12 13 14"'
: > "$VLOG"; out=$(STUB_TAB_FAIL=1 open t6 fake ship /w tail /log/t6.log "" "x")
ok "herdr open tail: a failed tab create means no pane, no decoration" '[ -n "$out" ] && ! grep -q "^pane " "$VLOG"'

# --- start, prompt: one call each; a dry run prints the plan and calls nothing
: > "$VLOG"; call view_start s1 claude X:p9 --auto -s ses_x
ok "herdr start: names id, kind, pane and the interactive args" 'grep -qx "agent start s1 --kind claude --pane X:p9 -- --auto -s ses_x" "$VLOG"'
: > "$VLOG"; call view_prompt s1 "hello there"
ok "herdr prompt: one line to the agent"               'grep -qx "agent prompt s1 hello there" "$VLOG"'
: > "$VLOG"; out=$(DEVKIT_DRYRUN=1 dcall view_start d1 claude X:p9 --auto)
ok "herdr start: a dry run prints the plan, no call"   'echo "$out" | grep -q "^agent start d1 --kind claude --pane X:p9 -- --auto $" && [ ! -s "$VLOG" ]'
: > "$VLOG"; out=$(DEVKIT_DRYRUN=1 dcall view_prompt d1 "Read /b.prompt and follow it.")
ok "herdr prompt: a dry run prints the plan, no call"  'echo "$out" | grep -q "^agent prompt d1 Read /b.prompt and follow it.$" && [ ! -s "$VLOG" ]'
: > "$VLOG"; out=$(DEVKIT_DRYRUN=1 dopen d2 claude ship /w tui /log "" "" A=1)
ok "herdr open: a dry run prints the plan, no call"    'echo "$out" | grep -q "^tab create --label d2 · claude · ship --cwd /w --no-focus A=1 $" && [ ! -s "$VLOG" ]'

# --- state, alive, read
for st in working idle done blocked unknown; do
  ok "herdr state: $st is read from agent_status"      '[ "$(STUB_STATUS=$st call view_state s1 X:p9)" = "$st" ]'
done
call view_state s1 X:p9 >/dev/null 2>&1; rc=$?
ok "herdr state: a live agent read exits 0"            '[ $rc -eq 0 ]'
STUB_GET_FAIL=1 call view_state s1 X:p9 >/dev/null 2>&1; rc=$?
ok "herdr state: a failed read exits non-zero"         '[ $rc -ne 0 ]'
call view_alive X:p9; rc=$?
ok "herdr alive: a live pane exits 0"                  '[ $rc -eq 0 ]'
STUB_GONE=1 call view_alive X:p9 >/dev/null 2>&1; rc=$?
ok "herdr alive: a gone pane exits non-zero"           '[ $rc -ne 0 ]'
: > "$VLOG"; out=$(STUB_PANE="the last line" call view_read X:p9 5 /log)
ok "herdr read: asks for n lines and prints them"      '[ "$out" = "the last line" ] && grep -qx "pane read --lines 5 X:p9" "$VLOG"'

# --- publish the final state, then close
: > "$VLOG"; call view_close X:t9
ok "herdr close: a bare tab id closes it"               'grep -qx "tab close X:t9" "$VLOG"'
: > "$VLOG"; call view_state c1 X:p9 claude idle done
ok "herdr state publish: reports done as idle, no read and no close" 'grep -qx "pane report-agent --source dev-kit --agent claude --state idle --message c1: done X:p9" "$VLOG" && ! grep -q "^agent get\|^tab close" "$VLOG"'
: > "$VLOG"; call view_state c2 X:p9 fake blocked failed
ok "herdr state publish: reports the failure reason as blocked" 'grep -qx "pane report-agent --source dev-kit --agent fake --state blocked --message c2: failed X:p9" "$VLOG"'

# --- notify, and the one-line error trim
: > "$VLOG"; call view_notify "c1 done" "claude ship: /h.md" done
ok "herdr notify: title, body and sound"                'grep -qx "notification show c1 done --body claude ship: /h.md --sound done" "$VLOG"'
long=$(i=1; while [ $i -le 50 ]; do echo "line $i"; i=$((i+1)); done)
out=$(call herror "$long")
ok "herror: 50 lines become one line, at most 400 chars" '[ "$(printf "%s" "$out" | wc -l | tr -d " ")" = 0 ] && [ ${#out} -le 400 ] && case $out in "line 1 line 2 "*) true;; *) false;; esac'

# --- headless: every call is a no-op except state (unknown), alive (true) and read (the log tail)
: > "$VLOG"; out=$(hopen h1 claude ship /w tui /log "" "")
ok "headless open: no view, no call, exits 0"           'echo "$out" | grep -q "^rc=0 tab= pane=$"'
hcall view_start h1 claude "" ; rc=$?
ok "headless start: exits 0"                            '[ $rc -eq 0 ]'
hcall view_prompt h1 "x"; rc=$?
ok "headless prompt: exits 0"                           '[ $rc -eq 0 ]'
ok "headless state: unknown"                            '[ "$(hcall view_state h1 "")" = unknown ]'
ok "headless state publish: nothing to show, exits 0"   '[ -z "$(hcall view_state h1 "" claude idle done)" ]'
hcall view_alive ""; rc=$?
ok "headless alive: exits 0"                            '[ $rc -eq 0 ]'
hcall view_close h1; rc=$?
ok "headless close: exits 0"                            '[ $rc -eq 0 ]'
hcall view_notify t b request; rc=$?
ok "headless notify: exits 0"                           '[ $rc -eq 0 ]'
ok "headless: no herdr call at all"                     '[ ! -s "$VLOG" ]'
printf 'one\ntwo\nthree\n' > "$t/h.log"
ok "headless read: tails the worker log"                '[ "$(hcall view_read "" 2 "$t/h.log")" = "$(printf "two\nthree")" ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
