#!/usr/bin/env bash
# Tests for bin/pick against scratch repos with tiny fixture branches. Usage: tests/pick.test.sh
set -u
unset DEVKIT_DIR DEVKIT_TASK DEVKIT_DEPTH CLAUDE_CODE_SESSION_ID
here=$(cd "$(dirname "$0")/.." && pwd); pick="$here/bin/pick"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/outerhome"
export HOME="$t/outerhome"
poll=0.05
OUT="$t/out"

repo() { # dir
  mkdir -p "$1/bin" "$1/tests"
  git -C "$1" init -q
  git -C "$1" symbolic-ref HEAD refs/heads/base
  git -C "$1" config user.name t
  git -C "$1" config user.email t@example.com
}
commit() { git -C "$1" add -A && git -C "$1" commit -qm "${2:-work}" --allow-empty; }
newbranch() { git -C "$1" checkout -q -b "$2" base; mkdir -p "$1/tests"; }
mkbase() { # dir
  repo "$1"
  cat > "$1/bin/tool" <<'EOF'
#!/usr/bin/env bash
echo base
EOF
  cat > "$1/check.sh" <<'EOF'
#!/usr/bin/env bash
for f in tests/*.test.sh; do [ -f "$f" ] || continue; bash "$f" || exit 1; done
EOF
  chmod +x "$1/bin/tool" "$1/check.sh"
  commit "$1" base
}
add_mutate() { # dir
  cat > "$1/bin/mutate" <<'EOF'
#!/usr/bin/env bash
case " $* " in
  *" --max ${PICK_EXPECT_MAX:-10} "*) ;;
  *) echo "bad args: $*" >&2; exit 2;;
esac
[ -n "${PICK_STUB_LOG:-}" ] && printf '%s\n' "$*" >> "$PICK_STUB_LOG"
if [ -f mutate-fail ]; then exit 2; fi
cat mutants.txt
EOF
  chmod +x "$1/bin/mutate"
  printf '0 planted, 0 survived\n' > "$1/mutants.txt"
  commit "$1" mutate
}
run_pick() { # dir args...
  local d=$1; shift
  # the stub is the fixture's own copy, passed by path: pick itself never looks for one in the project
  if [ -f "$d/bin/mutate" ]; then ( cd "$d" && DEVKIT_PICK_MUTATE="$d/bin/mutate" "$pick" "$@" ) > "$OUT" 2>&1; rc=$?
  else ( cd "$d" && "$pick" "$@" ) > "$OUT" 2>&1; rc=$?; fi
  out=$(cat "$OUT")
}
oktable() {
  printf '%s\n' "$out" | grep -q '^branch ' && printf '%s\n' "$out" | grep -q 'own' && printf '%s\n' "$out" | grep -q 'cross' && printf '%s\n' "$out" | grep -q 'planted' && printf '%s\n' "$out" | grep -q 'size'
}

# --- own pass decides; table has one row per candidate
d="$t/own"; mkbase "$d"
newbranch "$d" a
printf '#!/usr/bin/env bash\necho alpha\n' > "$d/bin/tool"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = alpha ]\n' > "$d/tests/a.test.sh"
chmod +x "$d/bin/tool"; commit "$d" a
newbranch "$d" b
printf '#!/usr/bin/env bash\necho beta\n' > "$d/bin/tool"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = gamma ]\n' > "$d/tests/b.test.sh"
chmod +x "$d/bin/tool"; commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "own pass wins and exits 0" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^winner: a because own passes$"'
ok "output is a table with a row per candidate" 'oktable && printf "%s\n" "$out" | grep -q "^a[[:space:]]" && printf "%s\n" "$out" | grep -q "^b[[:space:]]"'
ok "table rows show own results and unknown planted" 'printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "^a[[:space:]]*pass[[:space:]]" && printf "%s\n" "$out" | grep "^b[[:space:]]" | grep -q "^b[[:space:]]*fail[[:space:]]" && printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "unknown"'

# --- both fail own: exit 1, no winner
d="$t/bothfail"; mkbase "$d"
newbranch "$d" a
printf '#!/usr/bin/env bash\nexit 1\n' > "$d/tests/a.test.sh"; commit "$d" a
newbranch "$d" b
printf '#!/usr/bin/env bash\nexit 1\n' > "$d/tests/b.test.sh"; commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "both failing own exits 1 with no winner" '[ $rc -eq 1 ] && ! printf "%s\n" "$out" | grep -q "winner" && printf "%s\n" "$out" | grep -q "both failed own"'

# --- cross tests decide; other branch non-test changes are not copied
d="$t/cross"; mkbase "$d"
newbranch "$d" a
printf '#!/usr/bin/env bash\necho hello world\n' > "$d/bin/tool"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = "hello world" ]\n' > "$d/tests/a.test.sh"
chmod +x "$d/bin/tool"; commit "$d" a
newbranch "$d" b
printf '#!/usr/bin/env bash\necho hello\n' > "$d/bin/tool"
printf '#!/usr/bin/env bash\ncase "$(./bin/tool)" in *hello*) ;; *) exit 1;; esac\n' > "$d/tests/b.test.sh"
chmod +x "$d/bin/tool"; commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "cross pass decides after own passes" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^winner: a because cross passes$"'
ok "cross copies the other branch tests only" 'printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "^a[[:space:]]*pass[[:space:]]*pass[[:space:]]" && printf "%s\n" "$out" | grep "^b[[:space:]]" | grep -q "^b[[:space:]]*pass[[:space:]]*fail[[:space:]]"'

# --- shared test path: the other branch version wins
d="$t/shared"; mkbase "$d"
newbranch "$d" a
printf '#!/usr/bin/env bash\necho A\n' > "$d/bin/tool"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = A ]\n' > "$d/tests/shared.test.sh"
chmod +x "$d/bin/tool"; commit "$d" a
newbranch "$d" b
printf '#!/usr/bin/env bash\necho B\n' > "$d/bin/tool"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = B ]\n' > "$d/tests/shared.test.sh"
chmod +x "$d/bin/tool"; commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "shared test path gives the other branch version the win" '[ $rc -eq 3 ] && printf "%s\n" "$out" | grep -q "^judge needed$" && printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "^a[[:space:]]*pass[[:space:]]*fail[[:space:]]" && printf "%s\n" "$out" | grep "^b[[:space:]]" | grep -q "^b[[:space:]]*pass[[:space:]]*fail[[:space:]]"'

# --- cross keeps this branch own test changes when the other branch did not touch them
d="$t/keep"; mkbase "$d"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = base ]\n' > "$d/tests/shared.test.sh"
commit "$d" base-test
newbranch "$d" a
printf '#!/usr/bin/env bash\necho A\n' > "$d/bin/tool"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = A ]\n' > "$d/tests/shared.test.sh"
chmod +x "$d/bin/tool"; commit "$d" a
newbranch "$d" b
printf '#!/usr/bin/env bash\necho base\n' > "$d/bin/tool"; commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "cross keeps this branch own test edits" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^winner: a because cross passes$"'

# --- cross restores a base test the candidate deleted
d="$t/delbase"; mkbase "$d"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = base ]\n' > "$d/tests/tool.test.sh"
chmod +x "$d/tests/tool.test.sh"; commit "$d" base-test
newbranch "$d" a
printf '#!/usr/bin/env bash\necho broken\n' > "$d/bin/tool"
git -C "$d" rm -q tests/tool.test.sh
commit "$d" a
newbranch "$d" b
printf '#!/usr/bin/env bash\n# B one\n# B two\n# B three\necho base\n' > "$d/bin/tool"
commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "cross restores a base test deleted by the candidate" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "^a[[:space:]]*pass[[:space:]]*fail[[:space:]]" && printf "%s\n" "$out" | grep -q "^winner: b because cross passes$"'

# --- cross restores a base test even when the other branch also deleted it
d="$t/delboth"; mkbase "$d"
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = base ]\n' > "$d/tests/tool.test.sh"
chmod +x "$d/tests/tool.test.sh"; commit "$d" base-test
newbranch "$d" a
printf '#!/usr/bin/env bash\necho broken\n' > "$d/bin/tool"
git -C "$d" rm -q tests/tool.test.sh
commit "$d" a
newbranch "$d" b
git -C "$d" rm -q tests/tool.test.sh
printf '#!/usr/bin/env bash\n# B one\n# B two\necho base\n' > "$d/bin/tool"
commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "cross restores a base test both branches deleted" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "^a[[:space:]]*pass[[:space:]]*fail[[:space:]]" && printf "%s\n" "$out" | grep -q "^winner: b because cross passes$"'

# --- cross restores a test the other branch added and the candidate lacks
d="$t/delother"; mkbase "$d"
newbranch "$d" b
printf '#!/usr/bin/env bash\n[ "$(./bin/tool)" = extra ]\n' > "$d/tests/extra.test.sh"
printf '#!/usr/bin/env bash\necho extra\n' > "$d/bin/tool"
chmod +x "$d/tests/extra.test.sh" "$d/bin/tool"; commit "$d" b
newbranch "$d" a
printf '#!/usr/bin/env bash\necho broken\n' > "$d/bin/tool"; commit "$d" a
run_pick "$d" --base base --check 'bash check.sh' a b
ok "cross restores a test only the other branch has" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "^a[[:space:]]*pass[[:space:]]*fail[[:space:]]" && printf "%s\n" "$out" | grep -q "^winner: b because cross passes$"'

# --- planted share decides; mutate gets --base REF and default --max 10
d="$t/planted"; mkbase "$d"; add_mutate "$d"
newbranch "$d" a
printf '4 planted, 1 survived\n' > "$d/mutants.txt"; commit "$d" a
newbranch "$d" b
printf '4 planted, 4 survived\n' > "$d/mutants.txt"; commit "$d" b
PICK_EXPECT_MAX=10 PICK_STUB_LOG="$t/mut.log"; export PICK_EXPECT_MAX PICK_STUB_LOG
: > "$t/mut.log"
run_pick "$d" --base base --check 'bash check.sh' a b
ok "lower survived share wins after own and cross pass" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^winner: a because lower survived share$"'
ok "planted column shows survived/planted shares" 'printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "1/4" && printf "%s\n" "$out" | grep "^b[[:space:]]" | grep -q "4/4"'
ok "mutate gets --base REF and default --max 10" '[ "$(grep -c -- "--base base --max 10" "$t/mut.log")" = 2 ]'
: > "$t/mut.log"
PICK_EXPECT_MAX=3
run_pick "$d" --base base --check 'bash check.sh' --max 3 a b
ok "--max N is passed to mutate" '[ $rc -eq 0 ] && [ "$(grep -c -- "--base base --max 3" "$t/mut.log")" = 2 ]'
unset PICK_EXPECT_MAX PICK_STUB_LOG

# --- mutate cannot run for one side: unknown for both, size decides
d="$t/unknown"; mkbase "$d"; add_mutate "$d"
newbranch "$d" a
printf '4 planted, 1 survived\n' > "$d/mutants.txt"
printf 'one\ntwo\nthree\nfour\n' > "$d/extra.txt"
commit "$d" a
newbranch "$d" b
printf '1\n' > "$d/mutate-fail"; commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "mutate failure on either side marks planted unknown for both" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "unknown" && printf "%s\n" "$out" | grep "^b[[:space:]]" | grep -q "unknown"'
ok "size decides when planted is skipped" 'printf "%s\n" "$out" | grep -q "^winner: b because fewer changed lines$"'

# --- size excludes tests
d="$t/size"; mkbase "$d"
newbranch "$d" a
printf 'one\ntwo\nthree\n' > "$d/code.txt"; commit "$d" a
newbranch "$d" b
printf '#!/usr/bin/env bash\n# a\n# b\n# c\n# d\n# e\n# f\n# g\n# h\nexit 0\n' > "$d/tests/huge.test.sh"; commit "$d" b
run_pick "$d" --base base --check 'bash check.sh' a b
ok "fewer changed lines wins and test lines are excluded" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^winner: b because fewer changed lines$" && printf "%s\n" "$out" | grep "^b[[:space:]]" | grep -q " 0$"'

# --- all four equal: judge needed
d="$t/equal"; mkbase "$d"
git -C "$d" branch a base; git -C "$d" branch b base
run_pick "$d" --base base --check 'bash check.sh' a b
ok "all four equal prints judge needed and exits 3" '[ $rc -eq 3 ] && printf "%s\n" "$out" | grep -q "^judge needed$" && ! printf "%s\n" "$out" | grep -q "^winner:"'

# --- timeout stops the whole process group and the check fails
d="$t/timeout"; repo "$d"
cat > "$d/check.sh" <<'EOF'
#!/usr/bin/env bash
if [ -f slow.flag ]; then
  echo $$ >> "$PICK_CHILD_PID"
  ( sleep 30 ) & # sleep-ok: fixture text, never run by this suite
  echo $! >> "$PICK_CHILD_PID"
  sleep 30 # sleep-ok: fixture text, never run by this suite
fi
echo base
EOF
chmod +x "$d/check.sh"; commit "$d" base
newbranch "$d" a
printf '1\n' > "$d/slow.flag"; commit "$d" a
newbranch "$d" b
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/tests/b.test.sh"; commit "$d" b
rm -f "$t/child.pids"
DEVKIT_PICK_TIMEOUT=1 PICK_CHILD_PID="$t/child.pids"; export DEVKIT_PICK_TIMEOUT PICK_CHILD_PID
run_pick "$d" --base base --check 'bash check.sh' a b
left=0; n=0
while [ "$n" -lt 20 ]; do
  left=0
  if [ -s "$t/child.pids" ]; then
    while IFS= read -r p; do [ -n "$p" ] && kill -0 "$p" 2>/dev/null && left=1; done < "$t/child.pids"
  fi
  [ "$left" -eq 0 ] && break
  sleep "$poll"; n=$((n+1))
done
ok "a check past the time limit fails and stops its process group" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep "^a[[:space:]]" | grep -q "^a[[:space:]]*fail[[:space:]]" && printf "%s\n" "$out" | grep -q "^winner: b because own passes$" && [ -s "$t/child.pids" ] && [ "$left" -eq 0 ]'
unset DEVKIT_PICK_TIMEOUT PICK_CHILD_PID

# --- clones: temp HOME, clean env, no remote, no hard links, scratch cwd; real checkout untouched
d="$t/iso"; repo "$d"
cat > "$d/bin/tool" <<'EOF'
#!/usr/bin/env bash
echo ok
EOF
cat > "$d/check.sh" <<'EOF'
#!/usr/bin/env bash
set -u
echo NOISY-CHECK-OUTPUT
[ -z "${DEVKIT_LEAK:-}${CLAUDE_LEAK:-}${REX_LEAK:-}${HERDR_LEAK:-}" ] || exit 1
[ "$HOME" != "$PICK_OUTER_HOME" ] || exit 1
[ -d "$HOME" ] && [ -w "$HOME" ] || exit 1
[ -z "$(git config --local --get-regexp '^remote\.' 2>/dev/null)" ] || exit 1
[ -z "$(git for-each-ref refs/remotes 2>/dev/null)" ] || exit 1
[ ! -e .git/objects/info/alternates ] || exit 1
[ -z "$(find .git/objects -type f -links +1 2>/dev/null)" ] || exit 1
[ "$(pwd -P)" != "$PICK_REAL_ROOT" ] || exit 1
EOF
chmod +x "$d/bin/tool" "$d/check.sh"; commit "$d" base
git -C "$d" branch a base; git -C "$d" branch b base
before_status=$(git -C "$d" status --porcelain)
before_refs=$(git -C "$d" for-each-ref)
before_files=$(cksum "$d/.git/index" "$d/bin/tool" "$d/check.sh")
DEVKIT_LEAK=1 CLAUDE_LEAK=1 REX_LEAK=1 HERDR_LEAK=1
PICK_OUTER_HOME="$HOME" PICK_REAL_ROOT="$(cd "$d" && pwd -P)"
export DEVKIT_LEAK CLAUDE_LEAK REX_LEAK HERDR_LEAK PICK_OUTER_HOME PICK_REAL_ROOT
run_pick "$d" --base base --check 'bash check.sh' a b
unset DEVKIT_LEAK CLAUDE_LEAK REX_LEAK HERDR_LEAK PICK_OUTER_HOME PICK_REAL_ROOT
after_status=$(git -C "$d" status --porcelain)
after_refs=$(git -C "$d" for-each-ref)
after_files=$(cksum "$d/.git/index" "$d/bin/tool" "$d/check.sh")
ok "clones have temp HOME, clean env, no remote and no hard links" '[ $rc -eq 3 ] && printf "%s\n" "$out" | grep -q "^judge needed$" && ! printf "%s\n" "$out" | grep -q "FAIL"'
ok "check output stays out of pick output and the real checkout is untouched" '! printf "%s\n" "$out" | grep -q "NOISY-CHECK-OUTPUT" && [ "$before_status" = "$after_status" ] && [ "$before_refs" = "$after_refs" ] && [ "$before_files" = "$after_files" ] && [ -z "$(ls -A "$HOME")" ]'

# --- could not run: exit 2
d="$t/err"; mkbase "$d"; git -C "$d" branch a base
run_pick "$d" --base base --check 'bash check.sh' a nosuch
ok "unknown branch exits 2" '[ $rc -eq 2 ] && printf "%s\n" "$out" | grep -q "^pick:"'
run_pick "$d" --base base --check 'bash check.sh' a
ok "bad usage exits 2" '[ $rc -eq 2 ]'
mkdir -p "$t/nogit"
run_pick "$t/nogit" --base base --check true a b
ok "not a git repo exits 2" '[ $rc -eq 2 ]'

# --- a project without its own bin/mutate still gets planted bugs, from the tool beside pick
d="$t/foreign"; mkbase "$d"
for b in a b; do
  newbranch "$d" $b
  printf '#!/usr/bin/env bash\nif [ "$1" -lt 5 ]; then echo small; else echo big; fi\n' > "$d/bin/tool"
  if [ $b = a ]; then printf '#!/usr/bin/env bash\n# bin/tool\n[ "$(./bin/tool 1)" = small ] && [ "$(./bin/tool 5)" = big ]\n' > "$d/tests/$b.test.sh"
  else printf '#!/usr/bin/env bash\n# bin/tool\n./bin/tool 1 >/dev/null\n' > "$d/tests/$b.test.sh"; fi
  chmod +x "$d/bin/tool"; commit "$d" $b
done
run_pick "$d" --base base --check 'bash check.sh' a b
ok "real planted bugs pick the branch whose tests notice" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -q "^winner: a because lower survived share$"'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
