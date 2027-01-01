#!/usr/bin/env bash
# Tests for the view driver (bin/view, bin/view-herdr, bin/view-headless) against a stub herdr and a stub rex.
# No tokens, no real herdr, no real rex. Every case sources bin/view in its own subshell with the stubs first on
# PATH, so globals never leak between cases.
# Usage: tests/view.test.sh
set -u
unset DEVKIT_VIEW DEVKIT_VIEW_KEEP DEVKIT_VIEW_NOTIFY DEVKIT_DRYRUN DEVKIT_MODE REX_SESSION DEVKIT_DEPTH DEVKIT_WORKER REX_BLOCK DEVKIT_DIR DEVKIT_TASK DEVKIT_DESK HERDR_WORKSPACE_ID # a developer's own Rex pane, task or desk must not leak into the cases
unset CLAUDE_CODE_SESSION_ID
here=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); export HOME=$(mktemp -d); trap 'rm -rf "$t" "$HOME"' EXIT
export VLOG="$t/herdr.log"; : > "$VLOG"
export RLOG="$t/rex.log"; : > "$RLOG"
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
  "pane read") printf '%s\n' "${STUB_PANE:-last screen line}";;
  "workspace create") [ -z "${STUB_WS_FAIL:-}" ] || { [ -z "${STUB_WS_OUT:-}" ] || echo "$STUB_WS_OUT" >&2; exit 1; }
    [ -z "${STUB_WS_OUT:-}" ] || echo "$STUB_WS_OUT" >&2
    [ -z "${STUB_NO_WSP:-}" ] || { echo '{"result":{"workspace":{"workspace_id":"w9","label":"alpha"},"tab":{"tab_id":"w9:t1"}}}'; exit; }
    echo '{"result":{"type":"workspace_created","workspace":{"workspace_id":"w9","label":"alpha"},"tab":{"tab_id":"w9:t1"},"root_pane":{"pane_id":"w9:p1","tab_id":"w9:t1"}}}';;
  "workspace get") [ -z "${STUB_WS_GET_FAIL:-}" ] || exit 1
    if [ -n "${STUB_WS_GET:-}" ]; then printf '%s\n' "$STUB_WS_GET"; else echo '{"result":{"type":"workspace_info","workspace":{"workspace_id":"w9","label":"alpha"}}}'; fi;;
  "workspace close") [ -z "${STUB_WS_CLOSE_FAIL:-}" ] || exit 1;;
esac
exit
S
chmod +x "$hs/herdr"
# stub rex: the selection probe is `--timeout 3s session inspect SESSION`; REX_DOWN=1 fails it. Real rex has no
# `ls -s` (live: "unknown shorthand flag: 's' in -s", rc 2), so the stub rejects it the same way
cat > "$hs/rex" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RLOG"
case "$*" in
  "--timeout 3s session inspect "*) exit "${REX_DOWN:-0}";;
  "--timeout 3s ls -s "*) exit 2;;
  "--timeout 3s ls --json") printf '{\n  "sessions": [\n    {\n      "session_id": "ses_a",\n      "label": "a"\n    },\n    {\n      "session_id": "ses_b",\n      "label": "b"\n    }\n  ]\n}\n'; exit "${REX_DOWN:-0}";;
  "--timeout 3s block ls -s ses_a -q --short=false") printf 'blk_a1\n'; exit "${REX_DOWN:-0}";;
  "--timeout 3s block ls -s ses_b -q --short=false") printf 'blk_b1\nblk_b2\n'; exit "${REX_DOWN:-0}";;
esac
exit
S
chmod +x "$hs/rex"
cat > "$hs/opencode" <<'S'
#!/usr/bin/env bash
:
S
chmod +x "$hs/opencode"
# helpers: each one prints the driver's result from inside a subshell
pick() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; if view_pick; then printf 'up:%s' "$VIEW_BE"; else printf 'down:%s' "$VIEW_BE"; fi ); }
plan() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick plan; printf '%s' "$VIEW_BE" ); }
open() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick; view_open "$@"; printf 'rc=%s tab=%s pane=%s err=%s' "$?" "$vtab" "$vpane" "$VIEW_ERR" ); }
dopen() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick plan; view_open "$@"; printf 'rc=%s tab=%s pane=%s err=%s' "$?" "$vtab" "$vpane" "$VIEW_ERR" ); }
hopen() { ( export PATH="$hs:$PATH" DEVKIT_VIEW=off; . "$here/bin/view" || exit 99; view_pick; view_open "$@"; printf 'rc=%s tab=%s pane=%s' "$?" "$vtab" "$vpane" ); }
call() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick; "$@" ); }
dcall() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick plan; "$@" ); }
hcall() { ( export PATH="$hs:$PATH" DEVKIT_VIEW=off; . "$here/bin/view" || exit 99; view_pick; "$@" ); }
wsopen() { ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick; view_ws_open "$@"; printf 'rc=%s ws=%s tab=%s pane=%s err=%s' "$?" "${vws:-}" "${vtab:-}" "${vpane:-}" "${VIEW_ERR:-}" ); }
title() { printf 'line %s' "$(seq -s ' ' 1 20)"; }

# --- selection: herdr when it answers, headless for DEVKIT_VIEW=off or a down server, and a plan never probes
: > "$VLOG"; ok "view_pick: a live herdr is the backend"        '[ "$(pick)" = up:herdr ] && grep -q "^tab list$" "$VLOG"'
: > "$VLOG"; ok "view_pick: DEVKIT_VIEW=off is headless, no probe" '[ "$(DEVKIT_VIEW=off pick)" = down:headless ] && [ ! -s "$VLOG" ]'
: > "$VLOG"; ok "view_pick: a down herdr is headless"           '[ "$(STUB_DOWN=1 pick)" = down:headless ]'
: > "$VLOG"; ok "view_pick plan: the interactive dry-run plan, no probe" '[ "$(plan)" = herdr ] && [ ! -s "$VLOG" ]'

# --- selection matrix: DEVKIT_VIEW x REX_SESSION x herdr up/down x rex up/down. selcase runs the driver in a
# subshell with both stubs first on PATH and prints up:X or down:X; a forced rex or a bad value exits 2.
selcase() { # view session herdr-down rex-down
  ( export PATH="$hs:$PATH"
    unset DEVKIT_VIEW REX_SESSION STUB_DOWN REX_DOWN
    [ -z "$1" ] || export DEVKIT_VIEW=$1
    [ -z "$2" ] || export REX_SESSION=$2
    export STUB_DOWN=$3 REX_DOWN=$4
    . "$here/bin/view" || exit 99
    if view_pick; then printf 'up:%s' "$VIEW_BE"; else printf 'down:%s' "$VIEW_BE"; fi ) 2>"$t/sel.err"
}
while IFS='|' read -r v s hd rd want needle; do
  : > "$VLOG"; : > "$RLOG"
  out=$(selcase "$v" "$s" "$hd" "$rd"); rc=$?
  label="select: view=${v:-unset} session=${s:-none} herdr=$([ "$hd" = 0 ] && echo up || echo down) rex=$([ "$rd" = 0 ] && echo up || echo down) -> $want"
  if [ "$want" = exit2 ]; then
    ok "$label (exit 2, names $needle)" '[ "$rc" -eq 2 ] && [ -z "$out" ] && grep -q "$needle" "$t/sel.err"'
  else
    ok "$label" '[ "$rc" -eq 0 ] && [ "$out" = "$want" ]'
  fi
done <<'T'
||0|0|up:herdr|
||1|0|down:headless|
||0|1|up:herdr|
||1|1|down:headless|
|ses_x|0|0|up:herdr|
|ses_x|1|1|down:headless|
herdr||0|0|up:herdr|
herdr|ses_x|0|0|up:herdr|
herdr||1|0|down:headless|
herdr|ses_x|1|1|down:headless|
off||0|0|down:headless|
off|ses_x|0|0|down:headless|
off||1|1|down:headless|
0||0|0|down:headless|
false|ses_x|0|0|down:headless|
no||1|1|down:headless|
rex||0|0|exit2|REX_SESSION
rex||0|1|exit2|REX_SESSION
rex|ses_x|0|0|up:rex|
rex|ses_x|1|0|up:rex|
rex|ses_x|0|1|exit2|REX_SESSION
rex|ses_x|1|1|exit2|REX_SESSION
auto||0|0|up:herdr|
auto||0|1|up:herdr|
auto||1|0|down:headless|
auto||1|1|down:headless|
auto|ses_x|0|0|up:rex|
auto|ses_x|0|1|up:herdr|
auto|ses_x|1|0|up:rex|
auto|ses_x|1|1|down:headless|
bogus||0|0|up:herdr|
bogus||1|0|down:headless|
T
# the messages a forced-down or bad value prints: what to do, and every allowed value
: > "$VLOG"; : > "$RLOG"; out=$(selcase rex "" 0 0); rc=$?
ok "select: a forced rex without REX_SESSION says what to set" '[ $rc -eq 2 ] && grep -q "REX_SESSION" "$t/sel.err" && grep -q "DEVKIT_VIEW=herdr|off" "$t/sel.err" && [ ! -s "$RLOG" ]'
: > "$VLOG"; : > "$RLOG"; out=$(selcase rex ses_x 0 1); rc=$?
ok "select: a forced rex whose probe fails names rex and the way out" '[ $rc -eq 2 ] && grep -q "rex" "$t/sel.err" && grep -q "DEVKIT_VIEW=herdr|off" "$t/sel.err"'
: > "$VLOG"; : > "$RLOG"; out=$(selcase herdr "" 1 0); rc=$?
ok "select: DEVKIT_VIEW=herdr is today's rule: down means headless, no error" '[ $rc -eq 0 ] && [ "$out" = down:headless ] && [ ! -s "$t/sel.err" ]'
: > "$VLOG"; : > "$RLOG"; out=$(selcase bogus "" 0 0); rc=$?
ok "select: an unknown DEVKIT_VIEW keeps today's herdr rule, never an error" '[ $rc -eq 0 ] && [ "$out" = up:herdr ] && [ ! -s "$t/sel.err" ] && [ ! -s "$RLOG" ]'
: > "$VLOG"; : > "$RLOG"; out=$(selcase on "" 1 0); rc=$?
ok "select: DEVKIT_VIEW=on with herdr down is headless as before, no error" '[ $rc -eq 0 ] && [ "$out" = down:headless ] && [ ! -s "$t/sel.err" ]'
# --- probes: rex only when a session is set and a backend would use it; off and today's unset rule never probe rex
: > "$VLOG"; : > "$RLOG"; out=$(selcase rex ses_x 0 0)
ok "probe: a rex selection probes once, --timeout 3s session inspect the session" '[ "$out" = up:rex ] && grep -qx -- "--timeout 3s session inspect ses_x" "$RLOG" && [ "$(wc -l < "$RLOG" | tr -d " ")" = 1 ] && [ ! -s "$VLOG" ]'
: > "$VLOG"; : > "$RLOG"; out=$(selcase auto "" 0 0)
ok "probe: auto without REX_SESSION never runs rex, asks herdr" '[ "$out" = up:herdr ] && [ ! -s "$RLOG" ] && grep -qx "tab list" "$VLOG"'
: > "$VLOG"; : > "$RLOG"; out=$(selcase "" ses_x 0 0)
ok "probe: today's unset rule ignores rex, asks herdr" '[ "$out" = up:herdr ] && [ ! -s "$RLOG" ] && grep -qx "tab list" "$VLOG"'
: > "$VLOG"; : > "$RLOG"; out=$(selcase herdr ses_x 0 0)
ok "probe: a forced herdr never runs rex" '[ "$out" = up:herdr ] && [ ! -s "$RLOG" ]'
: > "$VLOG"; : > "$RLOG"; out=$(selcase off ses_x 0 0)
ok "probe: off probes neither backend" '[ "$out" = down:headless ] && [ ! -s "$VLOG" ] && [ ! -s "$RLOG" ]'
: > "$VLOG"; : > "$RLOG"; out=$(DEVKIT_VIEW=rex plan)
ok "plan: DEVKIT_VIEW=rex prints the rex plan and probes nothing" '[ "$out" = rex ] && [ ! -s "$VLOG" ] && [ ! -s "$RLOG" ]'
: > "$VLOG"; : > "$RLOG"; out=$(DEVKIT_VIEW=auto REX_SESSION=ses_x plan)
ok "plan: auto with a Rex session is the rex plan, nothing probed" '[ "$out" = rex ] && [ ! -s "$VLOG" ] && [ ! -s "$RLOG" ]'
: > "$VLOG"; : > "$RLOG"; out=$(DEVKIT_VIEW=auto plan)
ok "plan: auto without a Rex session is the herdr plan, nothing probed" '[ "$out" = herdr ] && [ ! -s "$VLOG" ] && [ ! -s "$RLOG" ]'
# --- a resumed agent can keep REX_BLOCK and lose REX_SESSION: the session holding that block is found, once
rescase() { # view block session
  ( export PATH="$hs:$PATH"; unset DEVKIT_VIEW REX_SESSION REX_BLOCK STUB_DOWN REX_DOWN
    export DEVKIT_VIEW=$1 STUB_DOWN=0 REX_DOWN=0
    [ -z "$2" ] || export REX_BLOCK=$2
    [ -z "$3" ] || export REX_SESSION=$3
    . "$here/bin/view" || exit 99
    view_pick; printf 'up:%s sess=%s' "$VIEW_BE" "${REX_SESSION:-}" ) 2>"$t/sel.err"
}
: > "$VLOG"; : > "$RLOG"; out=$(rescase rex blk_b2 ""); rc=$?
ok "resolve: no REX_SESSION, REX_BLOCK in the second session picks rex there" '[ $rc -eq 0 ] && [ "$out" = "up:rex sess=ses_b" ] && grep -qx -- "--timeout 3s session inspect ses_b" "$RLOG"'
: > "$VLOG"; : > "$RLOG"; out=$(rescase auto blk_a1 ""); rc=$?
ok "resolve: auto finds the session of REX_BLOCK too" '[ $rc -eq 0 ] && [ "$out" = "up:rex sess=ses_a" ]'
: > "$VLOG"; : > "$RLOG"; out=$(rescase rex blk_b2 ses_a); rc=$?
ok "resolve: an explicit REX_SESSION wins and nothing is listed" '[ "$out" = "up:rex sess=ses_a" ] && ! grep -q "ls --json" "$RLOG"'
: > "$VLOG"; : > "$RLOG"; out=$(rescase rex blk_gone ""); rc=$?
ok "resolve: a stale REX_BLOCK exits 2 and says REX_BLOCK names no live pane" '[ $rc -eq 2 ] && grep -q "REX_BLOCK" "$t/sel.err" && grep -q "REX_SESSION" "$t/sel.err"'

# --- cache: only a backend where each read costs a process (Rex) reuses one state read per poll cycle
ok "cache: rex reuses a state read within one poll cycle"  'DEVKIT_VIEW=rex REX_SESSION=ses_x call view_cache_state'
ok "cache: herdr reads state every time, as it always did" '! DEVKIT_VIEW=herdr call view_cache_state'
ok "cache: headless reads state every time"                '! hcall view_cache_state'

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
ocl="$hs/opencode"
execpat="exec '$ocl' -s 'ses_x'"; listpat="'$ocl' session list"
ok "herdr open tail: opencode attaches with the resolved quoted path, then falls back to the log" 'grep "^pane run" "$VLOG" | grep -qF "$execpat" && grep "^pane run" "$VLOG" | grep -qF "$listpat" && grep "^pane run" "$VLOG" | grep -q "exec tail -n +1 -f .*/log/t4.log."'
ocspace="$t/oc dir"; mkdir -p "$ocspace"; cp "$hs/opencode" "$ocspace/opencode"; chmod +x "$ocspace/opencode"
spaced="$ocspace/opencode"; spaceexec="exec '$spaced' -s 'ses_q'"; spacelist="'$spaced' session list"
: > "$VLOG"; ( export PATH="$ocspace:$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick; view_open ts opencode ship /w tail /log/ts.log ses_q "x" ) >/dev/null
ok "herdr open tail: a space in the opencode path stays one quoted word" 'grep "^pane run" "$VLOG" | grep -qF "$spaceexec" && grep "^pane run" "$VLOG" | grep -qF "$spacelist"'
: > "$VLOG"; ( export VIEW_OPENCODE_BIN="$spaced" PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; view_pick; view_open tv opencode ship /w tail /log/tv.log ses_q "x" ) >/dev/null
ok "herdr open tail: a path resolved by spawn is used verbatim" 'grep "^pane run" "$VLOG" | grep -qF "$spaceexec" && grep "^pane run" "$VLOG" | grep -qF "$spacelist"'
: > "$VLOG"; open t5 fake ship /w tail /log/t5.log "" "$(title)" >/dev/null
ok "herdr open tail: the title is the first line cut to 50 chars" 'grep "report-metadata" "$VLOG" | grep -q -- "--title t5: line 1 2 3 4 5 6 7 8 9 10 11 12 13 14"'
: > "$VLOG"; out=$(STUB_TAB_FAIL=1 open t6 fake ship /w tail /log/t6.log "" "x")
ok "herdr open tail: a failed tab create means no pane, no decoration" '[ -n "$out" ] && ! grep -q "^pane " "$VLOG"'

# --- herdr helper tabs land in the lead's workspace when HERDR_WORKSPACE_ID is set; unset, calls stay byte-identical
: > "$VLOG"; out=$(HERDR_WORKSPACE_ID=w1 open hw1 claude ship /w tui /log "" "")
ok "herdr open tui: HERDR_WORKSPACE_ID passes --workspace to tab create" 'echo "$out" | grep -q "^rc=0 " && grep -qx "tab create --workspace w1 --label hw1 · claude · ship --cwd /w --no-focus" "$VLOG"'
: > "$VLOG"; HERDR_WORKSPACE_ID=w1 open hw2 fake ship /w tail /log/hw2.log "" "x" >/dev/null
ok "herdr open tail: HERDR_WORKSPACE_ID passes --workspace to tab create" 'grep -qx "tab create --workspace w1 --label hw2 · fake · ship --cwd /w --no-focus" "$VLOG"'
: > "$VLOG"; out=$(HERDR_WORKSPACE_ID=w1 DEVKIT_DRYRUN=1 dopen hw3 claude ship /w tui /log "" "")
ok "herdr open: dry run includes --workspace when set" 'echo "$out" | grep -q "^tab create --workspace w1 --label hw3 · claude · ship --cwd /w --no-focus $" && [ ! -s "$VLOG" ]'
: > "$VLOG"; open hw4 claude ship /w tui /log "" ""
ok "herdr open: without HERDR_WORKSPACE_ID the call stays byte-identical" 'grep -qx "tab create --label hw4 · claude · ship --cwd /w --no-focus" "$VLOG" && ! grep -q -- "--workspace" "$VLOG"'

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

# --- helper names carry the desk prefix so two desks on one herdr server never clash
: > "$VLOG"; DEVKIT_DESK=alpha call view_start s1 claude X:p9 --auto -s ses_x
ok "herdr start: DEVKIT_DESK prefixes the agent name" 'grep -qx "agent start alpha_s1 --kind claude --pane X:p9 -- --auto -s ses_x" "$VLOG"'
: > "$VLOG"; DEVKIT_DESK=alpha call view_prompt s1 "hello there"
ok "herdr prompt: DEVKIT_DESK prefixes the agent name" 'grep -qx "agent prompt alpha_s1 hello there" "$VLOG"'
: > "$VLOG"; out=$(DEVKIT_DESK=alpha STUB_STATUS=blocked call view_state s1 X:p9)
ok "herdr state: DEVKIT_DESK reads the prefixed agent name" '[ "$out" = blocked ] && grep -qx "agent get alpha_s1" "$VLOG"'
: > "$VLOG"; DEVKIT_DESK=alpha call view_state s1 X:p9 claude idle done
ok "herdr state publish: DEVKIT_DESK prefixes the message id" 'grep -qx "pane report-agent --source dev-kit --agent claude --state idle --message alpha_s1: done X:p9" "$VLOG"'
: > "$VLOG"; out=$(DEVKIT_DESK=alpha DEVKIT_DRYRUN=1 dcall view_start d1 claude X:p9 --auto)
ok "herdr start: a dry run uses the desk-prefixed agent name" 'echo "$out" | grep -q "^agent start alpha_d1 --kind claude --pane X:p9 -- --auto $" && [ ! -s "$VLOG" ]'
: > "$VLOG"; out=$(DEVKIT_DESK=alpha DEVKIT_DRYRUN=1 dcall view_prompt d1 "hi")
ok "herdr prompt: a dry run uses the desk-prefixed agent name" 'echo "$out" | grep -q "^agent prompt alpha_d1 hi$" && [ ! -s "$VLOG" ]'
: > "$VLOG"; DEVKIT_DESK=alpha call view_start b-fix claude X:p9 --auto
DEVKIT_DESK=alpha-b call view_start fix claude X:p9 --auto
c1=$(grep '^agent start ' "$VLOG" | sed -n '1s/^agent start \([^ ]*\) .*/\1/p')
c2=$(grep '^agent start ' "$VLOG" | sed -n '2s/^agent start \([^ ]*\) .*/\1/p')
ok "herdr names: dash-split desk and helper pairs stay unambiguous" '[ -n "$c1" ] && [ -n "$c2" ] && [ "$c1" != "$c2" ] && [ ${#c1} -le 32 ] && [ ${#c2} -le 32 ]'
longd=desk-261231-215630-0b9a
: > "$VLOG"; DEVKIT_DESK=$longd call view_start helper-one claude X:p9 --auto
DEVKIT_DESK=$longd call view_start helper-two claude X:p9 --auto
n1=$(grep '^agent start ' "$VLOG" | sed -n '1s/^agent start \([^ ]*\) .*/\1/p')
n2=$(grep '^agent start ' "$VLOG" | sed -n '2s/^agent start \([^ ]*\) .*/\1/p')
ok "herdr names: long desk+id names fit 32 chars and stay distinct" '[ -n "$n1" ] && [ -n "$n2" ] && [ ${#n1} -le 32 ] && [ ${#n2} -le 32 ] && [ "$n1" != "$n2" ] && case $n1 in "$longd"-*) true;; *) false;; esac && case $n2 in "$longd"-*) true;; *) false;; esac'
: > "$VLOG"; DEVKIT_DESK=$longd call view_prompt helper-one hi; DEVKIT_DESK=$longd STUB_STATUS=blocked call view_state helper-one X:p9 >/dev/null
ok "herdr names: start, prompt and state agree on the long prefixed name" 'grep -qx "agent prompt $n1 hi" "$VLOG" && grep -qx "agent get $n1" "$VLOG"'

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

# --- view_norm_state: the only four words spawn knows, plus the safe default. Pure: no backend call, no globals.
norm() { ( . "$here/bin/view" || exit 99; view_norm_state "$1" "$2" ); }
while IFS='|' read -r b raw want; do
  ok "norm: $b '${raw}' -> $want" '[ "$(norm "$b" "$raw")" = "$want" ]'
done <<'T'
herdr|working|working
herdr|idle|idle
herdr|done|idle
herdr|blocked|blocked
herdr|error|unknown
herdr|clear|unknown
herdr|unknown|unknown
herdr||unknown
herdr|Working|unknown
rex|working|working
rex|idle|idle
rex|done|idle
rex|blocked|blocked
rex|error|unknown
rex|clear|unknown
rex||unknown
rex|unknown|unknown
rex|blocked-permission|unknown
nope|working|unknown
T
: > "$VLOG"; : > "$RLOG"; out=$(norm herdr working)
ok "norm: no backend call at all"                      '[ "$out" = working ] && [ ! -s "$VLOG" ] && [ ! -s "$RLOG" ]'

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

# --- herdr workspaces for desks: open, ownership by label (ids may be reused), close, and the question on screen
: > "$VLOG"; out=$(wsopen alpha /repo/wt DEVKIT_DESK=alpha A=1)
ok "herdr ws_open: creates a labeled workspace without focus and passes env pairs" 'grep -qx "workspace create --label alpha --cwd /repo/wt --no-focus --env DEVKIT_DESK=alpha --env A=1" "$VLOG"'
ok "herdr ws_open: parses workspace, tab and pane ids, exits 0" 'echo "$out" | grep -q "^rc=0 ws=w9 tab=w9:t1 pane=w9:p1 err=$"'
out=$(STUB_NO_WSP=1 wsopen beta /w)
ok "herdr ws_open: a workspace with no pane fails and keeps the workspace id" 'echo "$out" | grep -q "^rc=1 ws=w9 tab=w9:t1 pane= err=.*herdr answered but gave no pane$"'
out=$(STUB_WS_FAIL=1 STUB_WS_OUT="boom: w" wsopen gamma /w)
ok "herdr ws_open: a failed call keeps its own error and says no workspace" 'echo "$out" | grep -q "^rc=1 ws= tab= pane= err=boom: w; herdr answered but gave no workspace$"'
call view_ws_owns w9 alpha; rc=$?
ok "herdr ws_owns: the matching label owns the workspace" '[ $rc -eq 0 ]'
: > "$VLOG"; STUB_WS_GET='{"result":{"type":"workspace_info","workspace":{"workspace_id":"w9","label":"other"}}}' call view_ws_owns w9 alpha; rc=$?
ok "herdr ws_owns: a reused id under another label does not own it" '[ $rc -ne 0 ] && grep -qx "workspace get w9" "$VLOG"'
: > "$VLOG"; STUB_WS_GET_FAIL=1 call view_ws_owns w9 alpha; rc=$?
ok "herdr ws_owns: a gone workspace is not owned" '[ $rc -ne 0 ] && grep -qx "workspace get w9" "$VLOG"'
: > "$VLOG"; call view_ws_close w9; rc=$?
ok "herdr ws_close: closes the workspace by id" '[ $rc -eq 0 ] && grep -qx "workspace close w9" "$VLOG"'
: > "$VLOG"; STUB_WS_CLOSE_FAIL=1 call view_ws_close w9 >/dev/null 2>&1; rc=$?
ok "herdr ws_close: a failed close returns non-zero" '[ $rc -ne 0 ] && grep -qx "workspace close w9" "$VLOG"'
qscreen='────────────────────────────────────────────────────────────────────────────────
←  ☐ Letter  ☐ Number  ✔ Submit  →

Pick a letter

❯ 1. Alpha
     The first letter option.
  2. Beta
     The second letter option.
  3. Type something.
────────────────────────────────────────────────────────────────────────────────
  4. Chat about this

Enter to select · Tab/Arrow keys to navigate · Esc to cancel'
: > "$VLOG"; out=$(STUB_STATUS=blocked STUB_PANE="$qscreen" call view_question alpha X:p9)
ok "herdr question: a blocked AskUserQuestion prints only its question" '[ "$out" = "Pick a letter" ]'
ok "herdr question: reads the agent state by name and the screen by pane" 'grep -qx "agent get alpha" "$VLOG" && grep -qx "pane read --source recent-unwrapped --lines 80 X:p9" "$VLOG"'
: > "$VLOG"; out=$(STUB_STATUS=working STUB_PANE="$qscreen" call view_question alpha X:p9)
ok "herdr question: a working agent prints nothing and reads no screen" '[ -z "$out" ] && grep -qx "agent get alpha" "$VLOG" && ! grep -q "^pane read" "$VLOG"'
: > "$VLOG"; out=$(STUB_STATUS=blocked STUB_PANE="just some output" call view_question alpha X:p9)
ok "herdr question: a blocked pane with no question dialog prints nothing" '[ -z "$out" ] && grep -qx "agent get alpha" "$VLOG" && grep -q "^pane read" "$VLOG"'
: > "$VLOG"; call view_start q1 claude X:p9 --auto; call view_prompt q1 hi; STUB_STATUS=idle call view_state q1 X:p9 >/dev/null; call view_state q1 X:p9 claude idle done
ok "herdr without DEVKIT_DESK or HERDR_WORKSPACE_ID: calls stay byte-identical" 'grep -qx "agent start q1 --kind claude --pane X:p9 -- --auto" "$VLOG" && grep -qx "agent prompt q1 hi" "$VLOG" && grep -qx "agent get q1" "$VLOG" && grep -qx "pane report-agent --source dev-kit --agent claude --state idle --message q1: done X:p9" "$VLOG" && ! grep -q -- "--workspace" "$VLOG"'

real='────────────────────────────────────────────────────────────────────────────────
  Ask · Color

  │ Which color, red or blue? This is a short wiring test of desk
  │ herdrtwo.
  ❯ 1. Blue (Recommended)
       Example: the reply reads "blue".
    2. Red
    3. Type something else

  ↑/↓ to navigate · enter to select · esc to cancel
──────────────────────────────────────────────────────────────────── herdrtwo ─
'
out=$(STUB_STATUS=idle STUB_PANE="$real" call view_question alpha X:p9)
ok "herdr question: the dialog herdr shows as idle, as Claude draws it today" '[ "$out" = "Which color, red or blue? This is a short wiring test of desk herdrtwo." ]'
out=$(STUB_STATUS=idle STUB_PANE="$real
you picked red
done
> " call view_question alpha X:p9)
ok "herdr question: a dialog that has scrolled up prints nothing" '[ -z "$out" ]'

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

# --- spawn's interactive gate: DEVKIT_MODE=interactive with headless selected exits 2, names both backends,
# and calls neither. Real bin/spawn in a scratch repo and ledger, stubs only on PATH.
mkdir -p "$t/repo" && ( cd "$t/repo" && git init -q && echo x > f.txt && git add -A \
  && git -c user.name=t -c user.email=t@t commit -qm init )
echo 'do the thing' > "$t/sb.md"
sdk="$t/spawn-dk"
spt=$(DEVKIT_DIR="$sdk" "$here/bin/ledger" start view-gate 2>/dev/null)
: > "$VLOG"; : > "$RLOG"
serr=$( cd "$t/repo" && DEVKIT_DIR="$sdk" DEVKIT_TASK="$spt" DEVKIT_VIEW=off DEVKIT_MODE=interactive \
  PATH="$hs:$PATH" "$here/bin/spawn" g1 claude "$t/sb.md" 2>&1 >/dev/null ); src=$?
ok "spawn: interactive with headless exits 2, names herdr and rex, calls neither" \
  '[ -n "$spt" ] && [ $src -eq 2 ] && echo "$serr" | grep -q "needs a running view backend" && echo "$serr" | grep -q "herdr" && echo "$serr" | grep -q "rex" && [ ! -s "$VLOG" ] && [ ! -s "$RLOG" ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
