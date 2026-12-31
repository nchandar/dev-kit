#!/usr/bin/env bash
# Tests for bin/land in isolated scratch repos with tiny fake checks. Usage: tests/land.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_TASK CLAUDE_CODE_SESSION_ID GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
unset GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG_COUNT GIT_CONFIG_GLOBAL
for i in 0 1 2 3 4 5 6 7 8 9; do unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"; done
here=$(cd "$(dirname "$0")/.." && pwd); land="$here/bin/land"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
root=$(mktemp -d) || exit 2
export HOME="$root/home" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
mkdir -p "$HOME"
bgp=; bgp2=
cleanup() {
  [ -z "${bgp:-}" ] || kill -KILL "$bgp" 2>/dev/null
  [ -z "${bgp2:-}" ] || kill -KILL "$bgp2" 2>/dev/null
  : > "$root/release"
  rm -rf "$root"
}
trap cleanup EXIT

newrepo() { # [target-branch]: fresh scratch repo with base commit; sets repo, base, mainbr
  mainbr=${1:-topic}
  repo=$(mktemp -d "$root/r.XXXXXX") || exit 2
  cd "$repo" || exit 2
  git init -q -b "$mainbr" .
  git config user.name t
  git config user.email t@t
  printf 'base\n' > file.txt
  git add file.txt
  git commit -qm base
  base=$(git rev-parse HEAD)
}
newbr() { # name file content [start]
  local name=$1 file=$2 content=$3 start=${4:-$base}
  git checkout -q -b "$name" "$start"
  printf '%s\n' "$content" > "$file"
  git add "$file"
  git commit -qm "$name"
  git checkout -q "$mainbr"
}
mkcheck() { # path body
  printf '#!/bin/sh\n%s\n' "$2" > "$1"
  chmod +x "$1"
}
runl() {
  out=$("$land" "$@" 2>"$root/err"); rc=$?
  err=$(cat "$root/err")
}
mkcheck "$root/ok.sh" 'echo check-ok'

# --- all good: --no-ff merges, target and worktree moved, branches kept, no push
newrepo
git init -q --bare "$root/remote.git"
git remote add origin "$root/remote.git"
git push -q -u origin topic
oldremote=$(git -C "$root/remote.git" rev-parse refs/heads/topic)
newbr a a.txt one
newbr b b.txt two
newbr c c.txt three
runl --check "$root/ok.sh" a b c
ok "all good: exit 0" '[ "$rc" -eq 0 ]'
ok "all good: landed line per branch in order" '[ "$(printf "%s\n" "$out" | sed -n 1p)" = "a: landed" ] && [ "$(printf "%s\n" "$out" | sed -n 2p)" = "b: landed" ] && [ "$(printf "%s\n" "$out" | sed -n 3p)" = "c: landed" ]'
ok "all good: target moved and worktree updated" '[ "$(git rev-parse topic)" != "$base" ] && [ -f a.txt ] && [ -f b.txt ] && [ -f c.txt ]'
ok "all good: target worktree is clean" '[ -z "$(git status --porcelain)" ]'
ok "all good: merge commits use --no-ff and merge: messages" '[ "$(git log --first-parent --format=%s "$base..topic" | tr "\n" ",")" = "merge: c,merge: b,merge: a," ] && [ "$(git rev-list --parents -n 1 HEAD | wc -w | tr -d " ")" = 3 ]'
ok "all good: branches are kept" 'git show-ref --verify --quiet refs/heads/a && git show-ref --verify --quiet refs/heads/b && git show-ref --verify --quiet refs/heads/c'
ok "all good: nothing was pushed" '[ "$(git -C "$root/remote.git" rev-parse refs/heads/topic)" = "$oldremote" ]'

# --- default check is tests/run-all.sh, and --batch groups checks
newrepo
mkdir -p tests
printf '#!/bin/sh\necho default-ok\n' > tests/run-all.sh
chmod +x tests/run-all.sh
git add tests/run-all.sh
git commit -qm checks
base=$(git rev-parse HEAD)
newbr d d.txt d
runl d
ok "default check: lands with tests/run-all.sh" '[ "$rc" -eq 0 ] && printf "%s" "$out" | grep -q "^d: landed$" && [ -f d.txt ]'

newrepo
newbr e1 e1.txt 1
newbr e2 e2.txt 2
newbr e3 e3.txt 3
newbr e4 e4.txt 4
mkcheck "$root/count.sh" 'echo x >> "$LAND_COUNT"
echo checked'
export LAND_COUNT="$root/count"
: > "$LAND_COUNT"
runl --check "$root/count.sh" --batch 2 e1 e2 e3 e4
ok "batch 2: four good branches run the check twice" '[ "$rc" -eq 0 ] && [ "$(wc -l < "$LAND_COUNT" | tr -d " ")" = 2 ] && [ -f e4.txt ]'

# --- one bad in three: split, good branches still land, bad reports its log
newrepo
newbr g1 g1.txt 1
newbr bad bad.txt bad
newbr g2 g2.txt 2
mkcheck "$root/badchk.sh" 'echo check
[ ! -e bad.txt ]'
runl --check "$root/badchk.sh" g1 bad g2
ok "bad in three: exit 1 and expected lines" '[ "$rc" -eq 1 ] && [ "$(printf "%s\n" "$out" | sed -n 1p)" = "g1: landed" ] && printf "%s\n" "$out" | sed -n 2p | grep -q "^bad: bounced (check failed, log " && [ "$(printf "%s\n" "$out" | sed -n 3p)" = "g2: landed" ]'
log=$(printf '%s\n' "$out" | sed -n 's/^bad: bounced (check failed, log \(.*\))$/\1/p')
ok "bad in three: log path exists and holds check output" '[ -n "$log" ] && [ -s "$log" ] && grep -q "^check$" "$log"'
ok "bad in three: good branches landed, bad did not" 'git merge-base --is-ancestor refs/heads/g1 topic && git merge-base --is-ancestor refs/heads/g2 topic && ! git merge-base --is-ancestor refs/heads/bad topic && [ ! -e bad.txt ]'
ok "bad in three: branch bad is kept" 'git show-ref --verify --quiet refs/heads/bad'

# --- conflict bounces only the conflicting branch
newrepo
newbr ca file.txt from-a
newbr cb file.txt from-b
newbr cc c.txt from-c
runl --check "$root/ok.sh" ca cb cc
ok "conflict: exit 1 and expected lines" '[ "$rc" -eq 1 ] && [ "$(printf "%s\n" "$out" | sed -n 1p)" = "ca: landed" ] && [ "$(printf "%s\n" "$out" | sed -n 2p)" = "cb: bounced (conflict)" ] && [ "$(printf "%s\n" "$out" | sed -n 3p)" = "cc: landed" ]'
ok "conflict: target has ca and cc, not cb" '[ "$(cat file.txt)" = from-a ] && [ -f c.txt ] && git merge-base --is-ancestor refs/heads/ca topic && git merge-base --is-ancestor refs/heads/cc topic && ! git merge-base --is-ancestor refs/heads/cb topic'
ok "conflict: cb kept, no merge commit for cb" 'git show-ref --verify --quiet refs/heads/cb && ! git log --format=%s "$base..topic" | grep -qx "merge: cb"'

# --- two branches fine alone but broken together: first lands, second bounces
newrepo
newbr x x.txt x
newbr y y.txt y
mkcheck "$root/both.sh" 'echo check
[ ! -f x.txt ] || [ ! -f y.txt ]'
runl --check "$root/both.sh" x y
ok "broken together: x landed, y bounced with log" '[ "$rc" -eq 1 ] && printf "%s" "$out" | grep -q "^x: landed$" && printf "%s\n" "$out" | grep "^y: bounced (check failed, log "'
log=$(printf '%s\n' "$out" | sed -n 's/^y: bounced (check failed, log \(.*\))$/\1/p')
ok "broken together: y log exists and target passes check" '[ -n "$log" ] && [ -s "$log" ] && git merge-base --is-ancestor refs/heads/x topic && ! git merge-base --is-ancestor refs/heads/y topic && [ -f x.txt ] && [ ! -e y.txt ] && ( "$root/both.sh" >/dev/null )'

# --- fail closed: empty output, missing check, crash, killed by signal
newrepo
newbr e e.txt e
mkcheck "$root/empty.sh" ':'
runl --check "$root/empty.sh" e
log=$(printf '%s\n' "$out" | sed -n 's/^e: bounced (check failed, log \(.*\))$/\1/p')
ok "empty output: bounces with empty log, target unchanged" '[ "$rc" -eq 1 ] && printf "%s" "$out" | grep -q "^e: bounced (check failed, log " && [ -n "$log" ] && [ -f "$log" ] && [ ! -s "$log" ] && [ "$(git rev-parse topic)" = "$base" ]'
runl --check "$root/no-such-check" e
ok "missing check: bounces, target unchanged" '[ "$rc" -eq 1 ] && printf "%s" "$out" | grep -q "^e: bounced (check failed, log " && [ "$(git rev-parse topic)" = "$base" ]'
mkcheck "$root/crash.sh" 'echo boom
exit 3'
runl --check "$root/crash.sh" e
ok "crashing check: bounces, target unchanged" '[ "$rc" -eq 1 ] && printf "%s" "$out" | grep -q "^e: bounced (check failed, log " && [ "$(git rev-parse topic)" = "$base" ]'
mkcheck "$root/killed.sh" 'echo dying
kill -9 $$'
runl --check "$root/killed.sh" e
ok "killed check: bounces, target unchanged" '[ "$rc" -eq 1 ] && printf "%s" "$out" | grep -q "^e: bounced (check failed, log " && [ "$(git rev-parse topic)" = "$base" ] && [ ! -e e.txt ]'

# --- check that dirties the tested tree cannot land
newrepo
newbr mu mu.txt mu
mkcheck "$root/dirtytree.sh" 'echo check-ok
echo extra >> file.txt'
runl --check "$root/dirtytree.sh" mu
ok "check dirties tree: bounces, target unchanged" '[ "$rc" -eq 1 ] && printf "%s" "$out" | grep -q "^mu: bounced (check failed, log " && [ "$(git rev-parse topic)" = "$base" ] && [ ! -e mu.txt ] && [ "$(cat file.txt)" = base ]'

# --- refusals: main, master, missing branch, dirty tree, bad batch
newrepo main
newbr m m.txt m
runl --check "$root/ok.sh" m
ok "refuse main: exit 2, target unchanged" '[ "$rc" -eq 2 ] && [ "$(git rev-parse main)" = "$base" ] && printf "%s" "$err" | grep -qi main'
newrepo master
newbr m m.txt m
runl --check "$root/ok.sh" m
ok "refuse master: exit 2, target unchanged" '[ "$rc" -eq 2 ] && [ "$(git rev-parse master)" = "$base" ] && printf "%s" "$err" | grep -qi master'
newrepo
newbr d d.txt d
runl --check "$root/ok.sh" no-such-branch
ok "refuse missing branch: exit 2, target unchanged" '[ "$rc" -eq 2 ] && [ "$(git rev-parse topic)" = "$base" ] && printf "%s" "$err" | grep -qi "branch"'
runl --batch 0 --check "$root/ok.sh" d
ok "refuse bad batch size: exit 2" '[ "$rc" -eq 2 ]'
runl --check "$root/ok.sh"
ok "refuse no branches: exit 2" '[ "$rc" -eq 2 ]'
printf 'dirty\n' >> file.txt
runl --check "$root/ok.sh" d
ok "dirty tracked tree: exit 2, no lock" '[ "$rc" -eq 2 ] && [ "$(git rev-parse topic)" = "$base" ] && printf "%s" "$err" | grep -qi dirty && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ]'
git checkout -q -- file.txt
: > untracked.txt
runl --check "$root/ok.sh" d
ok "dirty untracked tree: exit 2" '[ "$rc" -eq 2 ] && printf "%s" "$err" | grep -qi dirty && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ]'
rm -f untracked.txt

# --- target moving during the check lands nothing
newrepo
newbr mv mv.txt moved
ext=$(git commit-tree "$(git rev-parse 'topic^{tree}')" -p "$(git rev-parse topic)" -m external)
mkcheck "$root/move.sh" 'echo check-ok
git update-ref refs/heads/topic "$LAND_EXT"'
export LAND_EXT="$ext"
runl --check "$root/move.sh" mv
ok "target moved: exit 2 and external tip kept" '[ "$rc" -eq 2 ] && [ "$(git rev-parse topic)" = "$ext" ] && ! git merge-base --is-ancestor refs/heads/mv topic'
ok "target moved: message names moved target" 'printf "%s" "$err" | grep -qi moved'
ok "target moved: lock and throwaway worktree removed" '[ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ]'

# --- edit during check: target worktree no longer clean stops with exit 2, keeps edit, lands nothing
newrepo
newbr ed ed.txt edited
mkcheck "$root/late.sh" 'echo check-ok
: > "$LAND_MARK"
n=0
while [ ! -f "$LAND_RELEASE" ] && [ "$n" -lt 400 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll for the test release file
echo done'
export LAND_MARK="$root/late-mark" LAND_RELEASE="$root/late-release"
rm -f "$LAND_MARK" "$LAND_RELEASE"
"$land" --check "$root/late.sh" ed >"$root/late.out" 2>"$root/late.err" & bgp=$!
n=0; while [ ! -e "$LAND_MARK" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll until the fake check starts
printf 'user edit\n' >> file.txt
: > "$LAND_RELEASE"
wait "$bgp"; lrc=$?; bgp=
ok "late dirty worktree: exit 2, nothing landed, edit kept" '[ "$lrc" -eq 2 ] && [ "$(git rev-parse topic)" = "$base" ] && [ ! -e ed.txt ] && [ "$(sed -n 1p file.txt)" = base ] && [ "$(sed -n 2p file.txt)" = "user edit" ]'
ok "late dirty worktree: message says dirty, lock and throwaway worktree removed" 'printf "%s" "$(cat "$root/late.err")" | grep -qi dirty && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ]'

# --- untracked file during check is also dirty
newrepo
newbr un un.txt one
export LAND_MARK="$root/un-mark" LAND_RELEASE="$root/un-release"
rm -f "$LAND_MARK" "$LAND_RELEASE"
"$land" --check "$root/late.sh" un >"$root/un.out" 2>"$root/un.err" & bgp=$!
n=0; while [ ! -e "$LAND_MARK" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll until the fake check starts
: > stray.txt
: > "$LAND_RELEASE"
wait "$bgp"; urc=$?; bgp=
ok "late untracked file: exit 2, nothing landed, stray kept" '[ "$urc" -eq 2 ] && [ "$(git rev-parse topic)" = "$base" ] && [ ! -e un.txt ] && [ -f stray.txt ] && printf "%s" "$(cat "$root/un.err")" | grep -qi dirty && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ]'

# --- HEAD no longer the target branch during check stops with exit 2, lands nothing
newrepo
newbr hd hd.txt moved
export LAND_MARK="$root/hd-mark" LAND_RELEASE="$root/hd-release"
rm -f "$LAND_MARK" "$LAND_RELEASE"
"$land" --check "$root/late.sh" hd >"$root/hd.out" 2>"$root/hd.err" & bgp=$!
n=0; while [ ! -e "$LAND_MARK" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll until the fake check starts
git checkout -q -b outsider
: > "$LAND_RELEASE"
wait "$bgp"; hrc=$?; bgp=
ok "HEAD moved: exit 2, nothing landed, branch and worktree kept" '[ "$hrc" -eq 2 ] && [ "$(git rev-parse topic)" = "$base" ] && [ "$(git symbolic-ref --short HEAD)" = outsider ] && [ ! -e hd.txt ] && [ "$(cat file.txt)" = base ]'
ok "HEAD moved: message names HEAD and target, lock and throwaway worktree removed" 'printf "%s" "$(cat "$root/hd.err")" | grep -qi "HEAD" && printf "%s" "$(cat "$root/hd.err")" | grep -q "$mainbr" && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ]'

# --- batch that already landed stays landed and is named when a later batch stops
newrepo
newbr la1 la1.txt one
newbr lb1 lb1.txt two
mkcheck "$root/latebatch.sh" 'echo check-ok
if [ -e lb1.txt ]; then
  : > "$LAND_MARK"
  n=0
  while [ ! -f "$LAND_RELEASE" ] && [ "$n" -lt 400 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll for the test release file
fi
echo done'
export LAND_MARK="$root/batch-mark" LAND_RELEASE="$root/batch-release"
rm -f "$LAND_MARK" "$LAND_RELEASE"
"$land" --batch 1 --check "$root/latebatch.sh" la1 lb1 >"$root/batch.out" 2>"$root/batch.err" & bgp=$!
n=0; while [ ! -e "$LAND_MARK" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll until the fake check starts
printf 'user edit\n' >> file.txt
: > "$LAND_RELEASE"
wait "$bgp"; brc=$?; bgp=
ok "late dirty after landed batch: exit 2, first stays landed, second not, edit kept" '[ "$brc" -eq 2 ] && git merge-base --is-ancestor refs/heads/la1 topic && ! git merge-base --is-ancestor refs/heads/lb1 topic && [ -f la1.txt ] && [ ! -e lb1.txt ] && [ "$(sed -n 2p file.txt)" = "user edit" ]'
ok "late dirty after landed batch: output says la1 landed, not lb1, cleanup done" '[ "$brc" -eq 2 ] && printf "%s" "$(cat "$root/batch.out")" | grep -q "^la1: landed$" && ! printf "%s" "$(cat "$root/batch.out")" | grep -q "^lb1: landed$" && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ]'

# --- lock: refuse while live, take over when dead
newrepo
newbr la la.txt a
newbr lb lb.txt b
mkcheck "$root/slow.sh" 'echo slow
echo started > "$LAND_MARK"
echo $$ > "$LAND_PID"
n=0
while [ ! -f "$LAND_RELEASE" ] && [ "$n" -lt 400 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll for the test release file
echo done'
export LAND_MARK="$root/mark" LAND_PID="$root/cpid" LAND_RELEASE="$root/release"
rm -f "$LAND_MARK" "$LAND_PID" "$LAND_RELEASE"
"$land" --check "$root/slow.sh" la >"$root/slow.out" 2>"$root/slow.err" & bgp=$!
n=0; while [ ! -s "$LAND_MARK" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until the fake check starts
runl --check "$root/ok.sh" lb
ok "lock: live land refuses a second land" '[ "$rc" -eq 2 ] && printf "%s" "$err" | grep -qi "running\|lock"'
: > "$LAND_RELEASE"
wait "$bgp"; brc=$?; bgp=
ok "lock: first land finishes after check and removes lock" '[ "$brc" -eq 0 ] && [ -f la.txt ] && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ]'
rm -f "$LAND_MARK" "$LAND_PID" "$LAND_RELEASE"
"$land" --check "$root/slow.sh" la >"$root/slow2.out" 2>"$root/slow2.err" & bgp=$!
n=0; while [ ! -s "$LAND_MARK" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until the fake check starts
kill -9 "$bgp" 2>/dev/null; wait "$bgp" 2>/dev/null; bgp=
: > "$LAND_RELEASE"
ok "lock: killed owner leaves the lock for takeover" '[ -L .git/land.lock ]'
runl --check "$root/ok.sh" lb
ok "lock: dead owner lock is taken over and branch lands" '[ "$rc" -eq 0 ] && printf "%s" "$out" | grep -q "^lb: landed$" && [ -f lb.txt ] && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ]'

# --- INT and TERM remove the throwaway worktree and lock, target unchanged
newrepo
newbr i i.txt i
export LAND_MARK="$root/mark" LAND_PID="$root/cpid" LAND_RELEASE="$root/release"
rm -f "$LAND_MARK" "$LAND_PID" "$LAND_RELEASE"
"$land" --check "$root/slow.sh" i >"$root/term.out" 2>"$root/term.err" & bgp=$!
n=0; while [ ! -s "$LAND_MARK" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until the fake check starts
kill -TERM "$bgp" 2>/dev/null
( sleep 10; kill -KILL "$bgp" 2>/dev/null ) 2>/dev/null & guard=$! # sleep-ok: bound the wait if TERM cleanup hangs
wait "$bgp"; trc=$?; bgp=
kill "$guard" 2>/dev/null; wait "$guard" 2>/dev/null
ok "TERM: exit 143, target unchanged" '[ "$trc" -eq 143 ] && [ "$(git rev-parse topic)" = "$base" ] && [ ! -e i.txt ]'
ok "TERM: lock, worktree and check are gone" '[ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ] && ! kill -0 "$(cat "$LAND_PID" 2>/dev/null)" 2>/dev/null'
rm -f "$LAND_MARK" "$LAND_PID" "$LAND_RELEASE"
perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' -- "$land" --check "$root/slow.sh" i >"$root/int.out" 2>"$root/int.err" & bgp=$!
n=0; while [ ! -s "$LAND_MARK" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until the fake check starts
kill -INT "$bgp" 2>/dev/null
( sleep 10; kill -KILL "$bgp" 2>/dev/null ) 2>/dev/null & guard=$! # sleep-ok: bound the wait if INT cleanup hangs
wait "$bgp"; irc=$?; bgp=
kill "$guard" 2>/dev/null; wait "$guard" 2>/dev/null
ok "INT: exit 130, target unchanged" '[ "$irc" -eq 130 ] && [ "$(git rev-parse topic)" = "$base" ] && [ ! -e i.txt ]'
ok "INT: lock, worktree and check are gone" '[ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ] && ! kill -0 "$(cat "$LAND_PID" 2>/dev/null)" 2>/dev/null'

# --- dry run reports the outcome without moving the target
newrepo
newbr dr dr.txt dry
runl --dry-run --check "$root/ok.sh" dr
ok "dry run: reports landed, target and worktree unchanged" '[ "$rc" -eq 0 ] && printf "%s" "$out" | grep -q "^dr: landed$" && [ "$(git rev-parse topic)" = "$base" ] && [ ! -e dr.txt ] && [ -z "$(git status --porcelain)" ]'

# --- ignored local file is never overwritten: exit 2, file kept and named
newrepo
printf 'secret.txt\n' > .gitignore
git add .gitignore
git commit -qm ignore
base=$(git rev-parse HEAD)
git checkout -q -b add
printf 'from-branch\n' > secret.txt
git add -f secret.txt
git commit -qm add
git checkout -q topic
printf 'LOCAL-SECRET\n' > secret.txt
runl --check "$root/ok.sh" add
ok "ignored file: exit 2, local secret kept and named" '[ "$rc" -eq 2 ] && [ "$(cat secret.txt)" = LOCAL-SECRET ] && printf "%s" "$err" | grep -q "secret.txt"'
ok "ignored file: target unchanged, lock and throwaway worktree removed" '[ "$(git rev-parse topic)" = "$base" ] && ! git merge-base --is-ancestor refs/heads/add topic && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ]'
rm -f secret.txt
runl --check "$root/ok.sh" add
ok "ignored file: lands when no local collision exists" '[ "$rc" -eq 0 ] && printf "%s" "$out" | grep -q "^add: landed$" && [ "$(cat secret.txt)" = from-branch ]'

# --- a branch that conflicts only with a bounced batch member is retried alone
newrepo
git checkout -q -b bad
printf 'bad\n' > file.txt
printf 'bad\n' > bad.txt
git add .
git commit -qm bad
git checkout -q -b good "$base"
printf 'good\n' > file.txt
printf 'good\n' > good.txt
git add .
git commit -qm good
git checkout -q topic
mkcheck "$root/badonly.sh" 'echo check
[ ! -e bad.txt ]'
runl --check "$root/badonly.sh" bad good
ok "conflict retry: bad bounces check, good lands" '[ "$rc" -eq 1 ] && printf "%s" "$out" | grep -q "^bad: bounced (check failed, log " && printf "%s" "$out" | grep -q "^good: landed$" && git merge-base --is-ancestor refs/heads/good topic && ! git merge-base --is-ancestor refs/heads/bad topic'
ok "conflict retry: target has good content and no bad file" '[ "$(cat file.txt)" = good ] && [ -f good.txt ] && [ ! -e bad.txt ]'

# --- stale lock takeover is atomic under a racing taker
newrepo
git checkout -q -b feat
printf 'x\n' > x.txt
git add x.txt
git commit -qm feat
git checkout -q topic
mkdir -p "$root/racebin"
printf '#!/usr/bin/env bash\nif ( set -C; : > "%s" ) 2>/dev/null; then\n  : > "%s"\n  sleep 1\nfi\nexec /bin/rm "$@"\n' "$root/racewon" "$root/race-mark" > "$root/racebin/rm" # sleep-ok: hold the stale takeover open so the second land attempts it
chmod +x "$root/racebin/rm"
: > "$root/race-ev"
ln -s "999999 dead" .git/land.lock
racecheck='echo x >> "'"$root"'/race-ev"; sleep 2; echo ok' # sleep-ok: keep both concurrent checks overlapping in the old race
PATH="$root/racebin:$PATH" "$land" --check "$racecheck" feat >"$root/race1.out" 2>"$root/race1.err" & bgp=$!
n=0; while [ ! -e "$root/race-mark" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until the first taker enters the stale removal
PATH="$root/racebin:$PATH" "$land" --check "$racecheck" feat >"$root/race2.out" 2>"$root/race2.err" & bgp2=$!
wait "$bgp"; race1=$?; bgp=
wait "$bgp2"; race2=$?; bgp2=
rcs="$race1$race2"
ok "stale lock race: one check runs, one branch lands, the loser refuses" '[ "$(wc -l < "$root/race-ev" | tr -d " ")" -eq 1 ] && [ "$(cat "$root/race1.out" "$root/race2.out" | grep -c "^feat: landed$")" -eq 1 ] && [ "$(cat "$root/race1.err" "$root/race2.err" | grep -c "running")" -eq 1 ] && { [ "$rcs" = 02 ] || [ "$rcs" = 20 ]; }'
ok "stale lock race: lock released and target has feat" 'git merge-base --is-ancestor refs/heads/feat topic && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ]'

# --- a guard left by a crash is cleaned and the stale lock is taken over
newrepo
newbr gd gd.txt guard
ln -s "999999 dead" .git/land.lock
mkdir -p .git/land.lock.guard
printf '999999 dead\n' > .git/land.lock.guard/owner
runl --check "$root/ok.sh" gd
ok "stale guard: crash-left guard is cleared and branch lands" '[ "$rc" -eq 0 ] && printf "%s" "$out" | grep -q "^gd: landed$" && [ ! -d .git/land.lock.guard ] && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ]'

# --- a passing check's background child is killed when the check finishes
newrepo
newbr bg bg.txt bg
cat > "$root/bgchild.sh" <<SH
#!/bin/sh
sleep 30 & # sleep-ok: test child killed by land cleanup
echo \$! > "$root/bgpid"
echo check-ok
SH
chmod +x "$root/bgchild.sh"
runl --check "$root/bgchild.sh" bg
cpid=$(cat "$root/bgpid" 2>/dev/null)
alive=0
if [ -n "$cpid" ] && kill -0 "$cpid" 2>/dev/null; then alive=1; bgp=$cpid; fi
ok "check background child: check passes, branch lands, child is gone" '[ "$rc" -eq 0 ] && printf "%s" "$out" | grep -q "^bg: landed$" && [ "$alive" -eq 0 ]'
[ -z "$cpid" ] || kill -KILL "$cpid" 2>/dev/null; bgp=
newrepo
newbr bf bf.txt bf
cat > "$root/bgfail.sh" <<SH
#!/bin/sh
sleep 30 & # sleep-ok: test child killed by land cleanup
echo \$! > "$root/bgfailpid"
echo check-bad
exit 1
SH
chmod +x "$root/bgfail.sh"
runl --check "$root/bgfail.sh" bf
cpid=$(cat "$root/bgfailpid" 2>/dev/null)
alive=0
if [ -n "$cpid" ] && kill -0 "$cpid" 2>/dev/null; then alive=1; bgp=$cpid; fi
ok "check background child: failing check still reaps its child" '[ "$rc" -eq 1 ] && printf "%s" "$out" | grep -q "^bf: bounced (check failed, log " && [ "$alive" -eq 0 ]'
[ -z "$cpid" ] || kill -KILL "$cpid" 2>/dev/null; bgp=

# --- a second TERM or INT during cleanup does not abort cleanup
newrepo
newbr dt dt.txt dt
mkdir -p "$root/dterm" "$root/dterm-tmp"
realgit=$(command -v git)
cat > "$root/dterm/git" <<SH
#!/usr/bin/env bash
case " \$* " in
  *" worktree remove "*)
    echo \$\$ > "$root/dterm/stubpid"
    : > "$root/dterm/mark"
    n=0
    while [ ! -f "$root/dterm/release" ] && [ "\$n" -lt 400 ]; do sleep 0.05; n=\$((n+1)); done # sleep-ok: bounded poll for the test release
    ;;
esac
exec "$realgit" "\$@"
SH
chmod +x "$root/dterm/git"
mkcheck "$root/dterm/chk.sh" "echo started > \"$root/dterm/check-started\"
echo check-ok"
TMPDIR="$root/dterm-tmp" PATH="$root/dterm:$PATH" "$land" --check "$root/dterm/chk.sh" dt >"$root/dterm/out" 2>"$root/dterm/err" & bgp=$!
n=0; while [ ! -s "$root/dterm/check-started" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until the check starts
kill -TERM "$bgp" 2>/dev/null
n=0; while [ ! -e "$root/dterm/mark" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until cleanup stalls in worktree remove
kill -TERM "$bgp" 2>/dev/null
sleep 0.1 # sleep-ok: let the second TERM land during the stalled cleanup
: > "$root/dterm/release"
wait "$bgp"; drc=$?; bgp=
spid=$(cat "$root/dterm/stubpid" 2>/dev/null); [ -z "$spid" ] || kill -KILL "$spid" 2>/dev/null
ok "double TERM: exit 143, lock, worktree and temp dir removed" '[ "$drc" -eq 143 ] && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ] && [ -z "$(ls -A "$root/dterm-tmp")" ]'
rm -f "$root/dterm/stubpid" "$root/dterm/mark" "$root/dterm/release" "$root/dterm/check-started"
mkdir -p "$root/dint" "$root/dint-tmp"
cat > "$root/dint/git" <<SH
#!/usr/bin/env bash
case " \$* " in
  *" worktree remove "*)
    echo \$\$ > "$root/dint/stubpid"
    : > "$root/dint/mark"
    n=0
    while [ ! -f "$root/dint/release" ] && [ "\$n" -lt 400 ]; do sleep 0.05; n=\$((n+1)); done # sleep-ok: bounded poll for the test release
    ;;
esac
exec "$realgit" "\$@"
SH
chmod +x "$root/dint/git"
TMPDIR="$root/dint-tmp" PATH="$root/dint:$PATH" perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' -- "$land" --check "$root/dterm/chk.sh" dt >"$root/dint/out" 2>"$root/dint/err" & bgp=$!
n=0; while [ ! -s "$root/dterm/check-started" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until the check starts
kill -INT "$bgp" 2>/dev/null
n=0; while [ ! -e "$root/dint/mark" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until cleanup stalls in worktree remove
kill -INT "$bgp" 2>/dev/null
sleep 0.1 # sleep-ok: let the second INT land during the stalled cleanup
: > "$root/dint/release"
wait "$bgp"; irc=$?; bgp=
spid=$(cat "$root/dint/stubpid" 2>/dev/null); [ -z "$spid" ] || kill -KILL "$spid" 2>/dev/null
ok "double INT: exit 130, lock, worktree and temp dir removed" '[ "$irc" -eq 130 ] && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ] && [ -z "$(ls -A "$root/dint-tmp")" ]'

# --- dry run stops with exit 2 when the target moves during the check
newrepo
newbr dm dm.txt moved
ext=$(git commit-tree "$(git rev-parse 'topic^{tree}')" -p "$(git rev-parse topic)" -m external)
mkcheck "$root/drymove.sh" 'echo check-ok
git update-ref refs/heads/topic "$LAND_DRYEXT"'
export LAND_DRYEXT="$ext"
runl --dry-run --check "$root/drymove.sh" dm
ok "dry run target moved: exit 2 and no landed line" '[ "$rc" -eq 2 ] && ! printf "%s" "$out" | grep -q "landed" && printf "%s" "$err" | grep -qi moved'
ok "dry run target moved: external tip kept and cleanup done" '[ "$(git rev-parse topic)" = "$ext" ] && [ ! -L .git/land.lock ] && [ ! -e .git/land.lock ] && [ "$(git worktree list --porcelain | grep -c "^worktree ")" -eq 1 ]'

# --- dry run with several batches still reports all when the target stays put
newrepo
newbr da1 da1.txt 1
newbr da2 da2.txt 2
runl --dry-run --batch 1 --check "$root/ok.sh" da1 da2
ok "dry run batches: both reported landed, target unchanged" '[ "$rc" -eq 0 ] && [ "$(printf "%s\n" "$out" | sed -n 1p)" = "da1: landed" ] && [ "$(printf "%s\n" "$out" | sed -n 2p)" = "da2: landed" ] && [ "$(git rev-parse topic)" = "$base" ] && [ ! -e da1.txt ] && [ ! -e da2.txt ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
