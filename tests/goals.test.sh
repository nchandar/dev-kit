#!/usr/bin/env bash
# Fixture tests for bin/check-doc goals and goals-template, plus the repo GOALS.md.
# Usage: tests/goals.test.sh
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
doc="$here/bin/check-doc"
pass=0; fail=0
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export HOME="$t/home"
export XDG_CONFIG_HOME="$HOME/.config"
export GIT_CONFIG_NOSYSTEM=1
unset GIT_CONFIG_GLOBAL || true
mkdir -p "$HOME"

out=""; rc=0
run() { out=$("$doc" "$@" 2>&1); rc=$?; }
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
expect() { # name want args...
  local name=$1 want=$2; shift 2
  run "$@"
  if [ "$rc" -eq "$want" ]; then pass=$((pass+1)); echo "ok   $name";
  else fail=$((fail+1)); echo "FAIL $name (rc=$rc want=$want)"; printf '%s\n' "$out" | sed 's/^/     /'; fi
}
expect_msg() { # name want needle args...
  local name=$1 want=$2 needle=$3; shift 3
  run "$@"
  if [ "$rc" -eq "$want" ] && printf '%s\n' "$out" | grep -qF "$needle"; then
    pass=$((pass+1)); echo "ok   $name"
  else
    fail=$((fail+1)); echo "FAIL $name (rc=$rc want=$want needle=$needle)"; printf '%s\n' "$out" | sed 's/^/     /'; fi
}

# --- usage and unreadable files
expect "no args exits 2" 2
ok "usage names goals and goals-template" 'printf "%s\n" "$out" | grep -q "goals" && printf "%s\n" "$out" | grep -q "goals-template"'
expect "goals without file exits 2" 2 goals
expect "goals with extra arg exits 2" 2 goals "$t/x" extra
expect "goals-template with extra arg exits 2" 2 goals-template extra
expect_msg "missing goals file exits 2" 2 "cannot read" goals "$t/nope.md"
mkdir -p "$t/adir"
expect_msg "goals directory exits 2" 2 "cannot read" goals "$t/adir"

# --- goals shape
cat > "$t/good.md" <<'EOF'
# Goals

## Priorities
1. Correctness (measure: tests pass)
2. Speed
   measure: wall time drops

## Not goals
- windows
EOF
expect "valid goals passes" 0 goals "$t/good.md"

mk_padded() { # file total-lines
  {
    printf '# Goals\n\n## Priorities\n1. Correctness (measure: tests pass)\n2. Speed\n   measure: wall time drops\n\n## Not goals\n- windows\n'
    awk -v n="$2" 'BEGIN { for (i = 9; i < n; i++) print "" }'
  } > "$1"
}
mk_padded "$t/g40.md" 40
mk_padded "$t/g41.md" 41
expect "goals at 40 lines passes" 0 goals "$t/g40.md"
expect_msg "goals over 40 lines fails" 1 "40" goals "$t/g41.md"

printf '%s\n' '# G' '## Priorities' '1. a (measure: x)' '2. b (measure: y)' '## Not goals' '- no' > "$t/case.md"
expect "two priorities with measures pass" 0 goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a (measure: x)' '2. b (measure: y)' '3. c (measure: z)' '4. d (measure: w)' '5. e (measure: v)' '6. f (measure: u)' '## Not goals' '- no' > "$t/case.md"
expect "six priorities pass" 0 goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a (measure: x)' '## Not goals' '- no' > "$t/case.md"
expect_msg "one priority fails" 1 "2 to 6" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a (measure: x)' '2. b (measure: y)' '3. c (measure: z)' '4. d (measure: w)' '5. e (measure: v)' '6. f (measure: u)' '7. g (measure: t)' '## Not goals' '- no' > "$t/case.md"
expect_msg "seven priorities fail" 1 "2 to 6" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '- a (measure: x)' '- b (measure: y)' '## Not goals' '- no' > "$t/case.md"
expect_msg "bullets under Priorities do not count as numbered items" 1 "2 to 6" goals "$t/case.md"

printf '%s\n' '# G' '## Not goals' '- no' > "$t/case.md"
expect_msg "missing Priorities section fails" 1 "Priorities" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a (measure: x)' '2. b (measure: y)' > "$t/case.md"
expect_msg "missing Not goals section fails" 1 "Not goals" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a' '2. b (measure: y)' '## Not goals' '- no' > "$t/case.md"
expect_msg "priority without measure fails" 1 "measure" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a (measure:)' '2. b (measure: y)' '## Not goals' '- no' > "$t/case.md"
expect_msg "measure with no text fails" 1 "measure" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a' '   measure: ' '2. b (measure: y)' '## Not goals' '- no' > "$t/case.md"
expect_msg "indented measure with no text fails" 1 "measure" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a' 'measure: x' '2. b (measure: y)' '## Not goals' '- no' > "$t/case.md"
expect_msg "unindented measure line below a priority fails" 1 "measure" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a (measure: x)' '2. b (measure: y)' '## Not goals' 'nothing here' > "$t/case.md"
expect_msg "Not goals without a bullet fails" 1 "bullet" goals "$t/case.md"

printf '%s\n' '# G' '## Priorities' '1. a (measure: x)' '2. b (measure: y)' '## Not goals' '* no' > "$t/case.md"
expect "star bullet under Not goals passes" 0 goals "$t/case.md"

{ printf '# G\n## Priorities\n1. only one\n'; awk 'BEGIN { for (i = 1; i <= 40; i++) print "" }'; } > "$t/multi.md"
run goals "$t/multi.md"
n=$(printf '%s\n' "$out" | grep -c '^FAIL goals:')
total=$(printf '%s\n' "$out" | grep -c .)
ok "every problem is one line naming the fix" '[ "$rc" -eq 1 ] && [ "$n" -eq 4 ] && [ "$n" -eq "$total" ]'

# --- goals-template
out=$("$doc" goals-template 2>"$t/err"); rc=$?
ok "goals-template exits 0 and prints a file" '[ "$rc" -eq 0 ] && [ -n "$out" ]'
printf '%s\n' "$out" > "$t/template.md"
expect "goals-template output passes the goals check" 0 goals "$t/template.md"

# --- repo GOALS.md
expect "repo GOALS.md passes the goals check" 0 goals "$here/GOALS.md"
lo=$(grep -in 'correctness' "$here/GOALS.md" | head -1 | cut -d: -f1)
lt=$(grep -in 'claude tokens' "$here/GOALS.md" | head -1 | cut -d: -f1)
ls=$(grep -in 'speed' "$here/GOALS.md" | head -1 | cut -d: -f1)
lf=$(grep -in 'features' "$here/GOALS.md" | head -1 | cut -d: -f1)
ok "repo GOALS.md lists the four priorities in order" '[ -n "$lo" ] && [ -n "$lt" ] && [ -n "$ls" ] && [ -n "$lf" ] && [ "$lo" -lt "$lt" ] && [ "$lt" -lt "$ls" ] && [ "$ls" -lt "$lf" ]'
ng_bad=0
for term in 'Windows' 'committing straight to main' 'new dependencies'; do
  grep -qiF "$term" "$here/GOALS.md" || ng_bad=1
done
ok "repo GOALS.md names the three not goals" '[ "$ng_bad" -eq 0 ]'
ms_bad=0
for term in 'failing test first' 'tokens per merged slice' 'docs/speed-baseline.md' 'slices merged'; do
  grep -qiF "$term" "$here/GOALS.md" || ms_bad=1
done
ok "repo GOALS.md states the four measures" '[ "$ms_bad" -eq 0 ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
