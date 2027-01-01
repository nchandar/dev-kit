#!/usr/bin/env bash
# Tests for bin/desk and the Rex workspace/question functions in bin/view-rex.
# Fake rex, claude, osascript and herdr only; HOME and DEVKIT_DESK_HOME are scratch dirs.
# Usage: tests/desk.test.sh
set -u
unset DEVKIT_DESK DEVKIT_DIR DEVKIT_TASK DEVKIT_DEPTH DEVKIT_WORKER DEVKIT_VIEW DEVKIT_MODE DEVKIT_SETTINGS DEVKIT_DRYRUN DEVKIT_SAFE REX_SESSION REX_BLOCK CLAUDE_CODE_SESSION_ID CLAUDE_CODE_TASK_LIST_ID
unset GIT_CONFIG_COUNT
for i in 0 1 2 3 4 5 6 7 8 9; do unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"; done
here=$(cd "$(dirname "$0")/.." && pwd)
desk="$here/bin/desk"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'pkill -f "$t/stub/" 2>/dev/null; rm -rf "$t"' EXIT
export HOME="$t/home"; mkdir -p "$HOME"
printf 'feature.usage = on\n' > "$t/kit-usage-on.conf"
printf 'feature.usage = off\n' > "$t/kit-usage-off.conf"
export DEVKIT_SETTINGS="$t/kit-usage-on.conf"
export DEVKIT_DESK_HOME="$t/desks" DEVKIT_VIEW=rex
export REX_LOG="$t/rex.log" CLAUDE_LOG="$t/claude.log" OSA_LOG="$t/osa.log" HERDR_LOG="$t/herdr.log" CLAUDE_ARGS="$t/claude.args" CLAUDE_STARTED="$t/claude.started"
export REX_STATE="$t/rexstate"; mkdir -p "$REX_STATE"
printf 'probe\n' > "$REX_STATE/ses_probe.label"; export REX_SESSION=ses_probe
export HERDR_STATE="$t/herdrstate"; mkdir -p "$HERDR_STATE"
export STUB_REX_STATUS_DIR="$t/rexstatus"; mkdir -p "$STUB_REX_STATUS_DIR"
export STUB_CLAUDE_AGENTS="$t/agents.json"
: > "$REX_LOG"; : > "$CLAUDE_LOG"; : > "$OSA_LOG"; : > "$HERDR_LOG"
hs="$t/stub"; mkdir -p "$hs"
export DEVKIT_VIEW_OSASCRIPT="$hs/osascript"
cat > "$hs/rex" <<'S'
#!/usr/bin/env bash
[ "${1:-}" = --timeout ] && shift 2
printf '%s\n' "$*" >> "$REX_LOG"
case "${1:-}" in
  new)
    shift; label= cwd=; cmd=()
    while [ $# -gt 0 ]; do
      case "$1" in
        -c) cwd=${2:-}; shift 2;;
        --json) shift;;
        --env) shift 2;;
        --) shift; while [ $# -gt 0 ]; do cmd+=("$1"); shift; done;;
        -*) shift;;
        *) [ -n "$label" ] || label=$1; shift;;
      esac
    done
    [ -z "${STUB_REX_NEW_FAIL:-}" ] || { echo "${STUB_REX_NEW_ERR:-new failed}" >&2; exit 1; }
    ws="ses_$label"; win="win_$label"; blk="blk_$label"
    [ -z "${STUB_REX_NEW_OUT:-}" ] || { printf '%s\n' "$STUB_REX_NEW_OUT"; exit; }
    printf '%s' "$label" > "$REX_STATE/$ws.label"
    if [ -z "${STUB_REX_NO_BLOCK:-}" ]; then
      printf '{\n  "session_id": "%s",\n  "initial_windows": [\n    {\n      "window_id": "%s",\n      "block_ids": [\n        "%s"\n      ]\n    }\n  ]\n}\n' "$ws" "$win" "$blk"
    else
      printf '{\n  "session_id": "%s",\n  "initial_windows": [\n    {\n      "window_id": "%s",\n      "block_ids": []\n    }\n  ]\n}\n' "$ws" "$win"
    fi
    if [ -z "${STUB_REX_NO_EXEC:-}" ] && [ -z "${STUB_REX_NO_BLOCK:-}" ] && [ ${#cmd[@]} -gt 0 ]; then
      ( cd "$cwd" 2>/dev/null && exec "${cmd[@]}" ) >/dev/null 2>&1 &
    fi
    ;;
  session)
    [ "${2:-}" = inspect ] || exit 3
    shift 2; ws=
    while [ $# -gt 0 ]; do case "$1" in --json) shift;; -*) shift;; *) ws=$1; shift;; esac; done
    [ -z "${STUB_REX_INSPECT_FAIL:-}" ] || exit 1
    [ -z "${STUB_REX_INSPECT_OUT:-}" ] || { printf '%s\n' "$STUB_REX_INSPECT_OUT"; exit; }
    [ -f "$REX_STATE/$ws.label" ] || exit 1
    printf '{"session_id":"%s","label":"%s"}\n' "$ws" "$(cat "$REX_STATE/$ws.label")"
    ;;
  ls)
    [ "${2:-}" = --json ] || exit 3
    [ -z "${STUB_REX_LS_FAIL:-}" ] || exit 1
    printf '{"sessions":['
    sep=
    for f in "$REX_STATE"/*.label; do
      [ -f "$f" ] || continue
      id=${f##*/}; id=${id%.label}
      printf '%s{"session_id":"%s","label":"%s"}' "$sep" "$id" "$(cat "$f")"
      sep=,
    done
    printf ']}\n'
    ;;
  kill)
    shift; ws=$1
    [ -z "${STUB_REX_KILL_FAIL:-}" ] || exit 1
    rm -f "$REX_STATE/$ws.label"
    ;;
  block)
    [ "${2:-}" = call ] || exit 3
    shift 2; ws= blk=
    while [ $# -gt 0 ]; do case "$1" in -s) ws=$2; shift 2;; -b|--block) blk=$2; shift 2;; *) shift;; esac; done
    [ -z "${STUB_REX_CALL_FAIL:-}" ] || exit 1
    if [ -n "$ws" ] && [ -f "$STUB_REX_STATUS_DIR/$ws.json" ]; then cat "$STUB_REX_STATUS_DIR/$ws.json"
    else printf '{"records":[{"id":"","state":"idle","app":"claude"}]}\n'; fi
    ;;
  window) echo "FORBIDDEN window $*" >> "$REX_LOG"; exit 9;;
  *) exit 3;;
esac
S
cat > "$hs/claude" <<'S'
#!/usr/bin/env bash
if [ "${1:-}" = agents ] && [ "${2:-}" = --json ]; then
  printf 'agents --json\n' >> "$CLAUDE_LOG"
  if [ -n "${TEST_AGENTS_BARRIER:-}" ]; then
    touch "$TEST_AGENTS_BARRIER/$$"
    n=0
    while [ "$(ls "$TEST_AGENTS_BARRIER"/[0-9]* 2>/dev/null | wc -l | tr -d ' ')" -lt 2 ] && [ "$n" -lt 20 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded barrier wait for concurrent reopen test
  fi
  if [ -n "${STUB_CLAUDE_AGENTS:-}" ] && [ -f "$STUB_CLAUDE_AGENTS" ]; then cat "$STUB_CLAUDE_AGENTS"; else printf '[]\n'; fi
  exit
fi
printf 'claude\n' >> "$CLAUDE_LOG"
printf '%s\n' "$@" > "$CLAUDE_ARGS"
i=0; for a in "$@"; do i=$((i+1)); printf 'ARG%d<<%s>>\n' "$i" "$a" >> "$CLAUDE_LOG"; done
printf 'env: DESK=%s DIR=%s VIEW=%s COMPACT=%s TASK=%s DEPTH=%s WORKER=%s CWD=%s\n' \
  "${DEVKIT_DESK-<unset>}" "${DEVKIT_DIR-<unset>}" "${DEVKIT_VIEW-<unset>}" "${CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS-<unset>}" "${DEVKIT_TASK-<unset>}" "${DEVKIT_DEPTH-<unset>}" "${DEVKIT_WORKER-<unset>}" "$PWD" >> "$CLAUDE_LOG"
if [ -n "${TEST_CLAUDE_REGISTER:-}" ]; then
  printf '[{"cwd":"%s","name":"rlock","status":"idle","sessionId":"s-rlock","pid":%s}]\n' "$PWD" "$$" > "$STUB_CLAUDE_AGENTS"
fi
: > "$CLAUDE_STARTED"
S
cat > "$hs/osascript" <<'S'
#!/usr/bin/env bash
printf 'osascript %s\n' "$*" >> "$OSA_LOG"
S
cat > "$hs/herdr" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HERDR_LOG"
case "${1:-} ${2:-}" in
  "workspace create")
    shift 2; label= cwd=; envs=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --label) label=${2:-}; shift 2;;
        --cwd) cwd=${2:-}; shift 2;;
        --env) envs+=("${2:-}"); shift 2;;
        --no-focus) shift;;
        *) shift;;
      esac
    done
    if [ -n "${STUB_HERDR_WS_FAIL:-}" ]; then echo "${STUB_HERDR_WS_ERR:-workspace create failed}" >&2; exit 1; fi
    n=$(cat "$HERDR_STATE/count" 2>/dev/null || printf 0); n=$((n+1)); printf '%s' "$n" > "$HERDR_STATE/count"
    ws="ws$n"; tab="wt$n"; pane="wp$n"
    printf '%s' "$label" > "$HERDR_STATE/$ws.label"
    printf '%s' "$cwd" > "$HERDR_STATE/$ws.cwd"
    : > "$HERDR_STATE/$ws.env"
    if [ ${#envs[@]} -gt 0 ]; then for e in "${envs[@]}"; do printf '%s\n' "$e" >> "$HERDR_STATE/$ws.env"; done; fi
    printf '%s' "$ws" > "$HERDR_STATE/$pane.ws"
    if [ -n "${STUB_HERDR_WS_GATE:-}" ]; then
      : > "$STUB_HERDR_WS_GATE.ready"
      while [ ! -e "$STUB_HERDR_WS_GATE.go" ]; do sleep 0.05; done # sleep-ok: bounded by the test gate file
    fi
    printf '{"result":{"type":"workspace_created","workspace":{"workspace_id":"%s","label":"%s"},"tab":{"tab_id":"%s"},"root_pane":{"pane_id":"%s","tab_id":"%s"}}}\n' "$ws" "$label" "$tab" "$pane" "$tab"
    ;;
  "workspace get")
    ws=${3:-}
    [ -z "${STUB_HERDR_GET_FAIL:-}" ] || exit 1
    [ -f "$HERDR_STATE/$ws.label" ] || exit 1
    printf '{"result":{"type":"workspace_info","workspace":{"workspace_id":"%s","label":"%s"}}}\n' "$ws" "$(cat "$HERDR_STATE/$ws.label")"
    ;;
  "workspace list")
    printf '{"result":{"type":"workspace_list","workspaces":['
    sep=
    for f in "$HERDR_STATE"/*.label; do
      [ -f "$f" ] || continue
      ws=${f##*/}; ws=${ws%.label}
      printf '%s{"workspace_id":"%s","label":"%s"}' "$sep" "$ws" "$(cat "$f")"
      sep=,
    done
    printf ']}}\n'
    ;;
  "workspace close")
    ws=${3:-}
    [ -z "${STUB_HERDR_CLOSE_FAIL:-}" ] || exit 1
    [ -f "$HERDR_STATE/$ws.label" ] || exit 1
    rm -f "$HERDR_STATE/$ws.label" "$HERDR_STATE/$ws.cwd" "$HERDR_STATE/$ws.env"
    ;;
  "agent start")
    [ -z "${STUB_HERDR_NOT_READY:-}" ] || { echo '{"error":{"code":"agent_not_ready","message":"agent is blocked during startup"}}' >&2; exit 1; }
    for a in "$@"; do case $a in *$'\n'*) printf '%s\n' '{"error":{"code":"invalid_agent_argument"}}'; exit 1;; esac; done # real herdr refuses a line break
    shift 2; name=${1:-}; if [ $# -gt 0 ]; then shift; fi
    kind=claude; pane=
    while [ $# -gt 0 ]; do
      case "$1" in
        --kind) kind=${2:-}; shift 2;;
        --pane) pane=${2:-}; shift 2;;
        --) shift; break;;
        *) shift;;
      esac
    done
    ws=$(cat "$HERDR_STATE/$pane.ws" 2>/dev/null) || exit 1
    cwd=$(cat "$HERDR_STATE/$ws.cwd" 2>/dev/null) || cwd=$PWD
    printf '%s' "$name" > "$HERDR_STATE/$ws.agent"
    (
      cd "$cwd" 2>/dev/null || exit 1
      unset DEVKIT_TASK DEVKIT_DEPTH DEVKIT_WORKER DEVKIT_DESK DEVKIT_DIR DEVKIT_VIEW CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS CLAUDE_CODE_SESSION_ID REX_SESSION REX_BLOCK
      while IFS= read -r kv; do [ -z "$kv" ] || export "$kv"; done < "$HERDR_STATE/$ws.env"
      exec "$kind" "$@"
    ) >/dev/null 2>&1 &
    if [ -n "${TEST_HERDR_WAIT_START:-}" ]; then
      n=0
      while [ ! -e "$CLAUDE_STARTED" ] && [ "$n" -lt 100 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded wait for fake claude start
    fi
    ;;
  "agent get")
    name=${3:-}
    [ -z "${STUB_HERDR_AGENT_FAIL:-}" ] || exit 1
    st=$(cat "$HERDR_STATE/agent.$name.status" 2>/dev/null || printf idle)
    printf '{"result":{"agent":{"agent_status":"%s"}}}\n' "$st"
    ;;
  "pane read")
    [ -z "${STUB_HERDR_PANE:-}" ] || printf '%s\n' "$STUB_HERDR_PANE"
    ;;
  "tab list") [ -z "${STUB_HERDR_TAB_FAIL:-}" ] || exit 1;;
  "pane report-agent"|"pane report-metadata"|"tab close"|"notification show")
    :
    ;;
  *) exit 127;;
esac
exit
S
chmod +x "$hs/rex" "$hs/claude" "$hs/osascript" "$hs/herdr"
export PATH="$hs:$PATH"
fresh() { : > "$REX_LOG"; : > "$CLAUDE_LOG"; : > "$OSA_LOG"; : > "$HERDR_LOG"; rm -f "$CLAUDE_STARTED"; }
waitfor() { [ -x "$desk" ] || return 1; local n=0; while [ $n -lt 200 ] && [ ! -e "$1" ]; do sleep 0.05; n=$((n+1)); done; [ -e "$1" ]; } # sleep-ok: bounded poll for fake claude start
mkrepo() { mkdir -p "$1"; ( cd "$1" && git init -q && printf 'base\n' > f.txt && printf 'node_modules/\nsecret.env\n' > .gitignore && git add -A && git -c user.name=t -c user.email=t@t commit -qm init ); }
phys() { ( cd "$1" 2>/dev/null && pwd -P ); }
set_agents() { printf '%s\n' "$1" > "$STUB_CLAUDE_AGENTS"; }
no_agents() { rm -f "$STUB_CLAUDE_AGENTS"; }
runx() { ( export PATH="$hs:$PATH"; . "$here/bin/view-rex" || exit 99; . "$here/bin/view" || exit 99; VIEW_BE=rex; "$@" ); }
has_ctl() { case ${1:-} in *$'\033'*|*$'\302\233'*|*$'\233'*) return 0;; esac; return 1; }

# --- open: record first, worktree/branch, own rex session, env, settings hook, prompt as an argv
mkrepo "$t/repo-a"; RA=$(phys "$t/repo-a"); no_agents
fresh
env DEVKIT_TASK=parent-task DEVKIT_DEPTH=2 DEVKIT_WORKER=parent "$desk" open alpha --repo "$t/repo-a" --prompt "Fix the login bug" > "$t/alpha.out" 2> "$t/alpha.err"; rc=$?
waitfor "$CLAUDE_STARTED"
WA="$RA/.devkit/desks/alpha"
ok "open: exits 0 and writes the record" '[ $rc -eq 0 ] && [ -d "$DEVKIT_DESK_HOME/alpha" ] && [ "$(cat "$DEVKIT_DESK_HOME/alpha/repo")" = "$RA" ]'
ok "open: worktree on desk/alpha and branch exists" '[ -d "$WA" ] && [ "$(git -C "$WA" rev-parse --abbrev-ref HEAD)" = desk/alpha ] && git -C "$RA" show-ref --verify -q refs/heads/desk/alpha'
ok "open: record stores branch, backend, workspace, tab, pane and mode" '[ "$(cat "$DEVKIT_DESK_HOME/alpha/branch")" = desk/alpha ] && [ "$(cat "$DEVKIT_DESK_HOME/alpha/backend")" = rex ] && [ -n "$(cat "$DEVKIT_DESK_HOME/alpha/ws")" ] && [ -n "$(cat "$DEVKIT_DESK_HOME/alpha/pane")" ] && [ "$(cat "$DEVKIT_DESK_HOME/alpha/mode")" = auto ]'
ok "open: makes a dev-kit task with state.md" '[ -n "$(cat "$DEVKIT_DESK_HOME/alpha/task")" ] && [ -f "$RA/.devkit/tasks/$(cat "$DEVKIT_DESK_HOME/alpha/task")/state.md" ] && grep -q "	start	" "$RA/.devkit/tasks/$(cat "$DEVKIT_DESK_HOME/alpha/task")/ledger.tsv"'
ok "open: rex new starts its own session label and bootstrap; never window new or typed input" 'grep -q "^new alpha -c $WA --json -- sh -c " "$REX_LOG" && ! grep -q "FORBIDDEN window" "$REX_LOG" && ! grep -q "^send " "$REX_LOG" && ! grep -q "^send-key" "$REX_LOG" && [ ! -s "$HERDR_LOG" ]'
ok "open: claude gets -n, permission mode, settings and the prompt as one argv" '[ "$(sed -n "1p" "$CLAUDE_ARGS")" = -n ] && [ "$(sed -n "2p" "$CLAUDE_ARGS")" = alpha ] && [ "$(sed -n "3p" "$CLAUDE_ARGS")" = --permission-mode ] && [ "$(sed -n "4p" "$CLAUDE_ARGS")" = auto ] && [ "$(sed -n "5p" "$CLAUDE_ARGS")" = --settings ]'
prompt=$(sed -n '7,$p' "$CLAUDE_ARGS")
ok "open: launch text names the desk, task prefix, question tool, state, deliverable, swarms and push rule" 'printf "%s" "$prompt" | grep -q "you are desk alpha" && printf "%s" "$prompt" | grep -q "alpha-<slug>" && printf "%s" "$prompt" | grep -q "AskUserQuestion" && printf "%s" "$prompt" | grep -q "state.md" && printf "%s" "$prompt" | grep -q "one desk is one deliverable" && printf "%s" "$prompt" | grep -q "swarms" && printf "%s" "$prompt" | grep -q "never push without asking" && printf "%s" "$prompt" | grep -q "Fix the login bug"'
settings=$(sed -n '6p' "$CLAUDE_ARGS")
ok "open: settings file is valid JSON with a Notification hook running desk notify" 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); c=d[\"hooks\"][\"Notification\"][0][\"hooks\"][0][\"command\"]; assert \"notify alpha\" in c" "$settings"'
ok "open: lead env has desk, main DEVKIT_DIR, view, compact; task/depth/worker unset; cwd is worktree" 'grep -q "^env: DESK=alpha DIR=$RA/.devkit VIEW=rex COMPACT=150000 TASK=<unset> DEPTH=<unset> WORKER=<unset> CWD=$WA$" "$CLAUDE_LOG"'
ok "open: prints the mode" 'grep -q "auto" "$t/alpha.out"'

# --- brief, explicit mode, quiet flag and reuse of an existing desk/<name> branch
printf 'Brief goal line\nmore detail\n' > "$t/brief.md"
git -C "$RA" branch desk/beta
fresh
"$desk" open beta --repo "$t/repo-a" --brief "$t/brief.md" --mode bypassPermissions --quiet > "$t/beta.out" 2> "$t/beta.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "open: reuses an existing desk/<name> branch and accepts a brief file and mode" '[ $rc -eq 0 ] && [ "$(git -C "$RA/.devkit/desks/beta" rev-parse --abbrev-ref HEAD)" = desk/beta ] && [ "$(cat "$DEVKIT_DESK_HOME/beta/mode")" = bypassPermissions ] && [ "$(cat "$DEVKIT_DESK_HOME/beta/quiet")" = 1 ]'
ok "open: brief first line is the goal; explicit mode and brief reach claude and stdout" '[ "$(cat "$DEVKIT_DESK_HOME/beta/goal")" = "Brief goal line" ] && [ "$(sed -n "4p" "$CLAUDE_ARGS")" = bypassPermissions ] && grep -q "more detail" "$CLAUDE_ARGS" && grep -q "bypassPermissions" "$t/beta.out"'

# --- open refusals and cleanup
fresh
"$desk" open Bad --repo "$t/repo-a" --prompt x > "$t/bad.out" 2> "$t/bad.err"; rc=$?
ok "open: refuses a bad name before any side effect" '[ $rc -ne 0 ] && [ ! -e "$DEVKIT_DESK_HOME/Bad" ] && [ ! -s "$REX_LOG" ]'
out=$(env -u HOME -u DEVKIT_DESK_HOME "$desk" open homeerr --repo "$t/repo-a" --prompt x 2>&1); rc=$?
ok "open: empty HOME is an error before creating anything" '[ $rc -ne 0 ] && printf "%s\n" "$out" | grep -q "HOME" && ! printf "%s\n" "$out" | grep -q "/.config" && [ ! -e "$t/repo-a/.devkit/desks/homeerr" ]'
# backend selection follows bin/view and fails before any record, task, worktree or branch exists
mkrepo "$t/repo-pick"; RPick=$(phys "$t/repo-pick"); mkdir -p "$t/desks-pick"
fresh
env -u REX_SESSION -u REX_BLOCK DEVKIT_VIEW=rex DEVKIT_DESK_HOME="$t/desks-pick" "$desk" open pickbad --repo "$t/repo-pick" --prompt x > "$t/pickbad.out" 2> "$t/pickbad.err"; rc=$?
ok "open: forced rex without a live session fails before creating anything" '[ $rc -ne 0 ] && [ ! -e "$t/desks-pick/pickbad" ] && [ ! -e "$RPick/.devkit" ] && ! grep -q "^new pickbad" "$REX_LOG" && grep -q "REX_SESSION" "$t/pickbad.err"'
fresh
env -u REX_SESSION -u REX_BLOCK DEVKIT_VIEW=auto DEVKIT_DESK_HOME="$t/desks-pick" "$desk" open pickauto --repo "$t/repo-pick" --prompt x > "$t/pickauto.out" 2> "$t/pickauto.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "open: auto picks herdr when no rex session is live, even with rex on PATH" '[ $rc -eq 0 ] && [ "$(cat "$t/desks-pick/pickauto/backend")" = herdr ] && grep -q "^workspace create --label pickauto " "$HERDR_LOG" && ! grep -q "^new pickauto" "$REX_LOG"'
fresh
env -u REX_SESSION -u REX_BLOCK DEVKIT_VIEW=auto STUB_HERDR_TAB_FAIL=1 DEVKIT_DESK_HOME="$t/desks-pick" "$desk" open picknone --repo "$t/repo-pick" --prompt x > "$t/picknone.out" 2> "$t/picknone.err"; rc=$?
ok "open: no backend fails before creating record, task, worktree or branch" '[ $rc -ne 0 ] && [ ! -e "$t/desks-pick/picknone" ] && [ ! -e "$RPick/.devkit/desks/picknone" ] && ! git -C "$RPick" show-ref --verify -q refs/heads/desk/picknone && ! grep -rqs "picknone" "$RPick/.devkit/tasks" && grep -q "no workspace app" "$t/picknone.err"'
mkdir -p "$t/noclaude"; ln -s "$(command -v bash)" "$t/noclaude/bash"; ln -s "$(command -v dirname)" "$t/noclaude/dirname"
out=$(PATH="$t/noclaude" DEVKIT_VIEW=rex DEVKIT_DESK_HOME="$t/desks-pick" "$desk" open nocl --repo "$t/repo-a" --prompt x 2>&1); rc=$?
ok "open: claude not installed fails before creating anything" '[ $rc -ne 0 ] && printf "%s\n" "$out" | grep -qi "claude" && [ ! -e "$t/desks-pick/nocl" ] && [ ! -e "$t/repo-a/.devkit/desks/nocl" ] && ! git -C "$t/repo-a" show-ref --verify -q refs/heads/desk/nocl && ! grep -rqs "nocl" "$t/repo-a/.devkit/tasks"'
fresh
"$desk" open alpha --repo "$t/repo-a" --prompt x > "$t/dup.out" 2> "$t/dup.err"; rc=$?
ok "open: refuses a duplicate record and says how to proceed" '[ $rc -ne 0 ] && grep -qE "already|exists" "$t/dup.err" && grep -qE "list|close" "$t/dup.err" && ! grep -q "^new alpha" "$REX_LOG" && [ -d "$DEVKIT_DESK_HOME/alpha" ]'
fresh
set_agents '[{"cwd":"/somewhere/else","name":"taken","status":"idle","sessionId":"sx","pid":999999}]'
"$desk" open taken --repo "$t/repo-a" --prompt x > "$t/taken.out" 2> "$t/taken.err"; rc=$?
ok "open: refuses a live session with that name and leaves no record" '[ $rc -ne 0 ] && grep -q "taken" "$t/taken.err" && [ ! -e "$DEVKIT_DESK_HOME/taken" ] && ! grep -q "^new taken" "$REX_LOG"'
no_agents
fresh
STUB_REX_NEW_FAIL=1 "$desk" open broken --repo "$t/repo-a" --prompt x > "$t/broken.out" 2> "$t/broken.err"; rc=$?
ok "open: a failed workspace leaves a record that close can clean" '[ $rc -ne 0 ] && [ -d "$DEVKIT_DESK_HOME/broken" ] && grep -q "close broken" "$t/broken.err"'
fresh
"$desk" close broken --force > "$t/broken.close" 2>&1; rc=$?
ok "close: cleans the half-open record and its worktree, keeping the branch" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/broken" ] && [ ! -e "$RA/.devkit/desks/broken" ] && git -C "$RA" show-ref --verify -q refs/heads/desk/broken'
fresh
STUB_REX_NO_BLOCK=1 "$desk" open noblk --repo "$t/repo-a" --prompt x > "$t/noblk.out" 2> "$t/noblk.err"; rc=$?
ok "open: a workspace without a block fails but records what close needs to clean" '[ $rc -ne 0 ] && [ -d "$DEVKIT_DESK_HOME/noblk" ] && [ "$(cat "$DEVKIT_DESK_HOME/noblk/ws")" = ses_noblk ] && grep -q "close noblk" "$t/noblk.err"'
fresh; "$desk" close noblk --force > "$t/noblk.close" 2>&1; rc=$?
ok "close: cleans a workspace left by a failed open" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/noblk" ] && grep -q "^kill ses_noblk$" "$REX_LOG"'
export DEVKIT_DESK_HOME="$t/desks-six"; mkdir -p "$DEVKIT_DESK_HOME"
mk_dir() { mkdir -p "$1"; }
for n in 1 2 3 4 5; do mk_dir "$DEVKIT_DESK_HOME/live$n"; printf '/tmp/wt-live%s\n' "$n" > "$DEVKIT_DESK_HOME/live$n/worktree"; done
set_agents '[{"cwd":"/tmp/wt-live1","status":"busy"},{"cwd":"/tmp/wt-live2","status":"busy"},{"cwd":"/tmp/wt-live3","status":"busy"},{"cwd":"/tmp/wt-live4","status":"busy"},{"cwd":"/tmp/wt-live5","status":"busy"}]'
fresh
"$desk" open sixth --repo "$t/repo-a" --prompt "sixth" > "$t/sixth.out" 2> "$t/sixth.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "open: a sixth live desk warns but still opens" '[ $rc -eq 0 ] && [ -d "$DEVKIT_DESK_HOME/sixth" ] && grep -qi "warn" "$t/sixth.err" && grep -q "6" "$t/sixth.err"'
for n in 1 2 3 4 5; do rm -rf "$DEVKIT_DESK_HOME/live$n"; done
no_agents

# --- worktree add: dead lock is stolen, live lock dir seen around add, one retry on failure
mkrepo "$t/repo-lock"; RL=$(phys "$t/repo-lock")
LOCK="$RL/.git/devkit-worktree.lock"
mkdir -p "$LOCK"; echo 999999 > "$LOCK/pid"
fresh
"$desk" open steal --repo "$t/repo-lock" --prompt "steal lock" > "$t/steal.out" 2> "$t/steal.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "open: steals a dead worktree lock and removes it after add" '[ $rc -eq 0 ] && [ ! -e "$LOCK" ] && [ -d "$RL/.devkit/desks/steal" ]'
REAL_GIT=$(command -v git); bin2="$t/bin2"; mkdir -p "$bin2"
cat > "$bin2/git" <<S
#!/usr/bin/env bash
case " \$* " in
  *" worktree add "*)
    [ "\${TEST_LOCK:-}" != "" ] && [ ! -d "\$TEST_LOCK" ] && echo NO_LOCK >> "\$GIT_WRAP_LOG"
    if [ ! -e "\$GIT_WRAP_ONCE" ]; then : > "\$GIT_WRAP_ONCE"; echo FAIL_ONCE >> "\$GIT_WRAP_LOG"; exit 1; fi;;
esac
exec "$REAL_GIT" "\$@"
S
chmod +x "$bin2/git"
fresh; rm -f "$t/wraponce" "$t/gitwrap.log"
PATH="$bin2:$hs:$PATH" TEST_LOCK="$LOCK" GIT_WRAP_ONCE="$t/wraponce" GIT_WRAP_LOG="$t/gitwrap.log" "$desk" open retry --repo "$t/repo-lock" --prompt "retry" > "$t/retry.out" 2> "$t/retry.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "open: worktree add runs under the repo lock and retries once" '[ $rc -eq 0 ] && grep -q FAIL_ONCE "$t/gitwrap.log" && ! grep -q NO_LOCK "$t/gitwrap.log" && [ ! -e "$LOCK" ] && [ -d "$RL/.devkit/desks/retry" ]'

# --- per-desk lock: open, close and reopen serialize on one lock per desk
mkrepo "$t/repo-dlock"; RDlock=$(phys "$t/repo-dlock"); mkdir -p "$t/desks-lock"
bin3="$t/bin3"; mkdir -p "$bin3"; dgate="$t/dlock.gate"
cat > "$bin3/git" <<S
#!/usr/bin/env bash
case " \$* " in
  *" worktree add "*)
    if [ -n "\${TEST_OPEN_GATE:-}" ]; then : > "\$TEST_OPEN_GATE.ready"; while [ ! -e "\$TEST_OPEN_GATE.go" ]; do sleep 0.05; done; fi;; # sleep-ok: bounded by test gate file
esac
exec "$REAL_GIT" "\$@"
S
chmod +x "$bin3/git"
rm -f "$dgate.ready" "$dgate.go"
fresh
PATH="$bin3:$hs:$PATH" TEST_OPEN_GATE="$dgate" DEVKIT_VIEW=rex DEVKIT_DESK_HOME="$t/desks-lock" "$desk" open dlock --repo "$t/repo-dlock" --prompt "lock" > "$t/dlock.open" 2> "$t/dlock.open.err" & opid=$!
waitfor "$dgate.ready"
DEVKIT_VIEW=rex DEVKIT_DESK_HOME="$t/desks-lock" "$desk" close dlock --force > "$t/dlock.close" 2> "$t/dlock.close.err" & cpid=$!
sleep 0.3 # sleep-ok: give a lockless close time to delete the open record
cready=0; kill -0 "$cpid" 2>/dev/null && cready=1
rec_there=0; [ -e "$t/desks-lock/dlock" ] && rec_there=1
: > "$dgate.go"
wait "$opid"; orc=$?
wait "$cpid"; crc=$?
ok "lock: close waits for an in-progress open and then cleans record, worktree and workspace" '[ "$cready" = 1 ] && [ "$rec_there" = 1 ] && [ "$orc" -eq 0 ] && [ "$crc" -eq 0 ] && [ ! -e "$t/desks-lock/dlock" ] && [ ! -e "$RDlock/.devkit/desks/dlock" ] && git -C "$RDlock" show-ref --verify -q refs/heads/desk/dlock'

mkrepo "$t/repo-rlock"; mkdir -p "$t/desks-rlock"
fresh; DEVKIT_VIEW=herdr DEVKIT_DESK_HOME="$t/desks-rlock" "$desk" open rlock --repo "$t/repo-rlock" --prompt "rlock" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
old_ws=$(cat "$t/desks-rlock/rlock/ws"); rm -f "$HERDR_STATE/$old_ws.label"
: > "$STUB_CLAUDE_AGENTS"; rm -rf "$t/rbar"; mkdir -p "$t/rbar"; fresh
TEST_AGENTS_BARRIER="$t/rbar" TEST_CLAUDE_REGISTER=1 TEST_HERDR_WAIT_START=1 DEVKIT_VIEW=herdr DEVKIT_DESK_HOME="$t/desks-rlock" "$desk" reopen rlock > "$t/rlock.1.out" 2> "$t/rlock.1.err" & p1=$!
TEST_AGENTS_BARRIER="$t/rbar" TEST_CLAUDE_REGISTER=1 TEST_HERDR_WAIT_START=1 DEVKIT_VIEW=herdr DEVKIT_DESK_HOME="$t/desks-rlock" "$desk" reopen rlock > "$t/rlock.2.out" 2> "$t/rlock.2.err" & p2=$!
wait "$p1"; r1=$?
wait "$p2"; r2=$?
rlock_labels=$(grep -l "^rlock$" "$HERDR_STATE"/*.label 2>/dev/null | wc -l | tr -d ' ')
rone=0
if [ "$r1" -eq 0 ] && [ "$r2" -ne 0 ]; then rone=1; fi
if [ "$r1" -ne 0 ] && [ "$r2" -eq 0 ]; then rone=1; fi
ok "lock: concurrent reopens create one workspace and the second refuses" '[ "$rone" = 1 ] && [ "$rlock_labels" -eq 1 ] && [ "$(cat "$t/desks-rlock/rlock/ws")" != "$old_ws" ]'
no_agents

# --- lock: a failed mkdir -p on the desk home returns at once, not after the 10 s lock wait
printf 'not a directory\n' > "$t/desk-home-file"
lsl="$t/lock-sleep"; mkdir -p "$lsl"
printf '#!/usr/bin/env bash\necho x >> "$LOCK_SLEEP_LOG"\n' > "$lsl/sleep"; chmod +x "$lsl/sleep"
: > "$t/lock-sleep.log"
out=$(PATH="$lsl:$PATH" LOCK_SLEEP_LOG="$t/lock-sleep.log" DEVKIT_DESK_HOME="$t/desk-home-file" "$desk" close nothing 2>&1); rc=$?
ok "lock: mkdir failure on the desk home returns at once, not after the lock wait" '[ $rc -eq 2 ] && printf "%s\n" "$out" | grep -q "could not lock desk" && [ ! -s "$t/lock-sleep.log" ]'

# --- direct Rex workspace/question contract
RUN="$t/run"; mkdir -p "$RUN"; export VIEW_RUN_DIR="$RUN"
printf '#!/bin/sh\ntouch %s\n' "$t/stale-ran" > "$RUN/direct.launch"
out=$( ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; VIEW_BE=rex; STUB_REX_NO_EXEC=1 view_ws_open direct /wt "DEVKIT_DESK=direct" "DEVKIT_DIR=/wt/.devkit"; printf 'ws=%s tab=%s pane=%s err=%s sess=%s' "$vws" "$vtab" "$vpane" "$VIEW_ERR" "${REX_SESSION:-}" ) )
ok "rex ws_open: parses session/window/block, uses rex new, sets vws and REX_SESSION" 'echo "$out" | grep -q "^ws=ses_direct tab=win_direct pane=blk_direct err= sess=ses_direct$" && grep -q "^new direct -c /wt --json -- sh -c " "$REX_LOG"'
ok "rex ws_open: a stale launcher is removed before the workspace exists" '[ ! -e "$RUN/direct.launch" ] && [ ! -e "$t/stale-ran" ]'
out=$( ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; VIEW_BE=rex; STUB_REX_NO_EXEC=1 view_ws_open badenv /wt NOEQUALS; printf 'rc=%s err=%s' "$?" "$VIEW_ERR" ) )
ok "rex ws_open: a pair without = is rejected by name" '[ "$out" = "rc=1 err=bad env pair without =: NOEQUALS" ]'
out=$( ( export PATH="$hs:$PATH"; . "$here/bin/view" || exit 99; VIEW_BE=rex; STUB_REX_NO_EXEC=1 STUB_REX_NO_BLOCK=1 view_ws_open noblk /wt; printf 'rc=%s ws=%s tab=%s pane=%s err=%s' "$?" "$vws" "$vtab" "$vpane" "$VIEW_ERR" ) )
ok "rex ws_open: no block fails and keeps the parsed session/window ids" 'echo "$out" | grep -q "^rc=1 ws=ses_noblk tab=win_noblk pane= err=.*gave no block$"'
printf 'direct' > "$REX_STATE/ses_own.label"; printf 'other' > "$REX_STATE/ses_other.label"
ok "rex ws_owns: true only for the session carrying the desk label" 'runx view_ws_owns ses_own direct && ! runx view_ws_owns ses_own other && ! runx view_ws_owns ses_missing direct'
STUB_REX_INSPECT_OUT='{"session_id":"ses_own","label":"other","windows":[{"window_id":"w","label":"direct"}]}' runx view_ws_owns ses_own direct; rc=$?
ok "rex ws_owns: a nested window label does not prove ownership" '[ $rc -ne 0 ]'
STUB_REX_INSPECT_OUT='{"session":{"session_id":"ses_own","label":"direct"},"blocks":[{"label":"other"}]}' runx view_ws_owns ses_own direct; rc=$?
ok "rex ws_owns: matches the session object label only" '[ $rc -eq 0 ]'
printf 'findme' > "$REX_STATE/ses_find.label"
ok "rex ws_find: finds the session whose label is exactly the desk name" '[ "$(runx view_rex_ws_find findme)" = ses_find ] && [ -z "$(runx view_rex_ws_find nomatch)" ]'
fresh
ok "rex ws_close: kills the whole session by id" 'printf "direct" > "$REX_STATE/ses_kill.label"; runx view_ws_close ses_kill; rc=$?; [ $rc -eq 0 ] && grep -q "^kill ses_kill$" "$REX_LOG" && [ ! -e "$REX_STATE/ses_kill.label" ]'
printf '{"records":[{"id":"","state":"blocked","app":"claude","kind":"question","msg":"Which DB?"}]}' > "$STUB_REX_STATUS_DIR/ses_q.json"
printf '{"records":[{"id":"","state":"working","app":"claude"}]}' > "$STUB_REX_STATUS_DIR/ses_w.json"
printf '{"records":[{"id":"","state":"blocked","app":"claude","kind":"permission","msg":"Allow?"}]}' > "$STUB_REX_STATUS_DIR/ses_p.json"
ok "rex question: prints the blocked question and nothing while working or on a permission dialog" '[ "$(REX_SESSION=ses_q runx view_question q blk)" = "Which DB?" ] && [ -z "$(REX_SESSION=ses_w runx view_question w blk)" ] && [ -z "$(REX_SESSION=ses_p runx view_question p blk)" ]'
STUB_REX_CALL_FAIL=1 ok "rex question: a failed status call prints nothing" '[ -z "$(REX_SESSION=ses_q STUB_REX_CALL_FAIL=1 runx view_question q blk)" ]'

# --- list: join by cwd not session id, order needs-you/working/idle/gone, question, helpers, --json
mkrepo "$t/repo-list"; RList=$(phys "$t/repo-list")
# fresh desk home for list so statuses are deterministic
export DEVKIT_DESK_HOME="$t/desks-list"; mkdir -p "$DEVKIT_DESK_HOME"
for spec in "needy:Need database choice" "busy:Build API" "idler:Refactor docs" "gone:Old task"; do
  n=${spec%%:*}; g=${spec#*:}; fresh; "$desk" open "$n" --repo "$t/repo-list" --prompt "$g" > /dev/null 2> "$t/$n.err"; waitfor "$CLAUDE_STARTED"
done
WN="$RList/.devkit/desks/needy"; WB="$RList/.devkit/desks/busy"; WI="$RList/.devkit/desks/idler"
echo $(( $(date +%s) - 200 )) > "$DEVKIT_DESK_HOME/needy/created"
set_agents "[{\"cwd\":\"$WB\",\"name\":\"busy\",\"status\":\"busy\",\"sessionId\":\"s-busy\",\"pid\":999991},{\"cwd\":\"$WI\",\"name\":\"idler\",\"status\":\"idle\",\"sessionId\":\"s-idler\",\"pid\":999992},{\"cwd\":\"$WN\",\"name\":\"needy\",\"status\":\"waiting\",\"waitingFor\":\"input needed\",\"sessionId\":\"s-needy\",\"pid\":999993},{\"cwd\":\"/somewhere/else\",\"name\":\"not-a-desk\",\"status\":\"idle\",\"sessionId\":\"s-needy\",\"pid\":999994}]"
rm -f "$REX_STATE/ses_gone.label" # gone means no workspace
# transcripts for needy by session id and gone by its desk folder; busy has 12k, idler has none
mkdir -p "$HOME/.claude/projects/-list"
printf '{"type":"assistant","message":{"id":"m-needy","model":"claude-test","usage":{"input_tokens":40000,"cache_creation_input_tokens":0,"cache_read_input_tokens":5000,"output_tokens":10}}}\n' > "$HOME/.claude/projects/-list/s-needy.jsonl"
printf '{"type":"assistant","message":{"id":"m-busy","model":"claude-test","usage":{"input_tokens":12000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":5}}}\n' > "$HOME/.claude/projects/-list/s-busy.jsonl"
genc=$(printf '%s' "$RList/.devkit/desks/gone" | sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$HOME/.claude/projects/$genc"
printf '{"type":"assistant","message":{"id":"m-gone","model":"claude-test","usage":{"input_tokens":9000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":5}}}\n' > "$HOME/.claude/projects/$genc/gone-transcript.jsonl"
printf '{"records":[{"id":"","state":"blocked","app":"claude","kind":"question","msg":"Which DB should I use?"}]}' > "$STUB_REX_STATUS_DIR/ses_needy.json"
# blocked helper of needy, with a prefix-name sibling that must not match
mkdir -p "$RList/.devkit/tasks/help-task/run"
printf 'needy\n' > "$RList/.devkit/tasks/help-task/run/h1.desk"
printf 'running %s 100\n' "$$" > "$RList/.devkit/tasks/help-task/run/h1.status"
printf '%s\th1\tview-state\tfrom=working to=blocked via=rex\n' "$(date +%s)" > "$RList/.devkit/tasks/help-task/view.log"
printf 'needy-2\n' > "$RList/.devkit/tasks/help-task/run/h2.desk"
printf 'needy\n' > "$RList/.devkit/tasks/help-task/run/h3.desk"
printf 'running %s 100\n' "$$" > "$RList/.devkit/tasks/help-task/run/h3.status"
out=$("$desk" list); rc=$?
order=$(printf '%s\n' "$out" | awk '{print $1}' | tr '\n' ' ')
ok "list: orders needs-you, working, idle, gone" '[ $rc -eq 0 ] && [ "$order" = "needs-you working idle gone " ]'
ok "list: shows goal, repo, age, question and blocked helper on the right rows" 'printf "%s\n" "$out" | grep "^needs-you" | grep -q "needy" && printf "%s\n" "$out" | grep "^needs-you" | grep -q "Need database choice" && printf "%s\n" "$out" | grep "^needs-you" | grep -q "$RList" && printf "%s\n" "$out" | grep "^needs-you" | grep -q "age=3m" && printf "%s\n" "$out" | grep "^needs-you" | grep -q "Which DB should I use?" && printf "%s\n" "$out" | grep "^needs-you" | grep -q "h1" && ! printf "%s\n" "$out" | grep -q "h2"'
ok "list: joins by cwd, not session id (a session-id match elsewhere does not resurrect gone)" 'printf "%s\n" "$out" | grep "^gone" | grep -q "gone" && ! printf "%s\n" "$out" | grep "^needs-you" | grep -q "not-a-desk"'
ok "list: rows carry context length from usage session (45k, 12k, 9k) and unknown" 'printf "%s\n" "$out" | grep "^needs-you" | grep -q "context=45k" && printf "%s\n" "$out" | grep "^working" | grep -q "context=12k" && printf "%s\n" "$out" | grep "^idle" | grep -q "context=unknown" && printf "%s\n" "$out" | grep "^gone" | grep -q "context=9k"'
ok "list: an unreviewed helper without a blocked state is not labelled blocked" 'printf "%s\n" "$out" | grep "^needs-you" | grep -q "h3(running,unreviewed)" && ! printf "%s\n" "$out" | grep -q "h3(blocked"'
out=$("$desk" list --json); rc=$?
jout=$(printf '%s' "$out" | python3 -c '
import json,sys
d=json.load(sys.stdin)
print(" ".join(x["status"] for x in d))
n=[x for x in d if x["name"]=="needy"][0]
print(n["goal"], n["repo"], n["age"], n["question"], ",".join(n["blocked_helpers"]))
' 2>/dev/null); rcj=$?
ok "list --json: valid JSON in the same order with goal, repo, age, question and blocked helpers" '[ $rc -eq 0 ] && [ $rcj -eq 0 ] && printf "%s\n" "$jout" | sed -n 1p | grep -qx "needs-you working idle gone" && printf "%s\n" "$jout" | sed -n 2p | grep -q "Need database choice $RList 3m Which DB should I use? h1"'
jctx=$(printf '%s' "$out" | python3 -c 'import json,sys; d={x["name"]:x for x in json.load(sys.stdin)}; print(d["needy"]["context"], d["busy"]["context"], d["idler"]["context"], d["gone"]["context"], d["needy"]["context_length"])' 2>/dev/null); rcjc=$?
ok "list --json: every desk has context and context_length, unknown when unreadable" '[ $rc -eq 0 ] && [ $rcjc -eq 0 ] && [ "$jctx" = "45k 12k unknown 9k 45k" ]'

# --- list: an owned workspace with no claude session is needs-you; gone means no workspace; usage off has no context
export DEVKIT_DESK_HOME="$t/desks-live"; mkdir -p "$DEVKIT_DESK_HOME"
mkrepo "$t/repo-live"; RLive=$(phys "$t/repo-live")
no_agents; fresh
"$desk" open live-desk --repo "$t/repo-live" --prompt "Wait for trust" >/dev/null 2> "$t/live.err"; rc=$?
waitfor "$CLAUDE_STARTED"
no_agents
genc=$(printf '%s' "$RLive/.devkit/desks/live-desk" | sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$HOME/.claude/projects/$genc"
printf '{"type":"assistant","message":{"id":"m-live","model":"claude-test","usage":{"input_tokens":45000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":1}}}\n' > "$HOME/.claude/projects/$genc/live.jsonl"
out=$("$desk" list); rc=$?
ok "list: owned workspace with no claude session is needs-you, not gone" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^needs-you" | grep -q "live-desk" && printf "%s\n" "$out" | grep -q "open the workspace: claude is not running or is asking something" && ! printf "%s\n" "$out" | grep "^gone" | grep -q "live-desk" && ! grep -qE "^send(-key)? " "$REX_LOG"'
jout=$("$desk" list --json)
jlive=$(printf '%s' "$jout" | python3 -c 'import json,sys; d={x["name"]:x for x in json.load(sys.stdin)}; print(d["live-desk"]["status"], "|", d["live-desk"]["question"])' 2>/dev/null)
ok "list --json: same needs-you status and question" '[ "$jlive" = "needs-you | open the workspace: claude is not running or is asking something" ]'
# a workspace that is not this desk's, or no workspace, is gone
printf 'other\n' > "$REX_STATE/ses_live-desk.label"
out=$("$desk" list); rc=$?
ok "list: a workspace that is not its own is gone" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^gone" | grep -q "live-desk" && ! printf "%s\n" "$out" | grep -q "open the workspace"'
rm -f "$REX_STATE/ses_live-desk.label"
out=$("$desk" list); rc=$?
ok "list: no workspace is gone" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^gone" | grep -q "live-desk"'
# usage switch: on calls bin/usage and shows context; off drops the column and fields and never calls bin/usage
ub="$t/desk-bin"; mkdir -p "$ub"; cp -R "$here/bin/." "$ub"/
cat > "$ub/usage" <<'U'
#!/usr/bin/env bash
echo "called $*" >> "$FAKE_USAGE_LOG"
case " $* " in
  *" --batch "*)
    while IFS= read -r t; do
      [ -n "$t" ] || continue
      printf '%s\tclaude\t45000\n' "$t"
    done
    ;;
  *) printf '{\n  "last_context": 45000\n}\n' ;;
esac
U
chmod +x "$ub/usage"
: > "$t/usage-called.log"
out=$(FAKE_USAGE_LOG="$t/usage-called.log" DEVKIT_SETTINGS="$t/kit-usage-on.conf" "$ub/desk" list); rc=$?
ok "list with usage on: calls bin/usage and shows context" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "context=45k" && [ -s "$t/usage-called.log" ]'
: > "$t/usage-called.log"
out=$(FAKE_USAGE_LOG="$t/usage-called.log" DEVKIT_SETTINGS="$t/kit-usage-off.conf" "$ub/desk" list); rc=$?
ok "list with usage off: no context column and bin/usage is never called" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "live-desk" && ! printf "%s\n" "$out" | grep -q "context=" && [ ! -s "$t/usage-called.log" ]'
jout=$(FAKE_USAGE_LOG="$t/usage-called.log" DEVKIT_SETTINGS="$t/kit-usage-off.conf" "$ub/desk" list --json)
joff=$(printf '%s' "$jout" | python3 -c 'import json,sys; d={x["name"]:x for x in json.load(sys.stdin)}; print(int("context" in d["live-desk"]), int("context_length" in d["live-desk"]))' 2>/dev/null)
ok "list --json with usage off: no context or context_length fields" '[ "$joff" = "0 0" ] && [ ! -s "$t/usage-called.log" ]'

# --- list speed: 5 desks with transcripts stay under 1 s
export DEVKIT_DESK_HOME="$t/desks-speed"; mkdir -p "$DEVKIT_DESK_HOME"
mkrepo "$t/repo-speed"; RS=$(phys "$t/repo-speed")
agents="["; i=1
while [ $i -le 5 ]; do
  rec="$DEVKIT_DESK_HOME/d$i"; mkdir -p "$rec"; wt="$RS/.devkit/desks/d$i"; mkdir -p "$wt"
  printf '%s\n' "$RS" > "$rec/repo"; printf '%s\n' "$wt" > "$rec/worktree"; printf 'desk/d%s\n' "$i" > "$rec/branch"
  printf 'goal %s\n' "$i" > "$rec/goal"; printf 'rex\n' > "$rec/backend"; printf 'auto\n' > "$rec/mode"; printf '%s\n' "$(( $(date +%s) - 60 ))" > "$rec/created"
  mkdir -p "$HOME/.claude/projects/-speed"
  printf '{"type":"assistant","message":{"id":"m%s","model":"claude-test","usage":{"input_tokens":45000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":1}}}\n' "$i" > "$HOME/.claude/projects/-speed/s-speed-$i.jsonl"
  [ $i -eq 1 ] || agents="$agents,"
  agents="$agents{\"cwd\":\"$wt\",\"name\":\"d$i\",\"status\":\"idle\",\"sessionId\":\"s-speed-$i\",\"pid\":99999$i}"
  i=$((i+1))
done
agents="$agents]"
set_agents "$agents"
: > "$t/usage-batch.log"
out=$(FAKE_USAGE_LOG="$t/usage-batch.log" DEVKIT_SETTINGS="$t/kit-usage-on.conf" "$ub/desk" list); rc=$?
ok "list: 5 desks with usage on call bin/usage once" '[ $rc -eq 0 ] && [ "$(grep -c "^called " "$t/usage-batch.log")" -eq 1 ] && [ "$(printf "%s\n" "$out" | grep -c "context=45k")" -eq 5 ]'
s0=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
out=$("$desk" list); rc=$?
s1=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
ms=$((s1-s0))
ok "list: 5 desks with context tokens stay under 1 s (${ms} ms)" '[ $rc -eq 0 ] && [ "$(printf "%s\n" "$out" | grep -c "context=45k")" -eq 5 ] && [ '"$ms"' -lt 1000 ]'
# slow Intel CI broke the bound above: plain record fields must not start a program each
shim="$t/shim"; mkdir -p "$shim"
for c in tr cut cat; do
  printf '#!/bin/sh\necho %s >> "%s"\nexec %s "$@"\n' "$c" "$t/shim.log" "$(command -v $c)" > "$shim/$c"; chmod +x "$shim/$c"
done
: > "$t/shim.log"; PATH="$shim:$PATH" "$desk" list > /dev/null; one=$(wc -l < "$t/shim.log" | tr -d ' ')
ok "list: 5 desks start fewer than 20 tr/cut/cat processes" '[ "$one" -lt 20 ]'
printf 'a|b\tc\033[31m %0300d\n' 0 > "$DEVKIT_DESK_HOME/d1/goal"
out=$("$desk" list | grep " d1 "); g=${out#*goal=}; g=${g%%  last=*}
ok "list: a dirty, long goal is still cleaned and cut to 200" 'case $g in "a b c[31m 0"*) [ ${#g} -le 200 ] ;; *) false ;; esac'
no_agents

# --- empty HOME is an explicit error, never /.config
out=$(env -u HOME -u DEVKIT_DESK_HOME "$desk" list 2>&1); rc=$?
ok "list: empty HOME is an error, not /.config" '[ $rc -ne 0 ] && printf "%s\n" "$out" | grep -q "HOME" && ! printf "%s\n" "$out" | grep -q "/.config"'
out=$(env -u HOME -u DEVKIT_DESK_HOME "$desk" close nosuch 2>&1); rc=$?
ok "close: empty HOME is an error, not /.config" '[ $rc -ne 0 ] && printf "%s\n" "$out" | grep -q "HOME" && ! printf "%s\n" "$out" | grep -q "/.config"'

# --- list and notify strip ESC and C1 from everything they print
mkrepo "$t/repo-strip"; RStrip=$(phys "$t/repo-strip")
export DEVKIT_DESK_HOME="$t/desks-strip"; mkdir -p "$DEVKIT_DESK_HOME/stripdesk"
SREC="$DEVKIT_DESK_HOME/stripdesk"
printf '%s\n' "$RStrip" > "$SREC/repo"; printf '%s\n' "$RStrip/.devkit/desks/stripdesk" > "$SREC/worktree"
printf 'desk/stripdesk\n' > "$SREC/branch"; printf 'rex\n' > "$SREC/backend"; printf 'auto\n' > "$SREC/mode"
printf '%s\n' "$(date +%s)" > "$SREC/created"
printf 'goal \033[31mred\033[0m \302\233c1\n' > "$SREC/goal"
out=$("$desk" list); lrc=$?
jout=$("$desk" list --json); jrc=$?
jbad=0; printf '%s' "$jout" | python3 -c 'import json,sys; d=json.load(sys.stdin); s=" ".join(str(x.get("goal","")) for x in d); sys.exit(1 if "\x1b" in s or "\u009b" in s else 0)' || jbad=1
ok "list: strips ESC and C1 from goal in text and JSON" '[ $lrc -eq 0 ] && [ $jrc -eq 0 ] && [ "$jbad" = 0 ] && ! has_ctl "$out" && printf "%s\n" "$out" | grep -q "goal=goal "'
fresh
printf '{"notification_type":"permission_prompt","message":"need \\u001b[31mnow\\u001b[0m \\u009b c1"}\n' | "$desk" notify stripdesk
ok "notify: strips ESC and C1 from the desktop notification body" 'grep -q "now" "$OSA_LOG" && ! has_ctl "$(cat "$OSA_LOG")"'
fresh
printf '{"notification_type":"permission_prompt","message":"caf\\u00e9 ready"}\n' | "$desk" notify stripdesk
ok "notify: accented text reaches the notification as UTF-8" 'grep -q "caf$(printf "\303\251") ready" "$OSA_LOG"'

# --- notify: only the three need-user hook types; one notification; quiet and unknown silence
mkrepo "$t/repo-notify"; RN=$(phys "$t/repo-notify")
export DEVKIT_DESK_HOME="$t/desks-notify"; mkdir -p "$DEVKIT_DESK_HOME"
fresh; "$desk" open loud --repo "$t/repo-notify" --prompt "loud" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
fresh; "$desk" open quietdesk --repo "$t/repo-notify" --prompt "quiet" --quiet >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
fresh
for typ in permission_prompt elicitation_dialog agent_needs_input; do printf '{"notification_type":"%s","message":"Claude needs you"}\n' "$typ" | "$desk" notify loud; done
n=$(awk '/osascript/{n++} END{print n+0}' "$OSA_LOG")
ok "notify: the three need-user types each fire one desktop notification" '[ "$n" -eq 3 ] && grep -q "desk loud needs you" "$OSA_LOG" && grep -q "Claude needs you" "$OSA_LOG"'
fresh
printf '{"notification_type":"idle_prompt","message":"idle"}\n' | "$desk" notify loud
printf '{"notification_type":"agent_completed","message":"done"}\n' | "$desk" notify loud
printf 'not json\n' | "$desk" notify loud
ok "notify: idle, done and malformed input never notify" '[ ! -s "$OSA_LOG" ]'
printf '{"notification_type":"permission_prompt","message":"Claude needs you"}\n' | "$desk" notify quietdesk
"$desk" notify nosuch <<< '{"notification_type":"permission_prompt"}'
ok "notify: --quiet and an unknown desk stay silent" '[ ! -s "$OSA_LOG" ]'
cmd_loud=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["hooks"]["Notification"][0]["hooks"][0]["command"])' "$DEVKIT_DESK_HOME/loud/settings.json" 2>/dev/null)
fresh
printf '{"notification_type":"permission_prompt","message":"Claude needs you"}\n' | sh -c "$cmd_loud"
ok "notify: the settings hook command fires for a loud desk" '[ -n "$cmd_loud" ] && grep -q "desk loud needs you" "$OSA_LOG"'
cmd_quiet=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["hooks"]["Notification"][0]["hooks"][0]["command"])' "$DEVKIT_DESK_HOME/quietdesk/settings.json" 2>/dev/null)
fresh
printf '{"notification_type":"permission_prompt","message":"Claude needs you"}\n' | sh -c "$cmd_quiet"
ok "notify: the quiet desk hook command runs and stays silent" '[ -n "$cmd_quiet" ] && [ ! -s "$OSA_LOG" ]'

# --- close: clean close removes worktree and record, keeps branch, closes only owned workspace
mkrepo "$t/repo-close"; RC=$(phys "$t/repo-close")
export DEVKIT_DESK_HOME="$t/desks-close"; mkdir -p "$DEVKIT_DESK_HOME"
fresh; "$desk" open c-clean --repo "$t/repo-close" --prompt "clean" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
fresh; "$desk" close c-clean > "$t/c-clean.out" 2> "$t/c-clean.err"; rc=$?
ok "close: clean desk closes, removes record and worktree, keeps branch, kills owned workspace" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/c-clean" ] && [ ! -e "$RC/.devkit/desks/c-clean" ] && git -C "$RC" show-ref --verify -q refs/heads/desk/c-clean && grep -q "^kill ses_c-clean$" "$REX_LOG" && grep -q "closed c-clean" "$t/c-clean.out"'

# helpers: running, unreviewed, reviewed, and a prefix-named desk does not block
mkdir -p "$RC/.devkit/tasks/help-task/run"
printf 'c-hlp\n' > "$RC/.devkit/tasks/help-task/run/h1.desk"
printf 'running %s 100\n' "$$" > "$RC/.devkit/tasks/help-task/run/h1.status"
printf 'c-hlp-2\n' > "$RC/.devkit/tasks/help-task/run/h2.desk"
fresh; "$desk" open c-hlp --repo "$t/repo-close" --prompt "helpers" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
fresh; "$desk" close c-hlp > "$t/hlp1.out" 2> "$t/hlp1.err"; rc=$?
ok "close: refuses a running helper and says what to do next" '[ $rc -ne 0 ] && grep -q "h1" "$t/hlp1.err" "$t/hlp1.out" && grep -q "running" "$t/hlp1.err" "$t/hlp1.out" && grep -q -- "--force" "$t/hlp1.err" "$t/hlp1.out" && [ -d "$DEVKIT_DESK_HOME/c-hlp" ] && ! grep -q "^kill " "$REX_LOG"'
printf 'done 0 100\n' > "$RC/.devkit/tasks/help-task/run/h1.status"
fresh; "$desk" close c-hlp > "$t/hlp2.out" 2> "$t/hlp2.err"; rc=$?
ok "close: refuses an unreviewed helper and says to review or force" '[ $rc -ne 0 ] && grep -q "h1" "$t/hlp2.err" "$t/hlp2.out" && grep -qiE "review|accept|reject" "$t/hlp2.err" "$t/hlp2.out" && grep -q -- "--force" "$t/hlp2.err" "$t/hlp2.out" && [ -d "$DEVKIT_DESK_HOME/c-hlp" ]'
printf '2027-01-01T00:00:00Z\taccept\th1 accepted\tok\t\tpass\n' >> "$RC/.devkit/tasks/help-task/ledger.tsv"
fresh; "$desk" close c-hlp > "$t/hlp3.out" 2> "$t/hlp3.err"; rc=$?
ok "close: succeeds once the helper is reviewed; a prefix-named marker does not block" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/c-hlp" ] && [ ! -e "$RC/.devkit/desks/c-hlp" ]'

# uncommitted (tracked and untracked), --discard does not waive it, cleaning allows close
fresh; "$desk" open c-dirty --repo "$t/repo-close" --prompt "dirty" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WD="$RC/.devkit/desks/c-dirty"; printf 'changed\n' >> "$WD/f.txt"; printf 'extra\n' > "$WD/extra.txt"
fresh; "$desk" close c-dirty > "$t/dirty1.out" 2> "$t/dirty1.err"; rc=$?
ok "close: refuses uncommitted tracked and untracked work" '[ $rc -ne 0 ] && grep -qiE "uncommitted|changes|dirty" "$t/dirty1.err" "$t/dirty1.out" && grep -q -- "--force" "$t/dirty1.err" "$t/dirty1.out" && [ -d "$DEVKIT_DESK_HOME/c-dirty" ]'
fresh; "$desk" close c-dirty --discard > "$t/dirty2.out" 2> "$t/dirty2.err"; rc=$?
ok "close: --discard does not waive uncommitted work" '[ $rc -ne 0 ] && [ -d "$DEVKIT_DESK_HOME/c-dirty" ] && ! grep -q "^kill " "$REX_LOG"'
git -C "$WD" checkout -q -- f.txt; rm -f "$WD/extra.txt"
fresh; "$desk" close c-dirty > "$t/dirty3.out" 2> "$t/dirty3.err"; rc=$?
ok "close: succeeds after the worktree is clean again" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/c-dirty" ]'

# ignored files: a non-build ignored file refuses, known build output does not
fresh; "$desk" open c-ign --repo "$t/repo-close" --prompt "ignored" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WI2="$RC/.devkit/desks/c-ign"; printf 'secret\n' > "$WI2/secret.env"
fresh; "$desk" close c-ign > "$t/ign1.out" 2> "$t/ign1.err"; rc=$?
ok "close: refuses ignored files that are not build output" '[ $rc -ne 0 ] && grep -qi "ignored" "$t/ign1.err" "$t/ign1.out" && grep -q "secret.env" "$t/ign1.err" "$t/ign1.out" && grep -q -- "--force" "$t/ign1.err" "$t/ign1.out" && [ -d "$DEVKIT_DESK_HOME/c-ign" ]'
rm -f "$WI2/secret.env"; mkdir -p "$WI2/node_modules/pkg"; printf 'x\n' > "$WI2/node_modules/pkg/i.js"
fresh; "$desk" close c-ign > "$t/ign2.out" 2> "$t/ign2.err"; rc=$?
ok "close: known ignored build output does not refuse" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/c-ign" ] && [ ! -e "$WI2" ]'

# unmerged commits: check worktree HEAD too; --discard waives only the merge check and keeps the branch
fresh; "$desk" open c-merge --repo "$t/repo-close" --prompt "merge" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WM="$RC/.devkit/desks/c-merge"; printf 'work\n' > "$WM/f.txt"; git -C "$WM" add f.txt; git -C "$WM" -c user.name=t -c user.email=t@t commit -qm work
fresh; "$desk" close c-merge > "$t/merge1.out" 2> "$t/merge1.err"; rc=$?
ok "close: refuses unmerged commits and names merge or --discard" '[ $rc -ne 0 ] && grep -qiE "unmerged|not merged" "$t/merge1.err" "$t/merge1.out" && grep -q -- "--discard" "$t/merge1.err" "$t/merge1.out" && [ -d "$DEVKIT_DESK_HOME/c-merge" ]'
fresh; "$desk" close c-merge --discard > "$t/merge2.out" 2> "$t/merge2.err"; rc=$?
ok "close: --discard closes unmerged work, keeps the branch with its commit" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/c-merge" ] && [ ! -e "$WM" ] && [ "$(git -C "$RC" show refs/heads/desk/c-merge:f.txt)" = work ]'
fresh; "$desk" open c-head --repo "$t/repo-close" --prompt "head" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WH="$RC/.devkit/desks/c-head"; git -C "$WH" checkout -q -b side; printf 'side\n' > "$WH/f.txt"; git -C "$WH" add f.txt; git -C "$WH" -c user.name=t -c user.email=t@t commit -qm side
fresh; "$desk" close c-head > "$t/head1.out" 2> "$t/head1.err"; rc=$?
ok "close: checks the worktree's own HEAD, not only desk/<name>" '[ $rc -ne 0 ] && grep -qiE "unmerged|not merged" "$t/head1.err" "$t/head1.out" && [ -d "$DEVKIT_DESK_HOME/c-head" ]'

# unmerged commits compare against the repo default branch, not the branch the main checkout happens to have checked out
fresh; "$desk" open c-def --repo "$t/repo-close" --prompt "default branch" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WDEF="$RC/.devkit/desks/c-def"; printf 'def work\n' > "$WDEF/f.txt"; git -C "$WDEF" add f.txt; git -C "$WDEF" -c user.name=t -c user.email=t@t commit -qm defwork
defbr=$(git -C "$RC" symbolic-ref --short HEAD)
git -C "$RC" checkout -q -b feat-with-desk
git -C "$RC" merge -q --ff-only desk/c-def
fresh; "$desk" close c-def > "$t/def1.out" 2> "$t/def1.err"; rc=$?
ok "close: main checkout on a feature branch containing the desk commits still refuses unmerged" '[ $rc -ne 0 ] && grep -qiE "unmerged|not merged" "$t/def1.err" "$t/def1.out" && grep -qiE "main|master" "$t/def1.err" "$t/def1.out" && [ -d "$DEVKIT_DESK_HOME/c-def" ]'
git -C "$RC" checkout -q "$defbr"
fresh; "$desk" close c-def --discard > "$t/def2.out" 2> "$t/def2.err"; rc=$?
ok "close: --discard closes once the default-branch check is the only blocker" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/c-def" ] && [ "$(git -C "$RC" show refs/heads/desk/c-def:f.txt)" = "def work" ]'

# --force: saves tracked and untracked work to refs/devkit/desks/<name> before removing
fresh; "$desk" open c-force --repo "$t/repo-close" --prompt "force" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WF="$RC/.devkit/desks/c-force"; printf 'changed\n' > "$WF/f.txt"; printf 'keep me\n' > "$WF/notes.txt"; printf 'secret\n' > "$WF/secret.env"
fresh; "$desk" close c-force --force > "$t/force.out" 2> "$t/force.err"; rc=$?
ok "close --force: saves tracked and untracked work to refs/devkit/desks/<name>, removes all" '[ $rc -eq 0 ] && grep -q "refs/devkit/desks/c-force" "$t/force.out" && git -C "$RC" show-ref --verify -q refs/devkit/desks/c-force && [ "$(git -C "$RC" show refs/devkit/desks/c-force:f.txt)" = changed ] && [ "$(git -C "$RC" show refs/devkit/desks/c-force:notes.txt)" = "keep me" ] && [ "$(git -C "$RC" show refs/devkit/desks/c-force:secret.env)" = secret ] && [ ! -e "$DEVKIT_DESK_HOME/c-force" ] && [ ! -e "$WF" ] && git -C "$RC" show-ref --verify -q refs/heads/desk/c-force'
fresh; "$desk" open c-forceh --repo "$t/repo-close" --prompt "force helpers" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
mkdir -p "$RC/.devkit/tasks/help-force/run"; printf 'c-forceh\n' > "$RC/.devkit/tasks/help-force/run/hf.desk"; printf 'running %s 100\n' "$$" > "$RC/.devkit/tasks/help-force/run/hf.status"
fresh; "$desk" close c-forceh --force > "$t/forceh.out" 2> "$t/forceh.err"; rc=$?
ok "close --force: waives a live unreviewed helper but still saves and removes" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/c-forceh" ] && [ ! -e "$RC/.devkit/desks/c-forceh" ] && grep -q "^kill ses_c-forceh$" "$REX_LOG"'

# --force handles ignored file names that git quotes in status output (-z)
mkrepo "$t/repo-quote"; RQuote=$(phys "$t/repo-quote")
printf '*.secret\n' >> "$RQuote/.gitignore"; git -C "$RQuote" -c user.name=t -c user.email=t@t commit -qam "ignore secrets"
fresh; "$desk" open q-force --repo "$t/repo-quote" --prompt "quoted" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WQ="$RQuote/.devkit/desks/q-force"
printf 'quoted\n' > "$WQ/my key.secret"; printf 'weird\n' > "$WQ/weird\"name.secret"
fresh; "$desk" close q-force --force > "$t/quote.out" 2> "$t/quote.err"; rc=$?
ok "close --force: saves ignored files whose names git quotes (uses -z)" '[ $rc -eq 0 ] && [ "$(git -C "$RQuote" show "refs/devkit/desks/q-force:my key.secret")" = quoted ] && [ "$(git -C "$RQuote" show "refs/devkit/desks/q-force:weird\"name.secret")" = weird ] && [ ! -e "$WQ" ]'
fresh; "$desk" open q-utf --repo "$t/repo-quote" --prompt "utf" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WU="$RQuote/.devkit/desks/q-utf"; caf=$(printf 'caf\303\251 note.secret')
printf 'cafe\n' > "$WU/$caf"
fresh; "$desk" close q-utf --force > "$t/utf.out" 2> "$t/utf.err"; rc=$?
ok "close --force: saves an ignored non-ASCII file with a C-quoted name" '[ $rc -eq 0 ] && [ "$(git -C "$RQuote" show "refs/devkit/desks/q-utf:$caf")" = cafe ] && [ ! -e "$WU" ]'

# --force snapshots: a second save keeps the earlier snapshot reachable
mkrepo "$t/repo-snap"; RSnap=$(phys "$t/repo-snap")
fresh; "$desk" open snap-a --repo "$t/repo-snap" --prompt "snap" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
printf 'first\n' > "$RSnap/.devkit/desks/snap-a/a.txt"
fresh; "$desk" close snap-a --force >/dev/null 2>&1
SA=$(git -C "$RSnap" rev-parse refs/devkit/desks/snap-a)
fresh; "$desk" open snap-a --repo "$t/repo-snap" --prompt "snap2" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
printf 'second\n' > "$RSnap/.devkit/desks/snap-a/b.txt"
fresh; "$desk" close snap-a --force >/dev/null 2>&1; rc=$?
ok "close --force: a second save keeps the earlier snapshot reachable" '[ $rc -eq 0 ] && git -C "$RSnap" merge-base --is-ancestor "$SA" refs/devkit/desks/snap-a && [ "$(git -C "$RSnap" show "$SA:a.txt")" = first ] && [ "$(git -C "$RSnap" show refs/devkit/desks/snap-a:b.txt)" = second ]'

# h1: close never removes a folder that is not a registered worktree of this repo
mkrepo "$t/repo-guard"; RGuard=$(phys "$t/repo-guard")
mkdir -p "$RGuard/.devkit/desks/guard"; printf 'precious\n' > "$RGuard/.devkit/desks/guard/notes.txt"
fresh; "$desk" open guard --repo "$t/repo-guard" --prompt "guard" > "$t/guard.open" 2> "$t/guard.open.err"; gorc=$?
fresh; "$desk" close guard --force > "$t/guard.close" 2> "$t/guard.close.err"; gcrc=$?
ok "close --force: never removes a folder that is not a registered worktree" '[ "$gorc" -ne 0 ] && [ "$gcrc" -eq 0 ] && [ "$(cat "$RGuard/.devkit/desks/guard/notes.txt")" = precious ] && grep -qiE "not a worktree|not.*registered|left untouched" "$t/guard.close.err" && [ ! -e "$DEVKIT_DESK_HOME/guard" ]'

# h1: a dirty submodule blocks close even with --force and says how to save it
SUBSRC="$t/sub-src"; mkdir -p "$SUBSRC"; git -C "$SUBSRC" init -q -b main; printf 'v1\n' > "$SUBSRC/f.txt"
git -C "$SUBSRC" add -A; git -C "$SUBSRC" -c user.name=t -c user.email=t@t commit -qm s1
mkrepo "$t/repo-sub"; RSub=$(phys "$t/repo-sub")
git -c protocol.file.allow=always -C "$RSub" submodule add -q "$SUBSRC" libs/sub
git -C "$RSub" -c user.name=t -c user.email=t@t commit -qm sub
fresh; "$desk" open c-sub --repo "$t/repo-sub" --prompt "submodule" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WSub="$RSub/.devkit/desks/c-sub"
git -c protocol.file.allow=always -C "$WSub" submodule update -q --init
printf 'UNSAVED EDIT\n' >> "$WSub/libs/sub/f.txt"
fresh; "$desk" close c-sub --force > "$t/sub.out" 2> "$t/sub.err"; rc=$?
ok "close --force: dirty submodule blocks and says how to save it" '[ $rc -ne 0 ] && [ -d "$DEVKIT_DESK_HOME/c-sub" ] && [ -f "$WSub/libs/sub/f.txt" ] && grep -q "UNSAVED EDIT" "$WSub/libs/sub/f.txt" && grep -qi "submodule" "$t/sub.err" && grep -qiE "commit|stash" "$t/sub.err" && ! git -C "$RSub" show-ref --verify -q refs/devkit/desks/c-sub'

# workspace ownership: never kill a workspace whose label is not this desk's; missing is fine
fresh; "$desk" open c-own --repo "$t/repo-close" --prompt "own" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
printf 'other\n' > "$REX_STATE/ses_c-own.label"
fresh; "$desk" close c-own > "$t/own.out" 2> "$t/own.err"; rc=$?
ok "close: never kills a workspace that no longer belongs to this desk" '[ $rc -eq 0 ] && ! grep -q "^kill " "$REX_LOG" && grep -qiE "not owned|not.*belongs|left untouched|not this desk" "$t/own.err" && [ -f "$REX_STATE/ses_c-own.label" ] && [ ! -e "$DEVKIT_DESK_HOME/c-own" ]'
fresh; "$desk" open c-gone --repo "$t/repo-close" --prompt "gone" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
rm -f "$REX_STATE/ses_c-gone.label"
fresh; "$desk" close c-gone > "$t/gone.out" 2> "$t/gone.err"; rc=$?
ok "close: a workspace already gone does not stop cleanup" '[ $rc -eq 0 ] && ! grep -q "^kill " "$REX_LOG" && [ ! -e "$DEVKIT_DESK_HOME/c-gone" ]'
fresh; "$desk" open c-chk --repo "$t/repo-close" --prompt "check" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
fresh; STUB_REX_INSPECT_FAIL=1 STUB_REX_LS_FAIL=1 "$desk" close c-chk --discard > "$t/chk.out" 2> "$t/chk.err"; rc=$?
ok "close: keeps the record when workspace ownership could not be checked" '[ $rc -ne 0 ] && grep -qiE "could not check|ownership" "$t/chk.err" && [ -d "$DEVKIT_DESK_HOME/c-chk" ] && [ -d "$RC/.devkit/desks/c-chk" ] && ! grep -q "^kill " "$REX_LOG"'
fresh; "$desk" close c-chk --force >/dev/null 2>&1
# view-rex must own Rex workspaces through perl JSON::PP, with no python3 on PATH
mkrepo "$t/repo-nopy"; RNopy=$(phys "$t/repo-nopy")
NP="$t/nopy"; mkdir -p "$NP"
for x in /bin/* /usr/bin/*; do b=${x##*/}; case $b in python*|2to3*|idle*|pydoc*) continue;; esac; [ -e "$NP/$b" ] || ln -s "$x" "$NP/$b" 2>/dev/null; done
ln -sf "$(command -v git)" "$NP/git"; ln -sf "$hs/rex" "$NP/rex"; ln -sf "$hs/claude" "$NP/claude"; ln -sf "$hs/herdr" "$NP/herdr"; ln -sf "$hs/osascript" "$NP/osascript"
fresh; env DEVKIT_DESK_HOME="$t/desks-nopy" "$desk" open pysafe --repo "$t/repo-nopy" --prompt "no python" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
fresh; env PATH="$NP" DEVKIT_VIEW=rex DEVKIT_DESK_HOME="$t/desks-nopy" "$desk" close pysafe > "$t/nopy.out" 2> "$t/nopy.err"; rc=$?
ok "close without python3: still owns and kills the Rex workspace" '[ $rc -eq 0 ] && grep -q "^kill ses_pysafe$" "$REX_LOG" && [ ! -e "$t/desks-nopy/pysafe" ] && [ ! -e "$RNopy/.devkit/desks/pysafe" ]'

# --- reopen (Rex): refuse while live in the folder, resume with stored mode/env, --fresh points at state.md
export DEVKIT_DESK_HOME="$t/desks-reopen"; mkdir -p "$DEVKIT_DESK_HOME"
export DEVKIT_VIEW=rex
fresh; "$desk" open r-cont --repo "$t/repo-close" --prompt "Resume me" --mode bypassPermissions >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
WR="$RC/.devkit/desks/r-cont"; taskr=$(cat "$DEVKIT_DESK_HOME/r-cont/task"); old_ws=$(cat "$DEVKIT_DESK_HOME/r-cont/ws")
set_agents "[{\"cwd\":\"$WR\",\"name\":\"r-cont\",\"status\":\"busy\",\"sessionId\":\"s-live\",\"pid\":12345}]"
fresh; "$desk" reopen r-cont > "$t/reopen-live.out" 2> "$t/reopen-live.err"; rc=$?
ok "reopen: refuses while a session is live in the desk folder and says where it is, recreating nothing" '[ $rc -ne 0 ] && grep -q "$WR" "$t/reopen-live.err" && grep -q "r-cont" "$t/reopen-live.err" && grep -qE "live|already" "$t/reopen-live.err" && [ "$(cat "$DEVKIT_DESK_HOME/r-cont/ws")" = "$old_ws" ] && ! grep -q "^new r-cont" "$REX_LOG" && [ ! -e "$CLAUDE_STARTED" ]'
no_agents
rm -f "$REX_STATE/$old_ws.label"
fresh; "$desk" reopen r-cont > "$t/reopen-cont.out" 2> "$t/reopen-cont.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "reopen: a gone workspace does not block reopen; claude continues with stored mode, settings and env" '[ $rc -eq 0 ] && grep -q "^new r-cont " "$REX_LOG" && grep -q "^--continue$" "$CLAUDE_ARGS" && [ "$(sed -n "1p" "$CLAUDE_ARGS")" = -n ] && [ "$(sed -n "2p" "$CLAUDE_ARGS")" = r-cont ] && grep -q "^bypassPermissions$" "$CLAUDE_ARGS" && grep -q "^$DEVKIT_DESK_HOME/r-cont/settings.json$" "$CLAUDE_ARGS" && [ "$(cat "$DEVKIT_DESK_HOME/r-cont/ws")" = ses_r-cont ] && grep -q "^env: DESK=r-cont DIR=$RC/.devkit VIEW=rex COMPACT=150000 TASK=<unset> DEPTH=<unset> WORKER=<unset> CWD=$WR$" "$CLAUDE_LOG"'
rm -f "$REX_STATE/ses_r-cont.label"
fresh; "$desk" reopen r-cont --fresh > "$t/reopen-fresh.out" 2> "$t/reopen-fresh.err"; rc=$?
waitfor "$CLAUDE_STARTED"
statefile="$RC/.devkit/tasks/$taskr/state.md"
ok "reopen --fresh: starts a new session, no --continue, prompt points at the desk task's state.md" '[ $rc -eq 0 ] && [ -e "$CLAUDE_STARTED" ] && [ -f "$statefile" ] && ! grep -q "^--continue$" "$CLAUDE_ARGS" && grep -q "^bypassPermissions$" "$CLAUDE_ARGS" && grep -qF "$statefile" "$CLAUDE_ARGS" && grep -q "r-cont" "$CLAUDE_ARGS" && grep -q "^env: DESK=r-cont DIR=$RC/.devkit VIEW=rex COMPACT=150000 TASK=<unset> DEPTH=<unset> WORKER=<unset> CWD=$WR$" "$CLAUDE_LOG"'
fresh; "$desk" open r-own --repo "$t/repo-close" --prompt "own" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
printf 'ses_foreign\n' > "$DEVKIT_DESK_HOME/r-own/ws"
printf 'foreign\n' > "$REX_STATE/ses_foreign.label"
fresh; "$desk" reopen r-own > "$t/reopen-own.out" 2> "$t/reopen-own.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "reopen: never closes a workspace that is not this desk's; opens a new one" '[ $rc -eq 0 ] && ! grep -q "^kill ses_foreign$" "$REX_LOG" && [ -f "$REX_STATE/ses_foreign.label" ] && grep -q "^new r-own " "$REX_LOG" && [ "$(cat "$DEVKIT_DESK_HOME/r-own/ws")" = ses_r-own ]'
fresh; "$desk" open r-old --repo "$t/repo-close" --prompt "old" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
fresh; "$desk" reopen r-old > "$t/reopen-old.out" 2> "$t/reopen-old.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "reopen: closes its own old workspace before opening the replacement" '[ $rc -eq 0 ] && grep -q "^kill ses_r-old$" "$REX_LOG" && grep -q "^new r-old " "$REX_LOG"'
fresh; "$desk" open r-closefail --repo "$t/repo-close" --prompt "closefail" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
cf_ws=$(cat "$DEVKIT_DESK_HOME/r-closefail/ws")
fresh; STUB_REX_KILL_FAIL=1 "$desk" reopen r-closefail > "$t/reopen-cf.out" 2> "$t/reopen-cf.err"; rc=$?
ok "reopen: fails when closing the old owned workspace fails, keeping the record" '[ $rc -ne 0 ] && grep -qiE "close|workspace" "$t/reopen-cf.err" && [ "$(cat "$DEVKIT_DESK_HOME/r-closefail/ws")" = "$cf_ws" ] && [ -f "$REX_STATE/$cf_ws.label" ] && ! grep -q "^new r-closefail" "$REX_LOG"'
"$desk" reopen nosuch > "$t/reopen-unknown.out" 2> "$t/reopen-unknown.err"; rc=$?
ok "reopen: unknown desk refuses and points at list" '[ $rc -ne 0 ] && grep -q "nosuch" "$t/reopen-unknown.err" && grep -q "list" "$t/reopen-unknown.err"'

# --- herdr desks: open, list question, close (owned only), reopen
mkrepo "$t/repo-herdr"; RH=$(phys "$t/repo-herdr")
export DEVKIT_DESK_HOME="$t/desks-herdr"; mkdir -p "$DEVKIT_DESK_HOME"
export DEVKIT_VIEW=herdr
no_agents
fresh
env DEVKIT_TASK=parent-task DEVKIT_DEPTH=2 DEVKIT_WORKER=parent "$desk" open h-alpha --repo "$t/repo-herdr" --prompt "Herdr desk" > "$t/h-alpha.out" 2> "$t/h-alpha.err"; rc=$?
waitfor "$CLAUDE_STARTED"
WH="$RH/.devkit/desks/h-alpha"
ok "herdr open: exits 0, records backend herdr and workspace, tab and pane ids" '[ $rc -eq 0 ] && [ "$(cat "$DEVKIT_DESK_HOME/h-alpha/backend")" = herdr ] && [ -n "$(cat "$DEVKIT_DESK_HOME/h-alpha/ws")" ] && [ -n "$(cat "$DEVKIT_DESK_HOME/h-alpha/tab")" ] && [ -n "$(cat "$DEVKIT_DESK_HOME/h-alpha/pane")" ] && [ -d "$WH" ] && ! grep -q "not yet supported" "$t/h-alpha.err"'
ok "herdr open: creates a labeled workspace in the worktree with the desk env" 'grep -q "^workspace create --label h-alpha --cwd $WH --no-focus --env DEVKIT_DESK=h-alpha --env DEVKIT_DIR=$RH/.devkit --env DEVKIT_VIEW=herdr --env CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS=150000" "$HERDR_LOG"'
ok "herdr open: starts claude with -n, mode and settings; desk env has task/depth/worker unset" 'grep -q "^agent start h-alpha --kind claude --pane $(cat "$DEVKIT_DESK_HOME/h-alpha/pane") -- -n h-alpha --permission-mode auto --settings " "$HERDR_LOG" && grep -q "^env: DESK=h-alpha DIR=$RH/.devkit VIEW=herdr COMPACT=150000 TASK=<unset> DEPTH=<unset> WORKER=<unset> CWD=$WH$" "$CLAUDE_LOG"'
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
printf 'blocked' > "$HERDR_STATE/agent.h-alpha.status"
set_agents "[{\"cwd\":\"$WH\",\"name\":\"h-alpha\",\"status\":\"busy\",\"sessionId\":\"s-hq\",\"pid\":999995}]"
out=$(STUB_HERDR_PANE="$qscreen" "$desk" list); rc=$?
ok "herdr list: a blocked desk shows its question from the view" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^needs-you" | grep -q "h-alpha" && printf "%s\n" "$out" | grep "^needs-you" | grep -q "Pick a letter"'
no_agents
out=$(DEVKIT_VIEW=herdr "$desk" list); rc=$?
ok "herdr list: owned workspace with no claude session is needs-you, not gone" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^needs-you" | grep -q "h-alpha" && printf "%s\n" "$out" | grep -q "open the workspace: claude is not running or is asking something" && ! printf "%s\n" "$out" | grep "^gone" | grep -q "h-alpha"'
rm -f "$HERDR_STATE/agent.h-alpha.status"
h_ws=$(cat "$DEVKIT_DESK_HOME/h-alpha/ws")
fresh; "$desk" close h-alpha > "$t/h-close.out" 2> "$t/h-close.err"; rc=$?
ok "herdr close: closes the owned herdr workspace, removes record and worktree, keeps branch" '[ $rc -eq 0 ] && grep -q "^workspace get $h_ws$" "$HERDR_LOG" && grep -q "^workspace close $h_ws$" "$HERDR_LOG" && [ ! -e "$DEVKIT_DESK_HOME/h-alpha" ] && [ ! -e "$WH" ] && git -C "$RH" show-ref --verify -q refs/heads/desk/h-alpha'
fresh; "$desk" open h-own --repo "$t/repo-herdr" --prompt "own herdr" >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
HOW="$RH/.devkit/desks/h-own"; h_ws=$(cat "$DEVKIT_DESK_HOME/h-own/ws")
printf 'other\n' > "$HERDR_STATE/$h_ws.label"
fresh; "$desk" close h-own > "$t/h-own.out" 2> "$t/h-own.err"; rc=$?
ok "herdr close: never closes a workspace whose label is not this desk's" '[ $rc -eq 0 ] && ! grep -q "^workspace close " "$HERDR_LOG" && grep -qiE "not owned|left untouched|not this desk" "$t/h-own.err" && grep -qx "other" "$HERDR_STATE/$h_ws.label" && [ ! -e "$HOW" ]'
fresh; "$desk" open h-reopen --repo "$t/repo-herdr" --prompt "herdr reopen" --mode auto >/dev/null 2>&1; waitfor "$CLAUDE_STARTED"
HWW="$RH/.devkit/desks/h-reopen"; oldh_ws=$(cat "$DEVKIT_DESK_HOME/h-reopen/ws")
rm -f "$HERDR_STATE/$oldh_ws.label"
fresh; "$desk" reopen h-reopen > "$t/h-reopen.out" 2> "$t/h-reopen.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "herdr reopen: a gone workspace does not block; opens a new herdr workspace and claude continues" '[ $rc -eq 0 ] && grep -q "^workspace create --label h-reopen --cwd $HWW" "$HERDR_LOG" && grep -q "^agent start h-reopen --kind claude --pane " "$HERDR_LOG" && grep -q "^--continue$" "$CLAUDE_ARGS" && grep -q "^env: DESK=h-reopen DIR=$RH/.devkit VIEW=herdr COMPACT=150000 TASK=<unset> DEPTH=<unset> WORKER=<unset> CWD=$HWW$" "$CLAUDE_LOG" && [ "$(cat "$DEVKIT_DESK_HOME/h-reopen/ws")" != "$oldh_ws" ]'
fresh; "$desk" open h-lines --repo "$t/repo-herdr" --prompt $'first line\nsecond line' > /dev/null 2> "$t/h-lines.err"; rc=$?
waitfor "$CLAUDE_STARTED"
ok "herdr open: a multi-line prompt reaches claude as a one-line pointer to a file holding it" '[ $rc -eq 0 ] && grep -q "launch.md" "$CLAUDE_ARGS" && grep -qx "second line" "$DEVKIT_DESK_HOME/h-lines/launch.md"'

# h2: close finds the workspace when open was killed during workspace creation
mkrepo "$t/repo-kill"; RKill=$(phys "$t/repo-kill"); mkdir -p "$t/desks-kill"
rm -f "$t/wsgate.ready" "$t/wsgate.go"
STUB_HERDR_WS_GATE="$t/wsgate" DEVKIT_VIEW=herdr DEVKIT_DESK_HOME="$t/desks-kill" "$desk" open dkill --repo "$t/repo-kill" --prompt "kill" > "$t/kill.out" 2> "$t/kill.err" & kp=$!
waitfor "$t/wsgate.ready"
kill -TERM "$kp" 2>/dev/null
: > "$t/wsgate.go"
wait "$kp"; krc=$?
kwt="$RKill/.devkit/desks/dkill"
krec_ws=$(cat "$t/desks-kill/dkill/ws" 2>/dev/null || :)
kbefore=$(grep -l "^dkill$" "$HERDR_STATE"/*.label 2>/dev/null)
fresh
DEVKIT_VIEW=herdr DEVKIT_DESK_HOME="$t/desks-kill" "$desk" close dkill --force > "$t/kill.close" 2> "$t/kill.close.err"; crc=$?
kafter=$(grep -l "^dkill$" "$HERDR_STATE"/*.label 2>/dev/null)
ok "close: finds and closes the workspace of an open killed during workspace creation" '[ "$krc" -ne 0 ] && [ -z "$krec_ws" ] && [ -n "$kbefore" ] && [ "$crc" -eq 0 ] && [ -z "$kafter" ] && [ ! -e "$t/desks-kill/dkill" ] && [ ! -e "$kwt" ]'
fresh; STUB_HERDR_NOT_READY=1 "$desk" open h-trust --repo "$t/repo-herdr" --prompt "trust" > "$t/h-trust.out" 2> "$t/h-trust.err"; rc=$?
ok "herdr open: claude waiting at a startup question opens the desk and says to answer it" '[ $rc -eq 0 ] && grep -q "desk h-trust open" "$t/h-trust.out" && grep -qi "answer" "$t/h-trust.err" && ! grep -qi "could not start" "$t/h-trust.err"'
export DEVKIT_VIEW=rex

# --- close and the desk's own task: done only when nothing was recorded in it
mkrepo "$t/repo-task"
fresh; "$desk" open k-idle --repo "$t/repo-task" --prompt "idle" >/dev/null 2>&1; tk=$(cat "$DEVKIT_DESK_HOME/k-idle/task")
"$desk" close k-idle > "$t/k-idle.out" 2>&1; rc=$?
ok "close: a desk task with only its start row is marked done" '[ $rc -eq 0 ] && tail -1 "$t/repo-task/.devkit/tasks/$tk/ledger.tsv" | cut -f2 | grep -qx done'
fresh; "$desk" open k-work --repo "$t/repo-task" --prompt "work" >/dev/null 2>&1; tk=$(cat "$DEVKIT_DESK_HOME/k-work/task")
DEVKIT_DIR="$t/repo-task/.devkit" DEVKIT_TASK=$tk "$(dirname "$desk")/ledger" build "did something" why >/dev/null 2>&1
"$desk" close k-work > "$t/k-work.out" 2>&1; rc=$?
ok "close: a desk task with recorded work stays open and close says so" '[ $rc -eq 0 ] && ! cut -f2 "$t/repo-task/.devkit/tasks/$tk/ledger.tsv" | grep -qx done && grep -q "task $tk is still open" "$t/k-work.out"'

mkrepo "$t/repo-nodir"; fresh; "$desk" open k-nodir --repo "$t/repo-nodir" --prompt "nodir" >/dev/null 2>&1
rm -f "$DEVKIT_DESK_HOME/k-nodir/devkit_dir"; mkdir -p "$t/repo-nodir/.devkit/tasks/x1/run"; printf 'k-nodir\n' > "$t/repo-nodir/.devkit/tasks/x1/run/h9.desk"
"$desk" close k-nodir > "$t/k-nodir.out" 2>&1; rc=$?
ok "close: a record without devkit_dir still checks the repo's helpers" '[ $rc -ne 0 ] && grep -q "h9" "$t/k-nodir.out" && [ -d "$DEVKIT_DESK_HOME/k-nodir" ]'
"$desk" close k-nodir --force >/dev/null 2>&1

# half-open record, unknown desk and usage
mkdir -p "$DEVKIT_DESK_HOME/partial"; printf '%s\n' "$RC" > "$DEVKIT_DESK_HOME/partial/repo"; printf '%s\n' "$RC/.devkit/desks/partial" > "$DEVKIT_DESK_HOME/partial/worktree"; printf 'desk/partial\n' > "$DEVKIT_DESK_HOME/partial/branch"
"$desk" close partial > "$t/partial.out" 2> "$t/partial.err"; rc=$?
ok "close: works on a half-open record" '[ $rc -eq 0 ] && [ ! -e "$DEVKIT_DESK_HOME/partial" ]'
"$desk" close nosuch > "$t/nosuch.out" 2> "$t/nosuch.err"; rc=$?
ok "close: unknown desk refuses and points at list" '[ $rc -ne 0 ] && grep -q "nosuch" "$t/nosuch.err" && grep -q "list" "$t/nosuch.err"'
"$desk" > "$t/usage.out" 2> "$t/usage.err"; rc=$?
ok "usage: no command exits non-zero and names open/list/close" '[ $rc -ne 0 ] && grep -q "open" "$t/usage.err" && grep -q "close" "$t/usage.err"'
ok "desk: the desk instruction text has one definition" '[ "$(grep -c "one desk is one deliverable" "$desk")" -eq 1 ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
