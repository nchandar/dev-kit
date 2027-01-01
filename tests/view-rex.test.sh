#!/usr/bin/env bash
# Tests for the Rex backend (bin/view-rex) against a stub rex. No tokens, no real rex, no real window.
# The test sources bin/view (which loads view-rex), then calls the generic view_* dispatcher with VIEW_BE=rex.
# Usage: tests/view-rex.test.sh
set -u
unset DEVKIT_VIEW DEVKIT_VIEW_KEEP DEVKIT_VIEW_NOTIFY DEVKIT_DRYRUN DEVKIT_MODE
here=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
run="$t/run"; mkdir -p "$run"
export REX_SESSION=ses_t VIEW_RUN_DIR="$run"
export VLOG="$t/rex.log" OLOG="$t/osascript.log"
: > "$VLOG"; : > "$OLOG"
hs="$t/stub"; mkdir -p "$hs"
export DEVKIT_VIEW_OSASCRIPT="$hs/osascript" # tests never reach the real notifier
cat > "$hs/rex" <<'S'
#!/usr/bin/env bash
[ "${1:-}" = --timeout ] && shift 2
printf '%s\n' "$*" >> "$VLOG"
case "${1:-}" in
  window) [ "${2:-}" = new ] || exit 3
    [ -z "${STUB_WIN_FAIL:-}" ] || { echo "${STUB_WIN_OUT:-boom: rex window new}"; exit 1; }
    echo "${STUB_WIN_OUT:-{\"window_id\":\"win1\",\"block_ids\":[\"blk1\"]\}}";;
  block) case "${2:-}" in
      call) [ -z "${STUB_STATE_FAIL:-}" ] || exit 4
        cat "${STUB_STATUS_FILE:-/dev/null}";;
      inspect) [ -z "${STUB_GONE:-}" ] || exit 7;;
      close) :;;
      *) exit 3;;
    esac;;
  capture) printf '%b' "${STUB_PANE:-line1\nline2\nline3}";;
  send) [ -z "${STUB_SEND_FAIL:-}" ] || exit 5;;
  send-key) [ -z "${STUB_KEY_FAIL:-}" ] || exit 6;;
  close) :;;
esac
S
chmod +x "$hs/rex"
cat > "$hs/sleep" <<'S'
#!/bin/sh
printf 'sleep %s\n' "$*" >> "$VLOG"
S
chmod +x "$hs/sleep"
cat > "$hs/osascript" <<'S'
#!/bin/sh
printf 'osascript %s\n' "$*" >> "$OLOG"
S
chmod +x "$hs/osascript"
cat > "$hs/opencode" <<'S'
#!/bin/sh
:
S
chmod +x "$hs/opencode"
cat > "$hs/fakecli" <<'S'
#!/bin/sh
printf '%s|%s|%s|%s\n' "$A" "$B" "$C" "$D" > "$OUT"
printf '%s\n' "$@" > "$ARGS"
S
chmod +x "$hs/fakecli"
# helpers: each case runs in its own subshell, so VIEW_BE and the backend globals never leak
runx() { ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; "$@" ); }
ox() { ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; view_open "$@"; printf 'rc=%s tab=%s pane=%s err=%s' "$?" "$vtab" "$vpane" "$VIEW_ERR" ); }
px() { ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; view_open px claude ship /w tui /log "" ""; view_prompt px "$1" ); }
xopen() { ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; export DEVKIT_DRYRUN=1; view_open "$@"; printf 'rc=%s tab=%s pane=%s err=%s' "$?" "$vtab" "$vpane" "$VIEW_ERR" ); }
stfile() { printf '%s' "$1" > "$t/status.json"; export STUB_STATUS_FILE="$t/status.json"; }
# GNU first: GNU stat's -f means "filesystem status" and writes a dump to stdout, so a BSD-first
# probe leaks that dump into an exact-mode assertion. BSD stat has no -c and fails on stderr.
mode_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null; }

# --- open, tui: one window, a bootstrap that waits for the launcher, ids parsed from --json
: > "$VLOG"; out=$(ox o1 claude ship /w tui /log/o1.log "" "")
ok "rex open tui: parses window and block, exits 0"      'echo "$out" | grep -q "^rc=0 tab=win1 pane=blk1 err=$"'
ok "rex open tui: explicit session, label, cwd, no focus, keep open, json" 'grep -q "^window new -s ses_t o1 · claude · ship -c /w --focus=false --keep-open --json -- sh -c " "$VLOG"'
ok "rex open tui: the command waits up to 60 s then runs the launcher" 'grep -qF "seq 1 600" "$VLOG" && grep -q "exec sh" "$VLOG" && grep -qF "$run/o1.launch" "$VLOG"'
ok "rex open: never runs rex new"                        '! grep -qE "^new( |$)" "$VLOG"'
: > "$VLOG"; out=$(STUB_WIN_OUT='{
  "window_id": "win9",
  "block_ids": [
    "blk9"
  ]
}' ox o9 claude ship /w tui /log "" "")
ok "rex open: pretty-printed --json is parsed too"       'echo "$out" | grep -q "^rc=0 tab=win9 pane=blk9 err=$"'
: > "$VLOG"; out=$(STUB_WIN_OUT='{"window_id":"win1","block_ids":[]}' ox o2 claude ship /w tui /log "" "")
ok "rex open: a window with no block fails, tab kept, err named" 'echo "$out" | grep -q "^rc=1 tab=win1 pane= err=.*rex answered but gave no block$"'
: > "$VLOG"; out=$(STUB_WIN_FAIL=1 STUB_WIN_OUT="boom: no server" ox o3 claude ship /w tui /log "" "")
ok "rex open: the call's own text leads the reason, one line" 'echo "$out" | grep -q "^rc=1 tab= pane= err=boom: no server; rex answered but gave no block$"'
out=$( ( unset REX_SESSION; ox o4 claude ship /w tui /log "" "" ) )
ok "rex open: an unset REX_SESSION fails loudly"         'echo "$out" | grep -q "^rc=1 tab= pane= err=REX_SESSION is not set$"'
out=$( ( unset VIEW_RUN_DIR; ox o5 claude ship /w tui /log "" "" ) )
ok "rex open: an unset VIEW_RUN_DIR fails loudly"        'echo "$out" | grep -q "^rc=1 tab= pane= err=VIEW_RUN_DIR is not set; no launcher path$"'

# --- open, tail: the window follows the log, attaches opencode, closes itself when the spawn goes
: > "$VLOG"; out=$(ox t1 fake ship /w tail /log/t1.log "" "do the thing")
ok "rex open tail: parses the ids"                       'echo "$out" | grep -q "^rc=0 tab=win1 pane=blk1 "'
ok "rex open tail: the window tails the worker log"      'grep -q "sh -c " "$VLOG" && grep -q "tail -n +1 -f ./log/t1.log." "$VLOG"'
ok "rex open tail: the window closes by its own block when the spawn goes" 'grep -q "kill -0 [0-9]" "$VLOG" && grep -q "block close -s .ses_t. .\$REX_BLOCK." "$VLOG" && ! grep -q "window close" "$VLOG"'
: > "$VLOG"; DEVKIT_VIEW_KEEP=1 ox t2 fake ship /w tail /log/t2.log "" "x" >/dev/null
ok "rex open tail: DEVKIT_VIEW_KEEP keeps it open"       '! grep -qE "block close|window close" "$VLOG"'
: > "$VLOG"; ox t3 opencode ship /w tail /log/t3.log ses_x "x" >/dev/null
ocl="$hs/opencode"; execpat="exec '$ocl' -s 'ses_x'"; listpat="'$ocl' session list"
ok "rex open tail: opencode attaches with the resolved quoted path, then falls back to the log" 'grep -qF "$execpat" "$VLOG" && grep -qF "$listpat" "$VLOG" && grep -q "exec tail -n +1 -f ./log/t3.log." "$VLOG"'
ocspace="$t/oc dir"; mkdir -p "$ocspace"; cp "$hs/opencode" "$ocspace/opencode"; chmod +x "$ocspace/opencode"
spaced="$ocspace/opencode"; spaceexec="exec '$spaced' -s 'ses_q'"; spacelist="'$spaced' session list"
: > "$VLOG"; ( export PATH="$ocspace:$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; view_open ts opencode ship /w tail /log/ts.log ses_q "x" ) >/dev/null
ok "rex open tail: a space in the opencode path stays one quoted word" 'grep -qF "$spaceexec" "$VLOG" && grep -qF "$spacelist" "$VLOG"'
: > "$VLOG"; ( export VIEW_OPENCODE_BIN="$spaced" PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; view_open tv opencode ship /w tail /log/tv.log ses_q "x" ) >/dev/null
ok "rex open tail: a path resolved by spawn is used verbatim" 'grep -qF "$spaceexec" "$VLOG" && grep -qF "$spacelist" "$VLOG"'
out=$( ( unset VIEW_RUN_DIR; ox t9 sh ship /w tail /log/t9.log "" "" ) )
ok "rex open tail: needs no VIEW_RUN_DIR (no launcher)"  'echo "$out" | grep -q "^rc=0 tab=win1 pane=blk1 err=$"'

# --- dry run: the plan, no call, no launcher
: > "$VLOG"; out=$(xopen d1 claude ship /w tui /log "" "")
ok "rex open: a dry run prints the plan, no call"        'echo "$out" | grep -q "^window new -s ses_t d1 · claude · ship -c /w --focus=false --keep-open --json -- " && echo "$out" | grep -q "^rc=0 tab= pane= err=$" && [ ! -s "$VLOG" ]'
out=$( ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; export DEVKIT_DRYRUN=1; view_prompt d1 "hello there"; view_start d1 claude blk1 --auto ) )
ok "rex dry run: prompt and start print their plans, nothing is sent or written" 'echo "$out" | grep -q "^send d1 hello there; send-key d1 enter$" && echo "$out" | grep -q "^launch .*d1.launch exec claude --auto$"'

# --- state: the app-level record, never the per-session one; empty and rc 1 when there is no record
stfile '{"records":[{"state":"working","app":"opencode","id":"ses_a"},{"state":"idle","app":"opencode","id":""}]}'
ok "rex state: reads the app-level record, not the session record" '[ "$(runx view_state s1 blk1)" = idle ]'
stfile '{"records":[{"state":"blocked","app":"opencode","id":"ses_a"},{"state":"working","app":"opencode","id":null}]}'
ok "rex state: a null id is the app-level record"        '[ "$(runx view_state s1 blk1)" = working ]'
stfile '{"records":[{"state":"done","app":"codex"}]}'
ok "rex state: a record with no id field is app-level"   '[ "$(runx view_state s1 blk1)" = done ]'
stfile '{"records":[{"state":"error","app":"claude","id":""}]}'
ok "rex state: the raw word is printed"                  '[ "$(runx view_state s1 blk1)" = error ]'
stfile '{"records":[{"state":"working","app":"opencode","id":"ses_a"}]}'
out=$(runx view_state s1 blk1); rc=$?
ok "rex state: only a session record means no record, rc 1" '[ -z "$out" ] && [ $rc -ne 0 ]'
stfile '{"records":[]}'
out=$(runx view_state s1 blk1); rc=$?
ok "rex state: an empty records list, empty and rc 1"    '[ -z "$out" ] && [ $rc -ne 0 ]'
stfile '{"records":[]}'
out=$(STUB_STATE_FAIL=1 runx view_state s1 blk1); rc=$?
ok "rex state: a failed call, empty and rc 1"            '[ -z "$out" ] && [ $rc -ne 0 ]'
stfile '{
  "records": [
    {"state": "working", "app": "codex", "id": "ses_b"},
    {"state": "idle", "app": "codex", "id": ""}
  ]
}'
ok "rex state: pretty-printed records are split too"     '[ "$(runx view_state s1 blk1)" = idle ]'
: > "$VLOG"; runx view_state s1 blk1 >/dev/null
ok "rex state: the exact session-scoped call"            'grep -qx "block call -s ses_t --block blk1 program_status" "$VLOG"'

# --- alive, read: positionally scoped inspect; capture --trim then the last n lines
: > "$VLOG"; runx view_alive blk1; rc=$?
ok "rex alive: a live block exits 0"                     '[ $rc -eq 0 ] && grep -qx "block inspect -s ses_t blk1" "$VLOG"'
STUB_GONE=1 runx view_alive blk1 >/dev/null 2>&1; rc=$?
ok "rex alive: a gone block exits non-zero"              '[ $rc -ne 0 ]'
: > "$VLOG"; out=$(runx view_read blk1 2 /log)
ok "rex read: capture --trim, then the last n lines"     '[ "$out" = "$(printf "line2\nline3")" ] && grep -qx "capture -s ses_t --block blk1 --trim" "$VLOG"'

# --- close, notify: the window close's rc is ignored; notify is osascript or nothing
: > "$VLOG"; runx view_close win1; rc=$?
ok "rex close: window close by id, exits 0"             '[ $rc -eq 0 ] && grep -qx "window close -s ses_t win1" "$VLOG"'
STUB_WIN_FAIL=1 runx view_close win1; rc=$?
ok "rex close: a failing close still exits 0"            '[ $rc -eq 0 ]'
: > "$OLOG"; runx view_notify "c1 done" "claude ship: /h.md" done
ok "rex notify: the override notifier gets the title and body" 'grep -q "c1 done" "$OLOG" && grep -q "claude ship: /h.md" "$OLOG"'
out=$( ( unset DEVKIT_VIEW_OSASCRIPT; . "$here/bin/view-rex" || exit 99; view_rex_osa ) )
ok "rex notify: the default is the fixed system osascript" '[ -x /usr/bin/osascript ] && [ "$out" = /usr/bin/osascript ] || [ ! -x /usr/bin/osascript ] && [ "$out" = "$(command -v osascript)" ]'
out=$( ( export PATH="$hs:$PATH"; unset DEVKIT_VIEW_OSASCRIPT; . "$here/bin/view-rex" || exit 99; view_rex_osa /no/such/osascript ) )
ok "rex notify: falls back to PATH when the fixed binary is absent" '[ "$out" = "$hs/osascript" ]'
out=$( ( export PATH="$hs:$PATH" DEVKIT_VIEW_OSASCRIPT="$hs/osascript"; . "$here/bin/view-rex" || exit 99; view_rex_osa ) )
ok "rex notify: an explicit DEVKIT_VIEW_OSASCRIPT wins"   '[ "$out" = "$hs/osascript" ]'

# --- start: the launcher is the only env path, written atomically and safe against quoting
printf x > "$t/m700"; printf x > "$t/m644"; chmod 700 "$t/m700"; chmod 644 "$t/m644"
ok "rex start: the mode read reports the real 0700 and 0644, not a constant" '[ "$(mode_of "$t/m700")" = 700 ] && [ "$(mode_of "$t/m644")" = 644 ]'
: > "$VLOG"
( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex
  view_open l1 fakecli ship /w tui /log "" "" --env "A=has space" "B=a'b" --env "C=\$(touch $t/pwned)" "D=*?[x]"
  view_start l1 fakecli blk1 --auto "two words" 'q"uote'
  mode_of "$run/l1.launch" > "$t/mode"
  cp "$run/l1.launch" "$t/launcher"
  OUT="$t/out" ARGS="$t/args" sh "$run/l1.launch" ) >/dev/null 2>&1
mode=$(cat "$t/mode" 2>/dev/null)
ok "rex start: writes one launcher, mode 0700, no temp file left" '[ "$mode" = 700 ] && [ -s "$t/launcher" ] && ! ls "$run"/l1.launch.tmp.* >/dev/null 2>&1'
ok "rex start: the launcher removes itself once read"      '[ ! -e "$run/l1.launch" ] && sed -n 2p "$t/launcher" | grep -qx "rm -f -- \"\$0\""'
ok "rex start: the launcher is a sh script that execs the resolved cli" 'head -n 1 "$t/launcher" | grep -qx "#!/bin/sh" && grep -q "^exec .$hs/fakecli. .--auto. .two words. .q.uote.$" "$t/launcher"'
( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; view_start l3 nosuchcli blk1 --auto ) >/dev/null 2>&1
ok "rex start: a cli not found on PATH stays the bare name" 'grep -qx "exec .nosuchcli. .--auto." "$run/l3.launch"'
ok "rex start: hostile env values reach the cli byte for byte (a trailing newline is not kept: the shell strips it)" '[ "$(cat "$t/out")" = "has space|a'\''b|\$(touch $t/pwned)|*?[x]" ]'
ok "rex start: a \$(...) value is never run"             '[ ! -e "$t/pwned" ]'
ok "rex start: args with spaces and quotes stay one word each" '[ "$(cat "$t/args")" = "$(printf "%s\n" --auto "two words" "q\"uote")" ]'
: > "$t/hijack"; rm -f "$run/l2.launch"
( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex
  ln -s "$t/hijack" "$run/l2.launch.tmp.$$"
  view_start l2 fakecli blk1 --auto ) >/dev/null 2>&1
ok "rex start: a planted old temp-name symlink is not followed" '[ ! -s "$t/hijack" ] && [ -f "$run/l2.launch" ]'
ok "rex start: the launcher replacing an old temp name is still exactly 0700" '[ "$(mode_of "$run/l2.launch")" = 700 ]'
: > "$VLOG"
out=$( ( unset VIEW_RUN_DIR; . "$here/bin/view-rex" || exit 99; view_rex_start b1 claude blk1 --auto ); rc=$?; echo "rc=$rc" )
ok "rex start: without VIEW_RUN_DIR it fails and writes nothing" '[ "$out" = "rc=1" ]'
out=$( ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; export DEVKIT_DRYRUN=1; view_start d1 claude blk1 --auto ) )
ok "rex start: a dry run prints the plan, writes no launcher" 'echo "$out" | grep -q "^launch .*d1.launch exec claude --auto$" && [ ! -e "$run/d1.launch" ]'
out=$( ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; export DEVKIT_DRYRUN=1; view_prompt d1 "hello there" ) )
ok "rex prompt: a dry run prints the plan, no call"      '[ "$out" = "send d1 hello there; send-key d1 enter" ]'
out=$( ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; view_open b2 claude ship /w tui /log "" "" --env "NOEQUALS"; rc=$?; echo "rc=$rc err=$VIEW_ERR" ) )
ok "rex open: a pair without = is rejected by name"      '[ "$out" = "rc=1 err=bad env pair without =: NOEQUALS" ]'

# --- prompt: wait for an idle/done state, then send, a real pause, then enter; the call's own rc is the failure
stfile '{"records":[{"state":"idle","app":"claude"}]}'
: > "$VLOG"
( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex
  view_open p1 claude ship /w tui /log "" ""; view_prompt p1 "hello there" ) >/dev/null 2>&1
ok "rex prompt: send, sleep 0.5, then send-key enter"     '[ "$(tail -n 3 "$VLOG")" = "$(printf "send -s ses_t -b blk1 hello there\nsleep 0.5\nsend-key -s ses_t -b blk1 enter")" ]' # sleep-ok: asserts the pause between send and enter
: > "$VLOG"
STUB_SEND_FAIL=1 px "hello there" >/dev/null 2>&1; rc=$?
ok "rex prompt: a failed send exits non-zero, no key sent" '[ $rc -ne 0 ] && [ "$(tail -n 1 "$VLOG")" = "send -s ses_t -b blk1 hello there" ]'
: > "$VLOG"
STUB_KEY_FAIL=1 px "hello there" >/dev/null 2>&1; rc=$?
ok "rex prompt: a failed enter exits non-zero"            '[ $rc -ne 0 ]'
out=$(runx view_prompt p9 "x"); rc=$?
ok "rex prompt: no block from open means no send, rc 1"   '[ -z "$out" ] && [ $rc -ne 0 ]'
# readiness: a blocked dialog or a still-starting TUI gets no keystroke; a working agent does (the
# todo nudge lands while the worker is busy), and the deadline names the state it saw
stfile '{"records":[{"state":"working","app":"claude"}]}'; : > "$VLOG"
ok "rex prompt: a working agent is ready and sends"       '[ "$(px "hello there" 2>/dev/null; echo rc=$?)" = "rc=0" ] && grep -q "^send " "$VLOG" && grep -q "^send-key " "$VLOG"'
stfile '{"records":[{"state":"idle","app":"claude"}]}'; : > "$VLOG"
ok "rex prompt: an idle agent is ready and sends"         '[ "$(px "hello there" 2>/dev/null; echo rc=$?)" = "rc=0" ] && grep -q "^send " "$VLOG"'
stfile '{"records":[{"state":"blocked","app":"claude"}]}'; : > "$VLOG"
s=$(date +%s); out=$(DEVKIT_VIEW_READY=1 px "hello there" 2>&1); rc=$?; el=$(( $(date +%s) - s ))
ok "rex prompt: a blocked agent waits, then is refused by name" '[ $rc -ne 0 ] && echo "$out" | grep -q "agent not ready (state=blocked)" && [ "$el" -ge 1 ]'
ok "rex prompt: a blocked agent gets no send and no enter" '! grep -q "^send" "$VLOG"'
stfile '{"records":[{"id":"ses_only","state":"idle","app":"claude"}]}'; : > "$VLOG"
s=$(date +%s); out=$(DEVKIT_VIEW_READY=1 px "hello there" 2>&1); rc=$?; el=$(( $(date +%s) - s ))
ok "rex prompt: no app-level record waits, then fails with state=unknown" '[ $rc -ne 0 ] && echo "$out" | grep -q "agent not ready (state=unknown)" && [ "$el" -ge 1 ]'
ok "rex prompt: no record gets no send and no enter"      '! grep -q "^send" "$VLOG"'
stfile '{"records":[{"state":"done","app":"claude"}]}'
ok "rex prompt: a done state is ready and sends"          '[ "$(px "hello there" 2>/dev/null; echo rc=$?)" = "rc=0" ] && grep -q "^send " "$VLOG"'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
