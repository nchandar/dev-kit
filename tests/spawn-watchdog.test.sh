#!/usr/bin/env bash
# Regression: spawn's timeout and session-delete watchdogs must not outlive a SIGKILLed spawner,
# must still enforce a real timeout, and must never signal a pid whose start time changed (reused pid).
# Usage: tests/spawn-watchdog.test.sh  (fake CLI, scratch repo, no network)
set -u
unset DEVKIT_DEPTH  # this suite must pass when run from inside a worker too
unset CLAUDE_CODE_SESSION_ID
unset DEVKIT_MODEL DEVKIT_SAFE DEVKIT_DRYRUN DEVKIT_MAX_WORKERS DEVKIT_MAX_DEPTH DEVKIT_CHILD_WAIT DEVKIT_TIMEOUT DEVKIT_VIEW DEVKIT_VIEW_KEEP DEVKIT_VIEW_NOTIFY DEVKIT_MODE DEVKIT_POLL DEVKIT_GRACE DEVKIT_IDLE_WAIT DEVKIT_STOP_TIMEOUT GIT_CONFIG_COUNT
for i in 0 1 2 3 4 5 6 7 8 9; do unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"; done
here=$(cd "$(dirname "$0")/.." && pwd); spawn="$here/bin/spawn"; ledger="$here/bin/ledger"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d)
trap 'cleanup' EXIT
cleanup() {
  rm -f "$t"/gate* 2>/dev/null
  pkill -9 -f "$t/tmp" 2>/dev/null
  pkill -9 -f "$t/sleepgate" 2>/dev/null
  for d in "$t"/sec-*/.devkit; do
    [ -d "$d" ] || continue
    for p in "$d"/fakepid-*; do [ -f "$p" ] && kill -9 "$(cat "$p")" 2>/dev/null; done
    [ -s "$d/delpid" ] && kill -9 "$(cat "$d/delpid")" 2>/dev/null
  done
  for f in "$t"/pids* "$t"/*.pids; do [ -f "$f" ] && for p in $(cat "$f"); do kill -9 "$p" 2>/dev/null; done; done
  rm -rf "$t"
}
mkdir -p "$t/home"
export HOME="$t/home"
export DEVKIT_MODE=headless DEVKIT_TIMEOUT=0 DEVKIT_VIEW=off DEVKIT_VIEW_CLOSE_DELAY=0
# tripwire: a PATH-first fake herdr so a real one on the machine is never reached
tripwire="$t/tripwire"; mkdir -p "$tripwire"
printf '#!/usr/bin/env bash\necho "$*" >> "$HERDR_TRIPWIRE_LOG"\nexit 1\n' > "$tripwire/herdr"
chmod +x "$tripwire/herdr"; export PATH="$tripwire:$PATH"
echo "do the thing" > "$t/brief.md"
cat > "$t/fake" <<'F'
#!/usr/bin/env bash
echo $$ > "$DEVKIT_DIR/fakepid-${FAKE_ID:-x}"
trap 'echo "term ${FAKE_ID:-x}" >> "$DEVKIT_DIR/signals"; exit 143' TERM
[ -z "${FAKE_HOLD:-}" ] || while [ -e "$FAKE_HOLD" ]; do sleep 0.1; done # sleep-ok: bounded by the test, which removes the hold
sleep "${FAKE_SLEEP:-0}"
printf 'ran %s\n\n## Checklist\n- [x] 1. done\n' "${FAKE_ID:-x}" > "$2"
F
chmod +x "$t/fake"; export DEVKIT_FAKE="$t/fake"
cat > "$t/stubborn-child" <<'F'
#!/usr/bin/env bash
trap '' TERM
echo $$ >> "$STUBBORN_PIDS"
[ "$1" != 1 ] || "$0" 0 &
while :; do sleep 0.2; done # sleep-ok: stub ignores TERM until the group is KILLed
F
cat > "$t/stubborn-fake" <<'F'
#!/usr/bin/env bash
echo $$ > "$DEVKIT_DIR/fakepid-${FAKE_ID:-x}"
"$STUBBORN_CHILD" "${STUBBORN_LEVEL:-0}" &
while :; do sleep 0.2; done # sleep-ok: stub leader exits on TERM, unlike its child
F
chmod +x "$t/stubborn-child" "$t/stubborn-fake"
pswrap="$t/pswrap"; mkdir -p "$pswrap"; realps=$(command -v ps)
cat > "$pswrap/ps" <<W
#!/usr/bin/env bash
pid= prev=
for a in "\$@"; do [ "\$prev" = -p ] && pid=\$a; prev=\$a; done
case " \$* " in
  *" lstart="*) if [ -n "\$pid" ] && [ -s "\$WDPIDFILE" ] && [ "\$pid" = "\$(cat "\$WDPIDFILE")" ]; then
    n=\$(( \$(cat "\$WDSTATE" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "\$WDSTATE"; echo "Thu Jan  1 00:00:0\$n 1970"; exit
  fi;;
esac
exec $realps "\$@"
W
chmod +x "$pswrap/ps"
# the shorter stop_session watchdog: SIGKILLed spawner during a hung session delete
hs="$t/hs"; mkdir -p "$hs"
cat > "$hs/herdr" <<'H'
#!/usr/bin/env bash
echo "$*" >> "$HERDR_LOG"
case "$1 $2" in
  "tab list") ;;
  "tab create") echo '{"result":{"root_pane":{"pane_id":"X:p9","tab_id":"X:t9"},"tab":{"tab_id":"X:t9"}}}';;
  "agent prompt")
    pf=$(printf '%s' "$4" | sed -n 's/^Read \(.*\) and follow it.*/\1/p')
    hf=$(sed -n 's/.*to this absolute path: \(.*\)$/\1/p' "$pf" | head -1)
    printf 'stub handoff\n## Checklist\n- [x] 1. done\n' > "$hf";;
esac
true
H
cat > "$hs/opencode" <<'O'
#!/usr/bin/env bash
if [ "$1 $2" = "session export" ]; then # spawn deletes a session only after its usage was saved
  echo '{"info":{"tokens":{"input":1,"output":1,"cache":{"read":0,"write":0}}},"messages":[]}'
fi
if [ "$1 $2" = "session delete" ]; then
  echo $$ > "$FAKE_DEL_PID"
  while [ -e "$FAKE_DEL_HOLD" ]; do sleep 0.1; done # sleep-ok: bounded by the test, which removes the hold
fi
true
O
chmod +x "$hs/herdr" "$hs/opencode"
# a second TERM or INT during cleanup must not abort it; cleanup is held inside its grace by a PATH sleep stub
sgate="$t/sleepgate"; mkdir -p "$sgate"; realsleep=$(command -v sleep)
cat > "$sgate/sleep" <<'S'
#!/usr/bin/env bash
if [ "$1" = 1 ] && [ -n "${SLEEP_GATE:-}" ] && [ -e "$SLEEP_GATE" ]; then
  echo hit > "$SLEEP_GATE.hit"
  n=0
  while [ -e "$SLEEP_GATE" ] && [ "$n" -lt 200 ]; do "$REAL_SLEEP" 0.05; n=$((n+1)); done # sleep-ok: bounded gate release poll
  exit
fi
exec "$REAL_SLEEP" "$@"
S
chmod +x "$sgate/sleep"
cat > "$t/ignore-fake" <<'F'
#!/usr/bin/env bash
trap '' TERM
echo $$ > "$DEVKIT_DIR/fakepid-${FAKE_ID:-x}"
while :; do sleep 0.2; done # sleep-ok: stub ignores TERM until cleanup KILLs it
F
chmod +x "$t/ignore-fake"
waitfile() { local n=0; while [ ! -s "$1" ] && [ $n -lt 100 ]; do sleep 0.05; n=$((n+1)); done; } # sleep-ok: bounded poll for a process pid file
# the guard starts a moment after the worker; a kill before that leaves nothing to test. Its first poll sleep leaves a mark, which a slow machine cannot miss
gsleep="$t/gsleep"; mkdir -p "$gsleep"
printf '#!/usr/bin/env bash\n[ "$1" != 2 ] || [ -z "${GUARD_MARK:-}" ] || echo up > "$GUARD_MARK"\nexec %s "$@"\n' "$realsleep" > "$gsleep/sleep"; chmod +x "$gsleep/sleep"
waitguard() { waitfile "$1"; [ -s "$1" ]; }
# bash drops about 1 in 150 INTs that reach only the script while it runs a short command (TERM is never lost), so press it again until cleanup starts
int_until() { local n=0; while [ $n -lt 200 ] && [ ! -s "$2" ] && kill -0 "$1" 2>/dev/null; do [ $((n % 20)) -ne 0 ] || kill -INT "$1" 2>/dev/null; sleep 0.05; n=$((n+1)); done; } # sleep-ok: bounded poll for the cleanup marker
waitpidgone() { local n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 100 ]; do sleep 0.1; n=$((n+1)); done; } # sleep-ok: bounded poll for a process to exit
# only this scratch run's frozen spawn copies: each test gets its own TMPDIR under $t, so the pattern cannot match another session or test
frozen_left() { ps -eo pid=,command= 2>/dev/null | grep -F "$t/tmp" | grep -v grep; }
leftof() { ps -eo pid=,command= 2>/dev/null | grep -F "$1" | grep -v grep; }
waitfrozen() { local p=$1 n=0; while [ -n "$(leftof "$p")" ] && [ $n -lt 160 ]; do sleep 0.1; n=$((n+1)); done; } # sleep-ok: bounded poll for one watchdog to exit
mktmp() { mkdir -p "$t/$1"; }
setup_section() { # name: isolates repo, HOME, DEVKIT_DIR and task so sections can run side by side
  local s="$t/sec-$1"
  mkdir -p "$s/home" "$s/repo"
  export HOME="$s/home" DEVKIT_DIR="$s/.devkit" HERDR_TRIPWIRE_LOG="$s/herdr-tripwire.log"
  : > "$HERDR_TRIPWIRE_LOG"
  cd "$s/repo" || exit 2
  git init -q .
  echo base > f.txt
  cat > .gitignore <<'I'
/fake
/brief*.md
/*.log
I
  git add -A && git -c user.name=t -c user.email=t@t commit -qm init
  T=$("$ledger" start drop-watchdog x); export DEVKIT_TASK=$T
  TD="$DEVKIT_DIR/tasks/$T"
}

sec_killed() {
# --- a SIGKILLed spawner whose worker ends leaves no timeout watchdog behind
hold1="$t/hold1"; : > "$hold1"; mktmp tmp1
PATH="$gsleep:$PATH" GUARD_MARK="$t/guard1" TMPDIR="$t/tmp1" FAKE_ID=w1 FAKE_HOLD="$hold1" DEVKIT_TIMEOUT=30 "$spawn" w1 fake "$t/brief.md" >/dev/null 2>&1 & sp=$!
waitfile "$DEVKIT_DIR/fakepid-w1"; w1=$(cat "$DEVKIT_DIR/fakepid-w1")
waitguard "$t/guard1"; g1=$?; kill -KILL "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
rm -f "$hold1"
waitpidgone "$w1"
waitfrozen "$t/tmp1"
ok "a killed spawner whose worker ends leaves no watchdog within a few seconds" '[ $g1 -eq 0 ] && [ -z "$(leftof "$t/tmp1")" ] && ! kill -0 "$w1" 2>/dev/null'
}

sec_live() {
# --- a live worker is still time-stopped when its spawner was SIGKILLed
mktmp tmp2
PATH="$gsleep:$PATH" GUARD_MARK="$t/guard2" TMPDIR="$t/tmp2" FAKE_ID=w2 FAKE_SLEEP=30 DEVKIT_TIMEOUT=4 "$spawn" w2 fake "$t/brief.md" >/dev/null 2>&1 & sp=$!
waitfile "$DEVKIT_DIR/fakepid-w2"; w2=$(cat "$DEVKIT_DIR/fakepid-w2")
waitguard "$t/guard2"; g2=$?; kill -KILL "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
n=0; while kill -0 "$w2" 2>/dev/null && [ $n -lt 120 ]; do sleep 0.1; n=$((n+1)); done # sleep-ok: bounded poll for the timeout to kill the worker
waitfrozen "$t/tmp2"
ok "a real timeout still stops the worker after its spawner was killed" '[ $g2 -eq 0 ] && [ -f "$TD/run/w2.timedout" ] && ! kill -0 "$w2" 2>/dev/null && grep -q "^term w2$" "$DEVKIT_DIR/signals" 2>/dev/null && [ -z "$(leftof "$t/tmp2")" ]'
}

sec_reused() {
# --- a pid whose start time changed (reused pid) is never signalled
export WDPIDFILE="$DEVKIT_DIR/fakepid-w3" WDSTATE="$t/pscount"
mktmp tmp3
PATH="$gsleep:$pswrap:$PATH" GUARD_MARK="$t/guard3" TMPDIR="$t/tmp3" FAKE_ID=w3 FAKE_SLEEP=120 DEVKIT_TIMEOUT=4 "$spawn" w3 fake "$t/brief.md" >/dev/null 2>&1 & sp=$!
waitfile "$DEVKIT_DIR/fakepid-w3"; w3=$(cat "$DEVKIT_DIR/fakepid-w3")
waitguard "$t/guard3"; g3=$?; kill -KILL "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
waitfrozen "$t/tmp3"
ok "a reused pid (start time mismatch) is never signalled" '[ $g3 -eq 0 ] && [ -z "$(leftof "$t/tmp3")" ] && kill -0 "$w3" 2>/dev/null && ! grep -q "^term w3$" "$DEVKIT_DIR/signals" 2>/dev/null'
kill -KILL -- "-$w3" 2>/dev/null; waitpidgone "$w3"
}

sec_stop() {
# --- the shorter stop_session watchdog: SIGKILLed spawner during a hung session delete
hold4="$t/hold4"; : > "$hold4"; mktmp tmp4
( export PATH="$hs:$PATH" TMPDIR="$t/tmp4" DEVKIT_MODE=auto DEVKIT_VIEW=herdr DEVKIT_POLL=1 DEVKIT_GRACE=0 DEVKIT_STOP_TIMEOUT=30 HERDR_LOG="$t/herdr4.log" FAKE_DEL_HOLD="$hold4" FAKE_DEL_PID="$DEVKIT_DIR/delpid"; exec "$spawn" sd opencode "$t/brief.md" ) >/dev/null 2>&1 & sp=$!
waitfile "$DEVKIT_DIR/delpid"; dpid=$(cat "$DEVKIT_DIR/delpid" 2>/dev/null)
kill -KILL "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
rm -f "$hold4"
waitpidgone "$dpid"
waitfrozen "$t/tmp4"
ok "a killed spawner during session delete leaves no stop watchdog once the delete ends" '[ -n "$dpid" ] && [ -z "$(leftof "$t/tmp4")" ] && ! kill -0 "$dpid" 2>/dev/null'
}

sec_stubborn() {
# --- timeout with a TERM-ignoring descendant: leader exits at once, spawn must wait for the group KILL
rm -rf "$DEVKIT_DIR"/run/slot.*
mktmp tmp5; rm -f "$t/pids5"
TMPDIR="$t/tmp5" STUBBORN_CHILD="$t/stubborn-child" STUBBORN_PIDS="$t/pids5" STUBBORN_LEVEL=1 FAKE_ID=s5 DEVKIT_FAKE="$t/stubborn-fake" DEVKIT_TIMEOUT=1 "$spawn" s5 fake "$t/brief.md" >/dev/null 2>&1; rc5=$?
pids5=$(tr '\n' ' ' < "$t/pids5" 2>/dev/null)
alive5=0; n5=0; for p in $pids5; do n5=$((n5+1)); kill -0 "$p" 2>/dev/null && alive5=$((alive5+1)); done
ok "timeout leaves no TERM-ignoring child or grandchild alive after spawn returns" '[ "$rc5" -ne 0 ] && [ "$n5" -eq 2 ] && [ "$alive5" -eq 0 ]'
ok "timed-out spawn reports timeout and frees its slot and id claim" 'grep -q "^timeout" "$TD/run/s5.status" && [ -z "$(ls -d "$DEVKIT_DIR/run"/slot.* 2>/dev/null)" ] && [ ! -d "$TD/run/s5.claim" ]'
for p in $pids5; do kill -KILL "$p" 2>/dev/null; done
}

sec_interrupt() {
# --- interrupt with a TERM-ignoring child: the existing single-signal grace then group KILL still clears the tree
rm -rf "$DEVKIT_DIR"/run/slot.*
mktmp tmp6; rm -f "$t/pids6"
TMPDIR="$t/tmp6" STUBBORN_CHILD="$t/stubborn-child" STUBBORN_PIDS="$t/pids6" FAKE_ID=s6 DEVKIT_FAKE="$t/stubborn-fake" DEVKIT_TIMEOUT=0 "$spawn" s6 fake "$t/brief.md" >/dev/null 2>&1 & sp=$!
waitfile "$DEVKIT_DIR/fakepid-s6"; w6=$(cat "$DEVKIT_DIR/fakepid-s6" 2>/dev/null)
waitfile "$t/pids6"
kill -TERM "$sp" 2>/dev/null; wait "$sp"; rc6=$?
pids6=$(tr '\n' ' ' < "$t/pids6" 2>/dev/null)
alive6=0; n6=0; for p in $pids6; do n6=$((n6+1)); kill -0 "$p" 2>/dev/null && alive6=$((alive6+1)); done
ok "interrupt kills a TERM-ignoring child and exits 143" '[ "$rc6" -eq 143 ] && [ "$n6" -eq 1 ] && [ "$alive6" -eq 0 ] && ! kill -0 "$w6" 2>/dev/null'
for p in $pids6; do kill -KILL "$p" 2>/dev/null; done
}

sec_double() {
# TERM then TERM during cleanup
rm -rf "$DEVKIT_DIR"/run/slot.*
mktmp tmp7; g7="$t/gate7"; : > "$g7"
TMPDIR="$t/tmp7" PATH="$sgate:$PATH" REAL_SLEEP="$realsleep" SLEEP_GATE="$g7" FAKE_ID=i7 DEVKIT_TIMEOUT=0 DEVKIT_FAKE="$t/ignore-fake" "$spawn" i7 fake "$t/brief.md" >/dev/null 2>&1 & sp=$!
waitfile "$DEVKIT_DIR/fakepid-i7"; w7=$(cat "$DEVKIT_DIR/fakepid-i7" 2>/dev/null)
kill -TERM "$sp" 2>/dev/null; waitfile "$g7.hit"; kill -TERM "$sp" 2>/dev/null; rm -f "$g7"
wait "$sp"; rc7=$?
ok "a second TERM during cleanup is ignored and ends with 143" '[ "$rc7" -eq 143 ]'
ok "TERM then TERM leaves no worker, id claim or slot" '[ -n "$w7" ] && ! kill -0 "$w7" 2>/dev/null && [ ! -d "$TD/run/i7.claim" ] && [ -z "$(ls -d "$DEVKIT_DIR/run"/slot.* 2>/dev/null)" ] && grep -q "^killed 143" "$TD/run/i7.status"'

# TERM then INT during cleanup
rm -rf "$DEVKIT_DIR"/run/slot.*
mktmp tmp8; g8="$t/gate8"; : > "$g8"
( export TMPDIR="$t/tmp8" PATH="$sgate:$PATH" REAL_SLEEP="$realsleep" SLEEP_GATE="$g8" FAKE_ID=i8 DEVKIT_TIMEOUT=0 DEVKIT_FAKE="$t/ignore-fake"
  exec perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' "$spawn" i8 fake "$t/brief.md" ) >/dev/null 2>&1 & sp=$!
waitfile "$DEVKIT_DIR/fakepid-i8"; w8=$(cat "$DEVKIT_DIR/fakepid-i8" 2>/dev/null)
kill -TERM "$sp" 2>/dev/null; waitfile "$g8.hit"; kill -INT "$sp" 2>/dev/null; rm -f "$g8"
wait "$sp"; rc8=$?
ok "a second INT during cleanup keeps the first TERM code 143 and cleans up" '[ "$rc8" -eq 143 ] && [ -n "$w8" ] && ! kill -0 "$w8" 2>/dev/null && [ ! -d "$TD/run/i8.claim" ] && [ -z "$(ls -d "$DEVKIT_DIR/run"/slot.* 2>/dev/null)" ]'

# INT then TERM during cleanup keeps the first INT code 130
rm -rf "$DEVKIT_DIR"/run/slot.*
mktmp tmp9; g9="$t/gate9"; : > "$g9"
( export TMPDIR="$t/tmp9" PATH="$sgate:$PATH" REAL_SLEEP="$realsleep" SLEEP_GATE="$g9" FAKE_ID=i9 DEVKIT_TIMEOUT=0 DEVKIT_FAKE="$t/ignore-fake"
  exec perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' "$spawn" i9 fake "$t/brief.md" ) >/dev/null 2>&1 & sp=$!
waitfile "$DEVKIT_DIR/fakepid-i9"; w9=$(cat "$DEVKIT_DIR/fakepid-i9" 2>/dev/null)
int_until "$sp" "$g9.hit"; kill -TERM "$sp" 2>/dev/null; rm -f "$g9"
wait "$sp"; rc9=$?
ok "a second TERM during cleanup keeps the first INT code 130 and cleans up" '[ "$rc9" -eq 130 ] && [ -n "$w9" ] && ! kill -0 "$w9" 2>/dev/null && [ ! -d "$TD/run/i9.claim" ] && [ -z "$(ls -d "$DEVKIT_DIR/run"/slot.* 2>/dev/null)" ]'
}

sec_zero() {
# --- a leading zero is decimal: 08 seconds is a timeout, not an octal error that switches it off
mktmp tmp8z
TMPDIR="$t/tmp8z" FAKE_ID=z8 FAKE_SLEEP=20 DEVKIT_TIMEOUT=08 "$spawn" z8 fake "$t/brief.md" >/dev/null 2>&1; rc=$?
ok "DEVKIT_TIMEOUT=08 still stops the worker" '[ -f "$TD/run/z8.timedout" ] && [ $rc -ne 0 ]'
}

# Each section has its own repo, HOME, DEVKIT_DIR and task, so all eight run side by side; logs merge in order.
section() { # name fn
  ( npass=0; nfail=0
    ok() { if eval "$2"; then npass=$((npass+1)); echo "ok   $1"; else nfail=$((nfail+1)); echo "FAIL $1   [$2]"; fi; }
    setup_section "$1"
    eval "$2"
    echo "$npass $nfail" > "$t/$1.cnt" ) > "$t/$1.log" 2>&1 &
}
for s in killed live reused stop stubborn interrupt double zero; do section "$s" "sec_$s"; done
wait
for s in killed live reused stop stubborn interrupt double zero; do
  cat "$t/$s.log"; if read -r p f < "$t/$s.cnt" 2>/dev/null; then pass=$((pass+p)); fail=$((fail+f)); else fail=$((fail+1)); echo "FAIL section $s crashed"; fi
done
# --- the whole scratch run is clean (a leak in any test above fails here too)
ok "no dk-spawn process of the scratch run remains after the suite" '[ -z "$(frozen_left)" ]'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
