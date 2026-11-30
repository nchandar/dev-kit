#!/usr/bin/env bash
# Real-rex eval: does the Rex the view backend assumes still behave? Needs a running Rex server,
# the rex CLI on PATH and REX_SESSION set (run it inside a Rex pane). Creates its own scratch
# session and kills it on exit. No tokens. Usage: evals/spawn-rex.sh
# Env: EVAL_REX (rex binary, default rex), REX_SESSION, EVAL_TIMEOUT (seconds per rex call, 10)
set -u
REX=${EVAL_REX:-rex}; limit=${EVAL_TIMEOUT:-10}
skip() { printf 'SKIP\tspawn-rex\t%s\n' "$1"; exit 2; }
command -v "$REX" >/dev/null 2>&1 || skip "rex not installed (tried: $REX)"
[ -n "${REX_SESSION:-}" ] || skip "REX_SESSION is unset; run inside a Rex pane or export it"
rx() { "$REX" --timeout "${limit}s" "$@"; }
rx whoami --json >/dev/null 2>&1 || skip "no running Rex server (tried: $REX whoami --json)"

S='' tmp='' evpid=''
cleanup() {
  [ -z "${evpid:-}" ] || kill "$evpid" 2>/dev/null
  [ -z "${S:-}" ] || "$REX" kill "$S" >/dev/null 2>&1
  [ -z "${tmp:-}" ] || rm -rf "$tmp"
}
trap cleanup EXIT INT TERM HUP
tmp=$(mktemp -d "${TMPDIR:-/tmp}/spawn-rex.XXXXXX") || { echo "spawn-rex: cannot make a temp dir" >&2; exit 2; }

out=$(rx new "spike-evals-$$" --json 2>&1) || {
  printf 'FAIL\tnew scratch session\t%s\n' "$(printf '%s' "$out" | head -1)"; exit 1; }
S=$(printf '%s' "$out" | sed -n 's/.*"session_id": *"\([^"]*\)".*/\1/p')
[ -n "$S" ] || { printf 'FAIL\tnew scratch session\tno session_id\n'; exit 1; }

jfield() { printf '%s' "$1" | tr '\n' ' ' | sed -n "s/.*\"$2\": *\"\([^\"]*\)\".*/\1/p"; }
jblock() { printf '%s' "$1" | tr '\n' ' ' | sed -n 's/.*"block_ids": *\[ *"\([^"]*\)".*/\1/p'; }
state_of() { printf '%s' "$1" | sed -n 's/.*"state": *"\([^"]*\)".*/\1/p' | head -1; }
wait_file() { local i=0; while [ "$i" -lt "$2" ]; do [ -s "$1" ] && return 0; i=$((i+1)); sleep 1; done; return 1; }
wait_block() { local i=0; while [ "$i" -lt "$2" ]; do rx block inspect -s "$S" "$1" >/dev/null 2>&1 && return 0; i=$((i+1)); sleep 0.5; done; return 1; }
in_order() { local rest=$1 want; shift; for want in "$@"; do case " $rest " in *" $want "*) rest=${rest#*"$want"};; *) return 1;; esac; done; return 0; }
n=0 bad=0
res() { n=$((n+1)); if [ "$2" = 0 ]; then printf 'PASS\t%s\t%s\n' "$1" "${3:-}"; else printf 'FAIL\t%s\t%s\n' "$1" "${3:-}"; bad=1; fi; }

# 1. window new runs the command with the cwd and env the view backend passes.
cat > "$tmp/probe1.sh" <<'EOS'
#!/bin/sh
printf 'FOO=%s\nCWD=%s\n' "$FOO" "$(pwd)" > "$1"
EOS
chmod +x "$tmp/probe1.sh"
w=$(rx window new -s "$S" "spawn-rex-1-$$" -c /tmp --focus=false --keep-open --json -- env FOO=bar sh "$tmp/probe1.sh" "$tmp/probe1.out" 2>&1)
W1=$(jfield "$w" window_id); B1=$(jblock "$w")
if [ -n "$W1" ]; then rc=0; else rc=1; fi; res "window new returns window_id" "$rc" "window_id=${W1:-none}"
if [ -n "$B1" ]; then rc=0; else rc=1; fi; res "window new returns block_ids" "$rc" "block=${B1:-none}"
wait_file "$tmp/probe1.out" 15
got=$(tr '\n' ' ' < "$tmp/probe1.out" 2>/dev/null)
grep -qx 'FOO=bar' "$tmp/probe1.out" 2>/dev/null; rc=$?; res "the window command saw FOO=bar" "$rc" "probe: ${got:-none}"
grep -qx 'CWD=/tmp' "$tmp/probe1.out" 2>/dev/null; rc=$?; res "the window command ran in /tmp" "$rc" "probe: ${got:-none}"

# 2. program_status reaches working, blocked, idle, done in order, on the call and on events.
ev="$tmp/events.log"
rx events -s "$S" --json > "$ev" 2>&1 & evpid=$!
sleep 1
cat > "$tmp/probe2.sh" <<'EOS'
#!/bin/sh
b64=$(printf '%s' 'probe says hi' | base64 | tr -d '\n')
for st in working blocked idle done; do
  printf '\033]7501;state=%s:app=probe:msg=%s\033\\' "$st" "$b64"
  sleep 3
done
sleep 5
EOS
chmod +x "$tmp/probe2.sh"
w=$(rx window new -s "$S" "spawn-rex-2-$$" -c /tmp --focus=false --keep-open --json -- sh "$tmp/probe2.sh" 2>&1)
B2=$(jblock "$w")
wait_block "$B2" 10
seen='' last='' i=0
while [ "$i" -lt 30 ]; do
  last=$(rx block call -s "$S" --block "$B2" program_status 2>/dev/null)
  st=$(state_of "$last")
  case " $seen " in *" $st "*) ;; *) [ -n "$st" ] && seen="$seen $st";; esac
  [ "$st" = 'done' ] && break
  i=$((i+1)); sleep 1
done
in_order "$seen" working blocked idle 'done'; rc=$?
res "program_status reads working, blocked, idle, done in order" "$rc" "seen:${seen:- none}"
printf '%s' "$last" | grep -q '"app":"probe"'; rc=$?; res "program_status names the probe app" "$rc" ""
printf '%s' "$last" | grep -q '"msg":"probe says hi"'; rc=$?; res "base64 msg reaches the record decoded" "$rc" ""
sleep 2; kill "$evpid" 2>/dev/null; wait "$evpid" 2>/dev/null; evpid=
estates=$(grep 'program_status_changed' "$ev" 2>/dev/null | grep '"app":"probe"' | grep -o '"state":"[a-z]*"' | sed 's/.*"state":"//;s/"//' | tr '\n' ' ')
in_order "$estates" working blocked idle 'done'; rc=$?
res "rex events reports program_status_changed in the same order" "$rc" "events:${estates:- none}"

# 3. send then send-key enter round-trips through a cat pane and capture sees it.
w=$(rx window new -s "$S" "spawn-rex-3-$$" -c /tmp --focus=false --keep-open --json -- cat 2>&1)
B3=$(jblock "$w")
wait_block "$B3" 10
rx send -s "$S" -b "$B3" 'spawn-rex-roundtrip' >/dev/null 2>&1; rc=$?
res "rex send accepts text" "$rc" ""
sleep 1
rx send-key -s "$S" -b "$B3" enter >/dev/null 2>&1; rc=$?
res "rex send-key enter submits" "$rc" ""
sleep 1
cap=$(rx capture -s "$S" -b "$B3" --trim 2>&1)
printf '%s' "$cap" | grep -q 'spawn-rex-roundtrip'; rc=$?
res "capture --trim shows the round-tripped text" "$rc" "capture: $(printf '%s' "$cap" | tr '\n' ' ' | cut -c1-120)"

# 4. window close removes the block; inspect agrees on both sides.
w=$(rx window new -s "$S" "spawn-rex-4-$$" -c /tmp --focus=false --keep-open --json -- cat 2>&1)
W4=$(jfield "$w" window_id); B4=$(jblock "$w")
wait_block "$B4" 10
rx block inspect -s "$S" "$B4" >/dev/null 2>&1; rc=$?
res "block inspect finds a live block" "$rc" ""
if [ -n "$W4" ]; then rx window close -s "$S" "$W4" >/dev/null 2>&1; rc=$?; else rc=1; fi
res "window close succeeds" "$rc" ""
sleep 1
if [ -n "$B4" ]; then rx block inspect -s "$S" "$B4" >/dev/null 2>&1; rc=$?; else rc=1; fi
if [ "$rc" != 0 ]; then pass_rc=0; else pass_rc=1; fi; res "block inspect fails after the window closed" "$pass_rc" "rc=$rc"

# 5. --keep-open leaves an exited block capturable and inspectable.
w=$(rx window new -s "$S" "spawn-rex-5-$$" -c /tmp --focus=false --keep-open --json -- sh -c 'echo KEEP-OPEN-MARKER' 2>&1)
B5=$(jblock "$w")
cap='' i=0
if [ -n "$B5" ]; then
  while [ "$i" -lt 15 ]; do
    cap=$(rx capture -s "$S" -b "$B5" --trim 2>&1)
    case "$cap" in *KEEP-OPEN-MARKER*) break;; esac
    i=$((i+1)); sleep 1
  done
fi
case "$cap" in *KEEP-OPEN-MARKER*) rc=0;; *) rc=1;; esac
res "--keep-open keeps an exited block capturable" "$rc" ""
if [ -n "$B5" ]; then rx block inspect -s "$S" "$B5" >/dev/null 2>&1; rc=$?; else rc=1; fi
res "--keep-open leaves the block inspectable" "$rc" ""

# 6. run --wait propagates the child exit status.
rx run -s "$S" --focus=false --wait -- sh -c 'exit 7' >/dev/null 2>&1; rc=$?
if [ "$rc" = 7 ]; then pass_rc=0; else pass_rc=1; fi; res "run --wait returns the child exit status" "$pass_rc" "rc=$rc"

printf '\n%d checks, %d failed\n' "$n" "$bad"
[ "$bad" = 0 ] || exit 1
exit 0
