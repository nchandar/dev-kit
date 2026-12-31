#!/usr/bin/env bash
# Tests for bin/feature (per-project feature switches). Usage: tests/feature.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_TASK DEVKIT_DIR CLAUDE_CODE_SESSION_ID DEVKIT_LEDGER_MIRROR 2>/dev/null || true
here=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
sysbin() { # tool: system dirs first so host wrappers on PATH cannot leak in
  local d p
  for d in /bin /usr/bin /usr/sbin /sbin; do
    if [ -x "$d/$1" ]; then printf '%s\n' "$d/$1"; return 0; fi
  done
  p=$(command -v "$1") || return 1
  printf '%s\n' "$p"
}
RM=$(sysbin rm)
t=$(mktemp -d); trap '"$RM" -rf "$t"' EXIT
export HOME="$t/home"; mkdir -p "$HOME"
tab=$(printf '\t')

newrepo() { # scratch git repo with copies of feature and ledger; prints its path
  local r
  r=$(mktemp -d "$t/repo.XXXXXX") || exit 1
  mkdir -p "$r/bin"
  cp "$here/bin/feature" "$r/bin/feature"
  cp "$here/bin/ledger" "$r/bin/ledger"
  chmod +x "$r/bin/feature" "$r/bin/ledger"
  git -C "$r" init -q
  printf '%s\n' "$r"
}
runf() { # dir args...: run in dir, capture rc, out, err
  local r=$1; shift
  ( cd "$r" && "$@" ) >"$t/out" 2>"$t/err"
  rc=$?
  out=$(cat "$t/out"); err=$(cat "$t/err")
}

# --- defaults: missing state file means every feature is off
r=$(newrepo); f="$r/bin/feature"
runf "$r" "$f" list
ok "list prints one line per known feature, all off" '[ $rc -eq 0 ] && [ "$(printf "%s\n" "$out" | wc -l | tr -d " ")" = 3 ] && echo "$out" | grep -Eq "^always-on[[:space:]]+off[[:space:]]" && echo "$out" | grep -Eq "^speed-gate[[:space:]]+off[[:space:]]" && echo "$out" | grep -Eq "^lean[[:space:]]+off[[:space:]]"'
ok "list shows a description for each feature" 'echo "$out" | grep -q "GOALS.md" && echo "$out" | grep -q "speed gate" && echo "$out" | grep -q "Lean"'
runf "$r" "$f" is always-on
ok "is always-on is 1 by default" '[ $rc -eq 1 ]'
runf "$r" "$f" is speed-gate
ok "is speed-gate is 1 by default" '[ $rc -eq 1 ]'
runf "$r" "$f" is lean
ok "is lean is 1 by default" '[ $rc -eq 1 ]'
runf "$r" "$f" asked
ok "asked is 1 before mark-asked" '[ $rc -eq 1 ]'
runf "$r" "$f" is bogus
ok "unknown name exits 2 and lists the known names" '[ $rc -eq 2 ] && echo "$err" | grep -q always-on && echo "$err" | grep -q speed-gate && echo "$err" | grep -q lean'
runf "$r" "$f" on bogus
ok "on with unknown name exits 2" '[ $rc -eq 2 ] && echo "$err" | grep -q always-on'

# --- on, off, shared state at the ledger base, atomic write
r=$(newrepo); f="$r/bin/feature"
runf "$r" "$f" on speed-gate
ok "on speed-gate succeeds" '[ $rc -eq 0 ]'
runf "$r" "$f" is speed-gate
ok "is speed-gate is 0 after on" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "on speed-gate leaves always-on off" '[ $rc -eq 1 ]'
runf "$r" "$f" list
ok "list shows speed-gate on" 'echo "$out" | grep -Eq "^speed-gate[[:space:]]+on[[:space:]]"'
base=$(cd "$r" && "$r/bin/ledger" base)
ok "state file is features under ledger base" '[ -f "$base/features" ]'
ok "state write leaves no temp file" '! ls "$base"/features.tmp.* >/dev/null 2>&1'
runf "$r" "$f" off speed-gate
ok "off speed-gate succeeds" '[ $rc -eq 0 ]'
runf "$r" "$f" is speed-gate
ok "is speed-gate is 1 after off" '[ $rc -eq 1 ]'
runf "$r" "$f" list
ok "list shows speed-gate off again" 'echo "$out" | grep -Eq "^speed-gate[[:space:]]+off[[:space:]]"'

# --- all worktrees of a repo share the state file
r=$(newrepo)
git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
wt="$t/wt-shared"
git -C "$r" worktree add -q --detach "$wt"
runf "$wt" "$r/bin/feature" on speed-gate
ok "on from a worktree succeeds" '[ $rc -eq 0 ]'
runf "$r" "$r/bin/feature" is speed-gate
ok "main checkout sees the feature turned on in a worktree" '[ $rc -eq 0 ]'
ok "worktree did not get its own features file" '[ ! -e "$wt/.devkit/features" ]'

# --- malformed lines warn and never turn a feature on
r=$(newrepo); f="$r/bin/feature"; mkdir -p "$r/.devkit"
printf 'speed-gate on extra\nlean maybe\nalways-on on limit 0\nbogus row\n' > "$r/.devkit/features"
runf "$r" "$f" is speed-gate
ok "malformed lines leave speed-gate off with a warning" '[ $rc -eq 1 ] && echo "$err" | grep -qi malformed'
runf "$r" "$f" is always-on
ok "malformed always-on limit leaves it off with a warning" '[ $rc -eq 1 ] && echo "$err" | grep -qi malformed'
printf 'speed-gate on\nlean bogus\n' > "$r/.devkit/features"
runf "$r" "$f" is speed-gate
ok "a valid line still applies beside a malformed one" '[ $rc -eq 0 ] && echo "$err" | grep -qi malformed'
runf "$r" "$f" is lean
ok "the malformed lean line does not turn lean on" '[ $rc -eq 1 ]'

# --- CRLF state lines parse and survive the next write
r=$(newrepo); f="$r/bin/feature"; mkdir -p "$r/.devkit"
printf 'speed-gate on\r\n' > "$r/.devkit/features"
runf "$r" "$f" is speed-gate
ok "CRLF speed-gate line reads as on with no warning" '[ $rc -eq 0 ] && ! echo "$err" | grep -qi malformed'
runf "$r" "$f" off lean
runf "$r" "$f" is speed-gate
ok "next write keeps CRLF speed-gate state" '[ $rc -eq 0 ] && grep -qx "speed-gate on" "$r/.devkit/features"'
runf "$r" "$f" is lean
ok "a default line still reads correctly after CRLF state" '[ $rc -eq 1 ]'
printf 'asked yes\r\nalways-on on limit 25\r\nlean on\r\n' > "$r/.devkit/features"
runf "$r" "$f" list
ok "CRLF asked, always-on limit and lean lines all apply" '[ $rc -eq 0 ] && [ -z "$err" ] && echo "$out" | grep -Eq "^always-on[[:space:]]+on.*25" && echo "$out" | grep -Eq "^lean[[:space:]]+on[[:space:]]"'
runf "$r" "$f" asked
ok "CRLF asked yes applies" '[ $rc -eq 0 ]'
printf 'speed-gate on\r\r\n' > "$r/.devkit/features"
runf "$r" "$f" is speed-gate
ok "only one trailing CR is stripped; a second CR stays malformed" '[ $rc -eq 1 ] && echo "$err" | grep -qi malformed'

# --- always-on needs GOALS.md at the repo root, bin/mutate beside the script, and a valid limit
r=$(newrepo); f="$r/bin/feature"
runf "$r" "$f" on always-on --limit 10
ok "always-on refused without GOALS.md and bin/mutate, naming both" '[ $rc -eq 1 ] && echo "$err" | grep -q GOALS.md && echo "$err" | grep -q "bin/mutate"'
runf "$r" "$f" is always-on
ok "refused always-on stays off" '[ $rc -eq 1 ]'
touch "$r/GOALS.md"; printf '#!/bin/sh\n' > "$r/bin/mutate"; chmod +x "$r/bin/mutate"
runf "$r" "$f" on always-on
ok "always-on without a limit is refused, naming the limit" '[ $rc -eq 1 ] && echo "$err" | grep -q -- "--limit"'
for bad in 0 501 abc 3.5; do
  runf "$r" "$f" on always-on --limit "$bad"
  ok "always-on refuses limit $bad" '[ $rc -eq 1 ] && echo "$err" | grep -q -- "--limit"'
done
runf "$r" "$f" on always-on --limit
ok "always-on with --limit missing its value is refused without hanging" '[ $rc -eq 1 ] && echo "$err" | grep -q -- "--limit"'
runf "$r" "$f" is always-on
ok "invalid limit attempts leave always-on off" '[ $rc -eq 1 ]'
runf "$r" "$f" on always-on --limit 25
ok "always-on on with goals, mutate and a valid limit" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "is always-on is 0 after on" '[ $rc -eq 0 ]'
runf "$r" "$f" list
ok "list shows always-on on with its limit" 'echo "$out" | grep -Eq "^always-on[[:space:]]+on.*25" && echo "$out" | grep -Eq "^speed-gate[[:space:]]+off[[:space:]]"'
runf "$r" "$f" off always-on
ok "off always-on succeeds" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "is always-on is 1 after off" '[ $rc -eq 1 ]'
runf "$r" "$f" on always-on --limit 500
ok "limit 500 is accepted" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "always-on is on at limit 500" '[ $rc -eq 0 ]'
mkdir -p "$r/sub"
runf "$r/sub" "$f" is always-on
ok "GOALS.md is found from a subdirectory" '[ $rc -eq 0 ]'

# --- lean needs lean on PATH; never install anything
r=$(newrepo); f="$r/bin/feature"
sys="$t/sys"; mkdir -p "$sys"
for n in bash basename cat dirname env git mkdir mv rm; do p=$(sysbin "$n") && ln -s "$p" "$sys/$n"; done
runf "$r" env PATH="$sys" "$f" on lean
ok "lean refused when not on PATH, naming the user approval needed" '[ $rc -eq 1 ] && echo "$err" | grep -qi "approval"'
runf "$r" env PATH="$sys" "$f" is lean
ok "refused lean stays off" '[ $rc -eq 1 ]'
ok "nothing was installed into scratch HOME" '[ -z "$(ls -A "$HOME")" ]'
lb="$t/leanbin"; mkdir -p "$lb"; printf '#!/bin/sh\n' > "$lb/lean"; chmod +x "$lb/lean"
runf "$r" env PATH="$lb:$sys" "$f" on lean
ok "lean on when lean is on PATH" '[ $rc -eq 0 ]'
runf "$r" env PATH="$lb:$sys" "$f" is lean
ok "is lean is 0 after on" '[ $rc -eq 0 ]'

# --- asked / mark-asked persist beside feature state
r=$(newrepo); f="$r/bin/feature"
runf "$r" "$f" asked
ok "asked is 1 before mark-asked" '[ $rc -eq 1 ]'
runf "$r" "$f" mark-asked
ok "mark-asked succeeds" '[ $rc -eq 0 ]'
runf "$r" "$f" asked
ok "asked is 0 after mark-asked" '[ $rc -eq 0 ]'
runf "$r" "$f" on speed-gate
runf "$r" "$f" asked
ok "asked stays 0 after turning a feature on" '[ $rc -eq 0 ]'
runf "$r" "$f" mark-asked
runf "$r" "$f" is speed-gate
ok "mark-asked does not turn features on or off" '[ $rc -eq 0 ]'

# --- on and off write one ledger row when a task is set, and work without a task
r=$(newrepo); f="$r/bin/feature"
T=$(cd "$r" && "$r/bin/ledger" start feat-test)
L="$r/.devkit/tasks/$T/ledger.tsv"
runf "$r" env DEVKIT_TASK="$T" "$f" on speed-gate
ok "on writes one feature ledger row with a task set" '[ $rc -eq 0 ] && [ "$(grep -c "${tab}feature${tab}" "$L")" = 1 ]'
runf "$r" env DEVKIT_TASK="$T" "$f" off speed-gate
ok "off writes a second feature ledger row" '[ $rc -eq 0 ] && [ "$(grep -c "${tab}feature${tab}" "$L")" = 2 ]'
runf "$r" env DEVKIT_TASK="$T" "$f" mark-asked
ok "mark-asked writes no feature row" '[ $rc -eq 0 ] && [ "$(grep -c "${tab}feature${tab}" "$L")" = 2 ]'
r2=$(newrepo); f2="$r2/bin/feature"
runf "$r2" "$f2" on speed-gate
ok "on works with no task set" '[ $rc -eq 0 ]'
runf "$r2" "$f2" off speed-gate
ok "off works with no task set" '[ $rc -eq 0 ]'
ok "no task directory was created without a task" '[ ! -d "$r2/.devkit/tasks" ]'

# --- the asked line: trailing junk is malformed, a blank line is silent
r3=$(newrepo); f3="$r3/bin/feature"; mkdir -p "$r3/.devkit"
printf 'asked yes junk\n' > "$r3/.devkit/features"
runf "$r3" "$f3" asked
ok "asked with trailing junk is malformed and stays not asked" '[ $rc -eq 1 ] && echo "$err" | grep -qi malformed'
printf '\nasked yes\n' > "$r3/.devkit/features"
runf "$r3" "$f3" asked
ok "a blank line gives no warning" '[ $rc -eq 0 ] && [ -z "$err" ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
