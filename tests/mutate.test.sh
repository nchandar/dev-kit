#!/usr/bin/env bash
# Tests for bin/mutate against scratch repos with tiny fixture suites. Usage: tests/mutate.test.sh
set -u
unset DEVKIT_DIR DEVKIT_TASK DEVKIT_DEPTH CLAUDE_CODE_SESSION_ID
here=$(cd "$(dirname "$0")/.." && pwd); mutate="$here/bin/mutate"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
poll=0.05
OUT="$t/out"

repo() { # dir
  mkdir -p "$1/bin" "$1/tests"
  git -C "$1" init -q
  git -C "$1" config user.name t
  git -C "$1" config user.email t@example.com
}
commit_repo() { git -C "$1" add -A && git -C "$1" commit -qm "${2:-init}"; }
run_mut() { # dir args...
  local d=$1; shift
  ( cd "$d" && "$mutate" "$@" ) > "$OUT" 2>&1; rc=$?
  out=$(cat "$OUT")
}
mkcalc() { # dir bin-content test-content
  repo "$1"
  printf '#!/usr/bin/env bash\n# base\n' > "$1/bin/calc"
  printf '#!/usr/bin/env bash\n# base test\n' > "$1/tests/calc.test.sh"
  chmod +x "$1/bin/calc" "$1/tests/calc.test.sh"
  commit_repo "$1" init
  printf '%s' "$2" > "$1/bin/calc"
  printf '%s' "$3" > "$1/tests/calc.test.sh"
  chmod +x "$1/bin/calc" "$1/tests/calc.test.sh"
}

# --- caught bug
d="$t/caught"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
out=$("$PWD/bin/calc" 0)
[ "$out" = zero ]
'
run_mut "$d" --base HEAD
ok "a caught mutant exits 0 with 1 planted, 0 survived" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 0 survived$"'
ok "a caught mutant is not reported as a survivor" '! printf "%s\n" "$out" | grep -q "bin/calc:"'

# --- survivor and report shape
d="$t/surv"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
true
'
run_mut "$d" --base HEAD
ok "a survivor exits 0 and is summarized" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 1 survived$"'
ok "the survivor line names file:line, before and after" 'printf "%s\n" "$out" | grep -q "bin/calc:2" && printf "%s\n" "$out" | grep -q -- "-eq" && printf "%s\n" "$out" | grep -q -- "-ne"'

# --- strict exit
run_mut "$d" --base HEAD --strict
ok "strict exits 1 when a mutant survives" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -q "^1 planted, 1 survived$"'
d2="$t/strict-ok"; mkcalc "$d2" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
out=$("$PWD/bin/calc" 0)
[ "$out" = zero ]
'
run_mut "$d2" --base HEAD --strict
ok "strict exits 0 when no mutant survives" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 0 survived$"'

# --- red baseline
d="$t/red"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
exit 1
'
run_mut "$d" --base HEAD
ok "a red baseline exits 2" '[ $rc -eq 2 ]'
ok "a red baseline prints no planted result" '! printf "%s\n" "$out" | grep -q "planted"'

# --- no shell change
d="$t/nochange"; repo "$d"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/bin/plain"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/tests/plain.test.sh"
chmod +x "$d/bin/plain" "$d/tests/plain.test.sh"
printf 'hello\n' > "$d/README.md"
commit_repo "$d" init
printf 'changed\n' >> "$d/README.md"
printf '#!/usr/bin/env bash\n[ "$1" -eq 1 ]\n' > "$d/tests/helper.sh"
run_mut "$d" --base HEAD
ok "a non-shell change exits 0 and says so" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "no changed bash files"'
ok "no shell change prints no planted result" '! printf "%s\n" "$out" | grep -q "planted"'

# --- skipped dangerous line
d="$t/danger"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ] && rm -f "$1"; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
true
'
run_mut "$d" --base HEAD
ok "a dangerous line is skipped" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^0 planted, 0 survived$"'

d="$t/comment"; mkcalc "$d" '#!/usr/bin/env bash
# [ "$1" -eq 0 ] comment
true
' '#!/usr/bin/env bash
true
'
run_mut "$d" --base HEAD
ok "a comment line is skipped" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^0 planted, 0 survived$"'

# --- same seed, same mutants
d="$t/seed"; repo "$d"
printf 'base\n' > "$d/README.md"
commit_repo "$d" init
printf '#!/usr/bin/env bash\na=1; [ "$a" -eq 1 ] && echo a\nb=2; [ "$b" -ne 3 ] && echo b\nc=3; [ "$c" -lt 4 ] && echo c\nd=4; [ "$d" -gt 0 ] && echo d\ne=5; [ "$e" -le 5 ] && echo e\nf=6; [ "$f" -ge 6 ] && echo f\n' > "$d/bin/multi"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/tests/multi.test.sh"
chmod +x "$d/bin/multi" "$d/tests/multi.test.sh"
run_mut "$d" --base HEAD --max 2 --seed 7
out1=$out; rc1=$rc
run_mut "$d" --base HEAD --max 2 --seed 7
out2=$out; rc2=$rc
ok "same seed picks the same mutants" '[ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ "$out1" = "$out2" ] && printf "%s\n" "$out1" | grep -q "^2 planted, 2 survived$"'

# --- untracked file
d="$t/untracked"; repo "$d"
printf 'base\n' > "$d/README.md"
commit_repo "$d" init
printf '#!/usr/bin/env bash\nif [ "$1" -eq 0 ]; then echo zero; else echo other; fi\n' > "$d/bin/newtool"
printf '#!/usr/bin/env bash\nout=$("$PWD/bin/newtool" 0)\n[ "$out" = zero ]\n' > "$d/tests/newtool.test.sh"
chmod +x "$d/bin/newtool" "$d/tests/newtool.test.sh"
before=$(cksum < "$d/bin/newtool")
run_mut "$d" --base HEAD
after=$(cksum < "$d/bin/newtool")
ok "an untracked bash file is mutated and caught" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 0 survived$"'
ok "the untracked file in the real checkout is unchanged" '[ "$before" = "$after" ]'

# --- no suite
d="$t/nosuite"; repo "$d"
printf 'base\n' > "$d/README.md"
commit_repo "$d" init
printf '#!/usr/bin/env bash\nif [ "$1" -eq 0 ]; then echo zero; fi\n' > "$d/bin/orphan"
chmod +x "$d/bin/orphan"
run_mut "$d" --base HEAD
ok "a mutant with no suite is reported as no suite" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 1 survived$" && printf "%s\n" "$out" | grep -q "bin/orphan:2" && printf "%s\n" "$out" | grep -q "no suite"'

# --- real checkout untouched
d="$t/untouched"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
true
'
printf 'untracked\n' > "$d/notes.txt"
before_status=$(git -C "$d" status --porcelain)
before_idx=$(cksum < "$d/.git/index")
before_calc=$(cksum < "$d/bin/calc")
before_notes=$(cksum < "$d/notes.txt")
run_mut "$d" --base HEAD
after_status=$(git -C "$d" status --porcelain)
after_idx=$(cksum < "$d/.git/index")
after_calc=$(cksum < "$d/bin/calc")
after_notes=$(cksum < "$d/notes.txt")
ok "the real checkout, index and files are untouched" '[ "$before_status" = "$after_status" ] && [ "$before_idx" = "$after_idx" ] && [ "$before_calc" = "$after_calc" ] && [ "$before_notes" = "$after_notes" ]'

# --- --full reruns survivors with tests/run-all.sh
d="$t/full"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
true
'
printf '#!/usr/bin/env bash\n! grep -q -- "-ne" "$PWD/bin/calc"\n' > "$d/tests/run-all.sh"
chmod +x "$d/tests/run-all.sh"
run_mut "$d" --base HEAD --max 1
ok "without --full a survivor stays a survivor" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 1 survived$"'
run_mut "$d" --base HEAD --max 1 --full
ok "--full catches a survivor with tests/run-all.sh" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 0 survived$"'

# --- clean env and temp HOME
d="$t/env"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
out=$("$PWD/bin/calc" 0)
[ "$out" = zero ] || exit 1
[ -z "${DEVKIT_LEAK:-}${CLAUDE_LEAK:-}${REX_LEAK:-}${HERDR_LEAK:-}" ] || exit 1
[ "$HOME" != "$MUT_OUTER_HOME" ] || exit 1
[ -d "$HOME" ] && [ -w "$HOME" ] || exit 1
'
mkdir -p "$t/outerhome"
export DEVKIT_LEAK=1 CLAUDE_LEAK=1 REX_LEAK=1 HERDR_LEAK=1 MUT_OUTER_HOME="$t/outerhome"
run_mut "$d" --base HEAD
unset DEVKIT_LEAK CLAUDE_LEAK REX_LEAK HERDR_LEAK MUT_OUTER_HOME
ok "suites run with caller variables unset and a temp HOME" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 0 survived$" && [ -z "$(ls -A "$t/outerhome")" ]'

# --- a suite past the time limit counts as caught
d="$t/slow"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
if grep -q -- "-ne" "$PWD/bin/calc"; then
  sleep 30 # sleep-ok: fixture text, never run by this suite
fi
'
DEVKIT_MUTATE_TIMEOUT=1 run_mut "$d" --base HEAD
ok "a suite past the time limit is stopped and caught" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 0 survived$"'

# --- a suite that leaves a child behind
d="$t/child"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
( sleep 30 ) & # sleep-ok: fixture text, never run by this suite
echo $! > "$MUT_CHILD_PID"
true
'
export MUT_CHILD_PID="$t/child.pid"
run_mut "$d" --base HEAD
child=$(cat "$t/child.pid" 2>/dev/null || :)
n=0
while [ -n "$child" ] && kill -0 "$child" 2>/dev/null && [ "$n" -lt 20 ]; do sleep "$poll"; n=$((n+1)); done
ok "a leftover suite child does not hang or survive" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^1 planted, 1 survived$" && [ -n "$child" ] && ! kill -0 "$child" 2>/dev/null'
unset MUT_CHILD_PID

# --- INT and TERM stop children and remove clones
d="$t/int"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; else echo other; fi
' '#!/usr/bin/env bash
if grep -q -- "-ne" "$PWD/bin/calc"; then
  echo $$ > "$MUT_STARTED"
  ( sleep 30 ) & # sleep-ok: fixture text, never run by this suite
  echo $! > "$MUT_CHILD_PID"
  sleep 30 # sleep-ok: fixture text, never run by this suite
fi
'
int_case() { # sig name
  local sig=$1 name=$2 st="$t/$2.started" pidf="$t/$2.pid" childf="$t/$2.child" tmp="$t/$2.tmp"
  mkdir -p "$tmp"; rm -f "$st" "$pidf" "$childf"
  MUT_STARTED="$st" MUT_CHILD_PID="$childf" export MUT_STARTED MUT_CHILD_PID
  ( cd "$d" || exit 1; export TMPDIR="$tmp"; exec perl -e '$SIG{INT}="DEFAULT"; $SIG{TERM}="DEFAULT"; exec @ARGV' -- "$mutate" --base HEAD --max 1 --jobs 1 ) > "$t/$name.out" 2>&1 &
  local mpid=$! n=0
  while { [ ! -s "$st" ] || [ ! -s "$childf" ]; } && [ "$n" -lt 200 ]; do sleep "$poll"; n=$((n+1)); done
  i_started=0; [ -s "$st" ] && [ -s "$childf" ] && i_started=1
  kill -"$sig" "$mpid" 2>/dev/null
  wait "$mpid" 2>/dev/null; i_rc=$?
  i_spid=$(cat "$st" 2>/dev/null || :)
  i_cpid=$(cat "$childf" 2>/dev/null || :)
  n=0
  while [ "$n" -lt 20 ]; do
    if { [ -z "$i_spid" ] || ! kill -0 "$i_spid" 2>/dev/null; } && { [ -z "$i_cpid" ] || ! kill -0 "$i_cpid" 2>/dev/null; }; then break; fi
    sleep "$poll"; n=$((n+1))
  done
  i_left=$(ls -A "$tmp" 2>/dev/null | wc -l | tr -d ' ')
}
int_case INT int
ok "INT stops mutate and removes its clones" '[ $i_started -eq 1 ] && [ $i_rc -eq 130 ] && [ "$i_left" = 0 ]'
ok "INT stops the suite and its child" '[ -n "$i_spid" ] && ! kill -0 "$i_spid" 2>/dev/null && [ -n "$i_cpid" ] && ! kill -0 "$i_cpid" 2>/dev/null'
int_case TERM term
ok "TERM stops mutate and removes its clones" '[ $i_started -eq 1 ] && [ $i_rc -eq 143 ] && [ "$i_left" = 0 ]'
ok "TERM stops the suite and its child" '[ -n "$i_spid" ] && ! kill -0 "$i_spid" 2>/dev/null && [ -n "$i_cpid" ] && ! kill -0 "$i_cpid" 2>/dev/null'

# --- INT and TERM stop a job's clone process group
d="$t/sigclone"; repo "$d"
printf 'base\n' > "$d/README.md"; commit_repo "$d" init
printf '#!/usr/bin/env bash\nif [ "$1" -eq 1 ]; then echo one; fi\n' > "$d/bin/foo"; chmod +x "$d/bin/foo"
stubdir="$t/gitstub"; mkdir -p "$stubdir"
realgit=$(command -v git)
cat > "$stubdir/git" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = clone ]; then
  echo \$\$ > "\$CLONE_PID_FILE"
  echo 1 >> "\$CLONE_COUNT_FILE"
  exec sleep 30 # sleep-ok: fixture stub, killed by signal under test
fi
exec "$realgit" "\$@"
EOF
chmod +x "$stubdir/git"
for sig in TERM INT; do
  pidf="$t/clone.$sig.pid"; cntf="$t/clone.$sig.count"; rm -f "$pidf" "$cntf"
  case $sig in TERM) want=143;; INT) want=130;; esac
  ( cd "$d" || exit 1; PATH="$stubdir:$PATH" CLONE_PID_FILE="$pidf" CLONE_COUNT_FILE="$cntf" exec perl -e '$SIG{INT}="DEFAULT"; $SIG{TERM}="DEFAULT"; exec @ARGV' -- "$mutate" --base HEAD --max 1 --jobs 1 ) > "$t/clone.$sig.out" 2>&1 &
  mpid=$!
  n=0
  while [ ! -s "$pidf" ] && [ "$n" -lt 200 ]; do sleep "$poll"; n=$((n+1)); done
  cpid=$(cat "$pidf" 2>/dev/null || :)
  started=0; [ -n "$cpid" ] && kill -0 "$cpid" 2>/dev/null && started=1
  kill -"$sig" "$mpid" 2>/dev/null
  wait "$mpid" 2>/dev/null; mrc=$?
  n=0
  while [ -n "$cpid" ] && kill -0 "$cpid" 2>/dev/null && [ "$n" -lt 40 ]; do sleep "$poll"; n=$((n+1)); done
  alive=0; [ -n "$cpid" ] && kill -0 "$cpid" 2>/dev/null && alive=1
  [ "$alive" -eq 1 ] && kill -KILL "$cpid" 2>/dev/null
  ok "$sig during clone stops the job process group" '[ "$started" -eq 1 ] && [ "$mrc" -eq "$want" ] && [ "$alive" -eq 0 ]'
done

# --- "exit 1" inside "exit 127" is not a planted bug
d="$t/exit127"; mkcalc "$d" '#!/usr/bin/env bash
command -v bash >/dev/null || exit 127
echo ok
' '#!/usr/bin/env bash
"$PWD/bin/calc" >/dev/null
'
run_mut "$d" --base HEAD
ok "exit 127 is never turned into exit 027" '! printf "%s\n" "$out" | grep -q "exit 027"'

# --- --no-baseline: the caller has just run the suites; --limit: stop on time and say what is missing
d="$t/nobase"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; fi
' '#!/usr/bin/env bash
echo ran >> "$RAN"
[ "$("$PWD/bin/calc" 0)" = zero ]
'
export RAN="$t/ran"; : > "$RAN"; run_mut "$d" --base HEAD; both=$(wc -l < "$RAN")
: > "$RAN"; run_mut "$d" --base HEAD --no-baseline; one=$(wc -l < "$RAN")
ok "--no-baseline runs each suite once less and still catches the bug" '[ $rc -eq 0 ] && [ "$both" -eq 2 ] && [ "$one" -eq 1 ] && [ "$out" = "1 planted, 0 survived" ]'
d="$t/limit"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; fi
' '#!/usr/bin/env bash
echo $$ > "$HANG"
sleep 60 # sleep-ok: a hung suite, killed at --limit
'
export HANG="$t/hang"; run_mut "$d" --base HEAD --no-baseline --limit 2
ok "--limit stops a hung suite, exits 0 and counts what did not finish" '[ $rc -eq 0 ] && [ "$out" = "0 planted, 0 survived, 1 not finished in 2s" ]'
ok "--limit leaves no suite behind" '[ -s "$HANG" ] && ! kill -0 "$(cat "$HANG")" 2>/dev/null'
run_mut "$d" --base HEAD --limit x
ok "--limit wants whole seconds" '[ $rc -eq 2 ]'

# --- zero jobs in any spelling is refused, never an endless loop
d="$t/jobs00"; mkcalc "$d" '#!/usr/bin/env bash
if [ "$1" -eq 0 ]; then echo zero; fi
' '#!/usr/bin/env bash
"$PWD/bin/calc" 0
'
( cd "$d" && exec perl -e 'alarm 20; exec @ARGV' "$here/bin/mutate" --base HEAD --jobs 00 ) >/dev/null 2>&1; rc=$?
ok "--jobs 00 is refused with exit 2" '[ $rc -eq 2 ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
