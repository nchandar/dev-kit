#!/usr/bin/env bash
# Tests for bin/always-on in scratch repos with fake tools and a temp HOME. Usage: tests/always-on.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_TASK DEVKIT_DIR DEVKIT_VIEW CLAUDE_CODE_SESSION_ID DEVKIT_LEDGER_MIRROR DEVKIT_ALWAYS_ON_SPAWN DEVKIT_SETTINGS
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG_GLOBAL GIT_CONFIG_COUNT
unset LAND_LOG MUTATE_LOG FAKE_ARGS FAKE_COUNTER FAKE_PID FAKE_MARKER FAKE_RELEASE LAND_FAIL LAND_FAIL_ONCE LAND_FAIL_ONCE_MARK LAND_EXIT MUTATE_OUT_FILE MUTATE_EXIT FAKE_OK STOP_FILE
for i in 0 1 2 3 4 5 6 7 8 9; do unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"; done
export DEVKIT_VIEW=off GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
here=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
err_has() { printf '%s' "${err:-}" | grep -Eiq -- "$1"; }
out_has() { printf '%s' "${out:-}" | grep -Eiq -- "$1"; }
any_has() { printf '%s\n%s' "${out:-}" "${err:-}" | grep -Eiq -- "$1"; }

if [ ! -x "$here/bin/always-on" ]; then
  echo "FAIL bin/always-on is missing or not executable"
  echo "0 passed, 1 failed"
  exit 1
fi

root=$(mktemp -d) || exit 2
export HOME="$root/home"
mkdir -p "$HOME" "$root/fakes"
cat > "$root/kit.conf" <<'K'
feature.always-on = off
feature.always-on.limit = 0
feature.speed-gate = off
feature.lean = off
view = off
K
export DEVKIT_SETTINGS="$root/kit.conf"
bgp=; bgp2=; guard=
cleanup() {
  [ -z "${bgp:-}" ] || kill -KILL "$bgp" 2>/dev/null
  [ -z "${bgp2:-}" ] || kill -KILL "$bgp2" 2>/dev/null
  [ -z "${guard:-}" ] || kill -KILL "$guard" 2>/dev/null
  rm -rf "$root"
}
trap cleanup EXIT

cat > "$root/fakes/spawn-ok" <<'SH'
#!/usr/bin/env bash
set -u
[ -z "${FAKE_ARGS:-}" ] || printf '%s\n' "$*" >> "$FAKE_ARGS"
id=$4
br="devkit/${DEVKIT_TASK:-}-$id"
idx="$PWD/.git/fake-index.$$"
GIT_INDEX_FILE="$idx" git read-tree HEAD || exit 1
blob=$(printf 'slice %s\n' "$id" | git hash-object -w --stdin) || exit 1
GIT_INDEX_FILE="$idx" git update-index --add --cacheinfo "100644,$blob,$id.txt" || exit 1
tree=$(GIT_INDEX_FILE="$idx" git write-tree) || exit 1
rm -f "$idx"
commit=$(printf 'slice %s\n' "$id" | git commit-tree "$tree" -p "$(git rev-parse HEAD)") || exit 1
git update-ref "refs/heads/$br" "$commit" || exit 1
true
SH
cat > "$root/fakes/spawn-bash" <<'SH'
#!/usr/bin/env bash
set -u
[ -z "${FAKE_ARGS:-}" ] || printf '%s\n' "$*" >> "$FAKE_ARGS"
id=$4
br="devkit/${DEVKIT_TASK:-}-$id"
idx="$PWD/.git/fake-index.$$"
GIT_INDEX_FILE="$idx" git read-tree HEAD || exit 1
thing=$(printf '#!/usr/bin/env bash\nif [ "$1" -eq 0 ]; then echo zero; else echo other; fi\n' | git hash-object -w --stdin) || exit 1
tst=$(printf '#!/usr/bin/env bash\nout=$(bash "$PWD/bin/thing" 0)\n[ "$out" = zero ]\n' | git hash-object -w --stdin) || exit 1
GIT_INDEX_FILE="$idx" git update-index --add --cacheinfo "100755,$thing,bin/thing" || exit 1
GIT_INDEX_FILE="$idx" git update-index --add --cacheinfo "100755,$tst,tests/thing.test.sh" || exit 1
tree=$(GIT_INDEX_FILE="$idx" git write-tree) || exit 1
rm -f "$idx"
commit=$(printf 'slice %s\n' "$id" | git commit-tree "$tree" -p "$(git rev-parse HEAD)") || exit 1
git update-ref "refs/heads/$br" "$commit" || exit 1
true
SH
cat > "$root/fakes/spawn-fail" <<'SH'
#!/usr/bin/env bash
[ -z "${FAKE_ARGS:-}" ] || printf '%s\n' "$*" >> "$FAKE_ARGS"
echo "fake spawn failed" >&2
exit 1
SH
cat > "$root/fakes/spawn-fail-once" <<'SH'
#!/usr/bin/env bash
c=${FAKE_COUNTER:?}
if [ ! -f "$c" ]; then : > "$c"; exit 1; fi
exec "$FAKE_OK" "$@"
SH
cat > "$root/fakes/spawn-stop" <<'SH'
#!/usr/bin/env bash
set -u
: > "${STOP_FILE:?}"
exec "$FAKE_OK" "$@"
SH
cat > "$root/fakes/spawn-block" <<'SH'
#!/usr/bin/env bash
[ -z "${FAKE_ARGS:-}" ] || printf '%s\n' "$*" >> "$FAKE_ARGS"
printf '%s\n' "$$" > "${FAKE_PID:?}"
: > "${FAKE_MARKER:?}"
n=0
while [ ! -f "${FAKE_RELEASE:?}" ] && [ "$n" -lt 2000 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: fake spawn polls until released
exit 1
SH
chmod +x "$root/fakes/"*

write_goals() {
  cat > "$1" <<'EOF'
# Goals

## Priorities
1. Correctness (measure: tests pass)
2. Speed (measure: suite time)

## Not goals
- windows
EOF
}

write_stubs() {
  cat > "$tools/land" <<'SH'
#!/usr/bin/env bash
set -u
[ -z "${LAND_LOG:-}" ] || printf '%s\n' "$*" >> "$LAND_LOG"
branch=${!#}
prefix="devkit/${DEVKIT_TASK:-}-"
id=${branch#"$prefix"}
fail=0
case " ${LAND_FAIL:-} " in *" $id "*) fail=1;; esac
if [ -n "${LAND_FAIL_ONCE:-}" ] && [ "$id" = "$LAND_FAIL_ONCE" ] && [ -n "${LAND_FAIL_ONCE_MARK:-}" ] && [ ! -f "$LAND_FAIL_ONCE_MARK" ]; then
  : > "$LAND_FAIL_ONCE_MARK"
  fail=1
fi
if [ "$fail" = 1 ]; then
  printf '%s: bounced (check failed, log /fake/land.log)\n' "$branch"
  exit "${LAND_EXIT:-1}"
fi
true
SH
  cat > "$tools/mutate" <<'SH'
#!/usr/bin/env bash
set -u
[ -z "${MUTATE_LOG:-}" ] || printf '%s\n' "$*" >> "$MUTATE_LOG"
[ -z "${MUTATE_OUT_FILE:-}" ] || cat "$MUTATE_OUT_FILE"
exit "${MUTATE_EXIT:-0}"
SH
  chmod +x "$tools/land" "$tools/mutate"
}

newrepo() { # [branch]
  repo=$(mktemp -d "$root/repo.XXXXXX") || exit 2
  tools=$(mktemp -d "$root/tools.XXXXXX") || exit 2
  cp "$here/bin/always-on" "$tools/always-on"
  cp "$here/bin/ledger" "$here/bin/settings" "$here/bin/check-doc" "$tools/"
  chmod +x "$tools/always-on" "$tools/ledger" "$tools/settings" "$tools/check-doc"
  unset DEVKIT_TASK DEVKIT_ALWAYS_ON_SPAWN LAND_LOG MUTATE_LOG FAKE_ARGS FAKE_COUNTER FAKE_PID FAKE_MARKER FAKE_RELEASE LAND_FAIL LAND_FAIL_ONCE LAND_FAIL_ONCE_MARK LAND_EXIT MUTATE_OUT_FILE MUTATE_EXIT FAKE_OK STOP_FILE
  write_stubs
  git -C "$repo" init -q -b "${1:-topic}"
  git -C "$repo" config user.name t
  git -C "$repo" config user.email t@t
  mkdir -p "$repo/tests"
  printf '#!/bin/sh\necho ok\nexit 0\n' > "$repo/tests/run-all.sh"
  chmod +x "$repo/tests/run-all.sh"
  write_goals "$repo/GOALS.md"
  git -C "$repo" add -A
  git -C "$repo" commit -qm base
  base=$(git -C "$repo" rev-parse HEAD)
}

newtask() {
  task=$(cd "$repo" && "$tools/ledger" start t) || exit 2
  taskdir="$repo/.devkit/tasks/$task"
  export DEVKIT_TASK="$task"
}
write_plan() { printf '%s\n' "$1" > "$taskdir/plan.json"; }
brief() {
  mkdir -p "$taskdir/briefs"
  printf 'Goal: slice %s\nDone check: true\n' "$1" > "$taskdir/briefs/$1.md"
}
enable() { ( cd "$repo" && "$tools/settings" set feature.always-on.limit "${1:-5}" && "$tools/settings" set feature.always-on on ) >/dev/null 2>&1 || exit 2; }
setup_valid() { # [branch] [limit]
  newrepo "${1:-topic}"
  newtask
  write_plan '[{"id":"s1","goal":"g","check":"true","depends":[]}]'
  brief s1
  enable "${2:-5}"
  export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-ok"
  export LAND_LOG="$root/land.log" MUTATE_LOG="$root/mutate.log" FAKE_ARGS="$root/spawn.log"
  : > "$LAND_LOG"; : > "$MUTATE_LOG"; : > "$FAKE_ARGS"
}
run_ao() {
  ( cd "$repo" && "$tools/always-on" "$@" ) >"$root/out" 2>"$root/err"
  rc=$?
  out=$(cat "$root/out"); err=$(cat "$root/err")
}
ledger_count() { awk -F'\t' -v p="$1" 'NR>1 && $2==p{n++} END{print n+0}' "$taskdir/ledger.tsv"; }
rows_text() { awk -F'\t' -v p="$1" 'NR>1 && $2==p{print $0}' "$taskdir/ledger.tsv"; }

# --- refusals: every missing part is named, exit 2
setup_valid
( cd "$repo" && "$tools/settings" set feature.always-on off ) >/dev/null 2>&1
run_ao run
ok "refuse: feature off exits 2 and names always-on" '[ "$rc" -eq 2 ] && err_has "always-on is off"'

setup_valid
printf '# Goals\n' > "$repo/GOALS.md"
git -C "$repo" commit -qam bad-goals
run_ao run
ok "refuse: invalid GOALS.md exits 2 and names GOALS.md and check-doc goals" '[ "$rc" -eq 2 ] && err_has "GOALS.md" && err_has "check-doc goals"'

setup_valid
unset DEVKIT_TASK
run_ao run
ok "refuse: no DEVKIT_TASK exits 2 and names DEVKIT_TASK and plan.json" '[ "$rc" -eq 2 ] && err_has "DEVKIT_TASK" && err_has "plan.json"'

setup_valid
export DEVKIT_TASK=no-such-task
run_ao run
ok "refuse: unknown task exits 2 and names the task" '[ "$rc" -eq 2 ] && err_has "no-such-task"'

setup_valid
rm -f "$taskdir/plan.json"
run_ao run
ok "refuse: no plan.json exits 2 and names plan.json" '[ "$rc" -eq 2 ] && err_has "has no plan.json"'

setup_valid
printf '[{"id":"s1"}]\n' > "$taskdir/plan.json"
run_ao run
ok "refuse: invalid plan.json exits 2 and names check-doc plan" '[ "$rc" -eq 2 ] && err_has "plan.json" && err_has "check-doc plan"'

setup_valid main
run_ao run
ok "refuse: branch main exits 2 and names main" '[ "$rc" -eq 2 ] && err_has "main"'
setup_valid master
run_ao run
ok "refuse: branch master exits 2 and names master" '[ "$rc" -eq 2 ] && err_has "master"'

setup_valid
printf 'dirty\n' > "$repo/untracked.txt"
run_ao run
ok "refuse: untracked file makes it dirty and exits 2" '[ "$rc" -eq 2 ] && err_has "dirty"'
rm -f "$repo/untracked.txt"
printf '# change\n' >> "$repo/tests/run-all.sh"
run_ao run
ok "refuse: tracked edit makes it dirty and exits 2" '[ "$rc" -eq 2 ] && err_has "dirty"'

setup_valid
self="$$ $(LC_ALL=C TZ=UTC ps -o lstart= -p $$)"
ln -s "$self" "$repo/.git/always-on.lock"
run_ao run
ok "refuse: live owner lock exits 2 and names the lock" '[ "$rc" -eq 2 ] && err_has "lock" && err_has "runner"'
rm -f "$repo/.git/always-on.lock"

setup_valid
run_ao stop
ok "stop: writes the stop file and says how to clear it" '[ "$rc" -eq 0 ] && [ -f "$repo/.devkit/always-on.stop" ] && out_has "rm .*always-on.stop"'
run_ao run
ok "refuse: stop file exits 2 and says how to clear it" '[ "$rc" -eq 2 ] && err_has "stop" && err_has "rm .*always-on.stop"'

newrepo main
git -C "$repo" rm -q GOALS.md
git -C "$repo" commit -qm no-goals
printf 'dirty\n' > "$repo/dirt.txt"
mkdir -p "$repo/.devkit"
: > "$repo/.devkit/always-on.stop"
self="$$ $(LC_ALL=C TZ=UTC ps -o lstart= -p $$)"
ln -s "$self" "$repo/.git/always-on.lock"
unset DEVKIT_TASK
run_ao run
ok "refuse all: exit 2" '[ "$rc" -eq 2 ]'
ok "refuse all: names feature, goals, task, plan" 'err_has "always-on is off" && err_has "GOALS.md" && err_has "check-doc goals" && err_has "DEVKIT_TASK" && err_has "plan.json"'
ok "refuse all: names branch, dirty, lock, stop" 'err_has "main" && err_has "dirty" && err_has "lock" && err_has "stop"'

# --- usage errors
newrepo topic
run_ao
ok "usage: no command exits 2" '[ "$rc" -eq 2 ]'
run_ao bogus
ok "usage: unknown command exits 2" '[ "$rc" -eq 2 ]'
run_ao run --check
ok "usage: --check without a value exits 2" '[ "$rc" -eq 2 ]'
run_ao stop extra
ok "usage: stop with an argument exits 2" '[ "$rc" -eq 2 ]'

# --- status and stop
setup_valid
write_plan '[{"id":"s1","goal":"g","check":"true","depends":[]},{"id":"s2","goal":"g","check":"true","depends":[]}]'
brief s1; brief s2
printf 's1\n' > "$taskdir/always-on.done"
printf '1\n' > "$taskdir/always-on.count"
run_ao status
ok "status: shows on, limit, stops, task, runs and done" '[ "$rc" -eq 0 ] && out_has "always-on: on \\(limit 5\\)" && out_has "stop: none" && out_has "task: .*" && out_has "runs: 1 of 5" && out_has "done: s1"'
run_ao stop
run_ao status
ok "status: shows stop requested after stop" '[ "$rc" -eq 0 ] && out_has "stop: requested" && out_has "always-on.stop"'
run_ao stop
ok "stop: is idempotent" '[ "$rc" -eq 0 ]'

# --- full good run with real land and real mutate, fake spawn, no push, main untouched
newrepo topic
newtask
write_plan '[{"id":"s1","goal":"g","check":"true","depends":[]}]'
brief s1
enable 3
cp "$here/bin/land" "$tools/land"
cp "$here/bin/mutate" "$tools/mutate"
chmod +x "$tools/land" "$tools/mutate"
export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-bash" FAKE_ARGS="$root/spawn.log"
: > "$FAKE_ARGS"
git -C "$repo" branch main "$base"
git init -q --bare "$root/remote.git"
git -C "$repo" remote add origin "$root/remote.git"
git -C "$repo" push -q -u origin topic
oldremote=$(git -C "$root/remote.git" rev-parse refs/heads/topic)
run_ao run
ok "good run: exit 0 and summary all done" '[ "$rc" -eq 0 ] && out_has "landed 1" && out_has "failed 0" && out_has "runs 1 of 3" && out_has "all slices are done"'
ok "good run: real land merged branch and touched no main or remote" '[ "$(git -C "$repo" rev-parse topic)" != "$base" ] && [ -f "$repo/bin/thing" ] && [ "$(git -C "$repo" rev-parse main)" = "$base" ] && [ "$(git -C "$root/remote.git" rev-parse refs/heads/topic)" = "$oldremote" ]'
ok "good run: done, count, ledger and next rows recorded" '[ "$(cat "$taskdir/always-on.done")" = s1 ] && [ "$(cat "$taskdir/always-on.count")" = 1 ] && [ "$(ledger_count always-on)" = 1 ] && [ "$(ledger_count next)" = 1 ] && rows_text always-on | grep -q "s1 landed"'
ok "good run: spawn used ship, worktree, @build and the slice brief" 'grep -q -- "--shape ship --worktree s1 @build .*briefs/s1.md" "$FAKE_ARGS"'
ok "good run: lock released and worktree clean" '[ ! -L "$repo/.git/always-on.lock" ] && [ ! -e "$repo/.git/always-on.lock" ] && [ -z "$(git -C "$repo" status --porcelain)" ]'

# --- default check and --check CMD reach land
setup_valid
run_ao run
ok "land gets the default check" 'grep -q -- "--check tests/run-all.sh devkit/$task-s1" "$LAND_LOG"'
setup_valid
run_ao run --check ./my-check.sh
ok "land gets --check CMD" '[ "$rc" -eq 0 ] && grep -q -- "--check ./my-check.sh devkit/$task-s1" "$LAND_LOG"'

# --- limit reached stops before the next launch and persists
setup_valid topic 1
write_plan '[{"id":"s1","goal":"g","check":"true","depends":[]},{"id":"s2","goal":"g","check":"true","depends":[]}]'
brief s1; brief s2
run_ao run
ok "limit: stops at one run, lands only s1, exits 1" '[ "$rc" -eq 1 ] && out_has "landed 1" && out_has "failed 0" && out_has "runs 1 of 1" && out_has "limit reached" && [ "$(cat "$taskdir/always-on.count")" = 1 ] && [ "$(cat "$taskdir/always-on.done")" = s1 ] && [ "$(wc -l < "$FAKE_ARGS" | tr -d " ")" = 1 ]'
ok "limit: one next row" '[ "$(ledger_count next)" = 1 ]'
run_ao run
ok "limit: a rerun still stops at the saved count" '[ "$rc" -eq 1 ] && out_has "runs 1 of 1" && out_has "limit reached" && [ "$(wc -l < "$FAKE_ARGS" | tr -d " ")" = 1 ]'

# --- nothing is ready and a missing brief is reported and skipped
setup_valid topic 5
write_plan '[{"id":"s1","goal":"g","check":"true","depends":[]},{"id":"s2","goal":"g","check":"true","depends":[]}]'
rm -f "$taskdir/briefs/s1.md"
brief s2
run_ao run
ok "needs a brief: reports s1, skips it, lands s2, then nothing is ready" '[ "$rc" -eq 1 ] && any_has "needs a brief" && any_has "s1" && out_has "landed 1" && out_has "failed 0" && out_has "runs 1 of 5" && out_has "nothing is ready" && [ "$(cat "$taskdir/always-on.done")" = s2 ] && ! grep -q s1 "$FAKE_ARGS"'
ok "needs a brief: one next row" '[ "$(ledger_count next)" = 1 ]'

# --- dependency order and already-done slices skipped
setup_valid topic 5
write_plan '[{"id":"s1","goal":"g","check":"true","depends":["s2"]},{"id":"s2","goal":"g","check":"true","depends":[]}]'
brief s1; brief s2
run_ao run
ok "deps: s2 runs before s1 and both land" '[ "$rc" -eq 0 ] && out_has "all slices are done" && [ "$(sed -n 1p "$FAKE_ARGS" | sed "s/.*worktree \([^ ]*\).*/\1/")" = s2 ] && [ "$(sed -n 2p "$FAKE_ARGS" | sed "s/.*worktree \([^ ]*\).*/\1/")" = s1 ] && [ "$(cat "$taskdir/always-on.done")" = "$(printf "s2\ns1")" ]'
setup_valid topic 5
write_plan '[{"id":"s1","goal":"g","check":"true","depends":[]},{"id":"s2","goal":"g","check":"true","depends":[]}]'
brief s1; brief s2
printf 's1\n' > "$taskdir/always-on.done"
run_ao run
ok "done: a slice in always-on.done is skipped" '[ "$rc" -eq 0 ] && out_has "landed 1" && [ "$(wc -l < "$FAKE_ARGS" | tr -d " ")" = 1 ] && grep -q -- "--worktree s2" "$FAKE_ARGS" && grep -qx s1 "$taskdir/always-on.done" && grep -qx s2 "$taskdir/always-on.done"'

# --- mutations: survivors warn, mutate failure warns and still lands
setup_valid
printf 'bin/foo:3\t- [ "$a" -eq 1 ]\t+ [ "$a" -ne 1 ]\n2 planted, 1 survived\n' > "$root/mutate.out"
export MUTATE_OUT_FILE="$root/mutate.out"
run_ao run
ok "mutate: survivors logged as a warning and the slice still lands" '[ "$rc" -eq 0 ] && err_has "WARN" && err_has "bin/foo:3" && err_has "1 survived" && [ "$(cat "$taskdir/always-on.done")" = s1 ]'
ok "mutate: called with the pre-land tip and --max 10" 'grep -q -- "--base $base --max 10" "$MUTATE_LOG"'
setup_valid
printf 'mutate: could not run\n' > "$root/mutate.out"
export MUTATE_OUT_FILE="$root/mutate.out" MUTATE_EXIT=2
run_ao run
ok "mutate: a mutate error warns and does not undo the landing" '[ "$rc" -eq 0 ] && err_has "WARN" && [ "$(cat "$taskdir/always-on.done")" = s1 ]'

# --- spawn failure: same slice failed twice stops after two runs
setup_valid
export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-fail"
run_ao run
ok "same slice failed twice: spawn failures stop after two runs" '[ "$rc" -eq 1 ] && out_has "landed 0" && out_has "failed 2" && out_has "runs 2 of 5" && out_has "same slice failed twice" && [ "$(cat "$taskdir/always-on.count")" = 2 ] && [ "$(wc -l < "$FAKE_ARGS" | tr -d " ")" = 2 ]'
ok "same slice failed twice: one failed ledger row per attempt, one next row" '[ "$(ledger_count always-on)" = 2 ] && [ "$(rows_text always-on | grep -c "s1 failed")" = 2 ] && [ "$(ledger_count next)" = 1 ] && [ ! -s "$LAND_LOG" ]'

# --- land failure: non-consecutive same slice failure still stops
setup_valid topic 6
write_plan '[{"id":"a","goal":"g","check":"true","depends":[]},{"id":"b","goal":"g","check":"true","depends":[]}]'
brief a; brief b
export LAND_FAIL=a
run_ao run
ok "same slice failed twice: a fails, b lands, retry of a fails and stops" '[ "$rc" -eq 1 ] && out_has "landed 1" && out_has "failed 2" && out_has "runs 3 of 6" && out_has "same slice failed twice" && [ "$(cat "$taskdir/always-on.done")" = b ] && [ "$(wc -l < "$FAKE_ARGS" | tr -d " ")" = 3 ] && [ "$(wc -l < "$MUTATE_LOG" | tr -d " ")" = 1 ]'
ok "same slice failed twice: three slice rows and one next row" '[ "$(ledger_count always-on)" = 3 ] && [ "$(rows_text always-on | grep -c "a failed")" = 2 ] && [ "$(ledger_count next)" = 1 ]'

# --- two slices in a row failed stops before a third attempt
setup_valid topic 6
write_plan '[{"id":"a","goal":"g","check":"true","depends":[]},{"id":"b","goal":"g","check":"true","depends":[]}]'
brief a; brief b
export LAND_FAIL="a b"
run_ao run
ok "two in a row: a and b fail and stop after two runs" '[ "$rc" -eq 1 ] && out_has "landed 0" && out_has "failed 2" && out_has "runs 2 of 6" && out_has "two slices in a row failed" && [ "$(wc -l < "$FAKE_ARGS" | tr -d " ")" = 2 ] && [ "$(ledger_count always-on)" = 2 ] && [ "$(ledger_count next)" = 1 ]'

# --- one failure then a retry that lands is not a stop
setup_valid
export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-fail-once" FAKE_COUNTER="$root/fail-once" FAKE_OK="$root/fakes/spawn-ok"
run_ao run
ok "retry: one spawn failure then success lands the slice" '[ "$rc" -eq 0 ] && out_has "landed 1" && out_has "failed 1" && out_has "runs 2 of 5" && out_has "all slices are done" && [ "$(cat "$taskdir/always-on.done")" = s1 ] && [ "$(ledger_count always-on)" = 2 ]'

# --- stop file created during the run stops before the next slice
setup_valid topic 5
write_plan '[{"id":"s1","goal":"g","check":"true","depends":[]},{"id":"s2","goal":"g","check":"true","depends":[]}]'
brief s1; brief s2
export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-stop" FAKE_OK="$root/fakes/spawn-ok" STOP_FILE="$repo/.devkit/always-on.stop"
run_ao run
ok "stop mid-run: finishes s1, stops before s2 with exit 1" '[ "$rc" -eq 1 ] && out_has "landed 1" && out_has "failed 0" && out_has "runs 1 of 5" && out_has "stop requested" && [ "$(cat "$taskdir/always-on.done")" = s1 ] && [ "$(wc -l < "$FAKE_ARGS" | tr -d " ")" = 1 ] && [ "$(ledger_count next)" = 1 ]'
run_ao run
ok "stop mid-run: leaves the stop file so the next run refuses" '[ "$rc" -eq 2 ] && err_has "stop" && err_has "rm .*always-on.stop"'

# --- crash: the run count survives SIGKILL and the stale lock is taken over
setup_valid topic 2
export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-block" FAKE_PID="$root/spawn.pid" FAKE_MARKER="$root/spawn.mark" FAKE_RELEASE="$root/spawn.rel"
rm -f "$FAKE_PID" "$FAKE_MARKER" "$FAKE_RELEASE"
( cd "$repo" && exec "$tools/always-on" run ) >"$root/out" 2>"$root/err" & bgp=$!
n=0; while [ ! -s "$FAKE_PID" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until fake spawn starts
srv_pid=$(cat "$FAKE_PID" 2>/dev/null)
ok "crash: count is saved as 1 before the spawn starts" '[ "$(cat "$taskdir/always-on.count" 2>/dev/null)" = 1 ]'
kill -KILL "$bgp" 2>/dev/null; wait "$bgp" 2>/dev/null; bgp=
[ -z "$srv_pid" ] || /bin/kill -KILL -- "-$srv_pid" 2>/dev/null || kill -KILL "$srv_pid" 2>/dev/null
ok "crash: SIGKILL leaves the count at 1 and the stale lock behind" '[ "$(cat "$taskdir/always-on.count")" = 1 ] && [ -L "$repo/.git/always-on.lock" ]'
export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-ok"
unset FAKE_PID FAKE_MARKER FAKE_RELEASE
run_ao run
ok "crash: next run takes over the stale lock and counts from 1 to 2" '[ "$rc" -eq 0 ] && out_has "runs 2 of 2" && out_has "all slices are done" && [ "$(cat "$taskdir/always-on.count")" = 2 ] && [ "$(cat "$taskdir/always-on.done")" = s1 ] && [ ! -L "$repo/.git/always-on.lock" ] && [ ! -e "$repo/.git/always-on.lock" ]'

# --- TERM and INT stop the child worker and release the lock
signal_case() { # signal name
  local sig=$1 exp=$2 tflag
  setup_valid topic 5
  export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-block" FAKE_PID="$root/spawn.pid" FAKE_MARKER="$root/spawn.mark" FAKE_RELEASE="$root/spawn.rel"
  rm -f "$FAKE_PID" "$FAKE_MARKER" "$FAKE_RELEASE"
  if [ "$sig" = INT ]; then
    ( cd "$repo" && exec perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' -- "$tools/always-on" run ) >"$root/out" 2>"$root/err" & bgp=$!
  else
    ( cd "$repo" && exec "$tools/always-on" run ) >"$root/out" 2>"$root/err" & bgp=$!
  fi
  n=0; while [ ! -s "$FAKE_PID" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until fake spawn starts
  wpid=$(cat "$FAKE_PID" 2>/dev/null)
  kill -"$sig" "$bgp" 2>/dev/null
  ( sleep 10; kill -KILL "$bgp" 2>/dev/null ) 2>/dev/null & guard=$! # sleep-ok: bound the wait if cleanup hangs
  wait "$bgp"; tflag=$?; bgp=
  kill "$guard" 2>/dev/null; wait "$guard" 2>/dev/null; guard=
  ok "$sig: exit $exp" '[ "$tflag" -eq '"$exp"' ]'
  ok "$sig: child worker stopped and lock released" '[ -n "$wpid" ] && ! kill -0 "$wpid" 2>/dev/null && [ ! -L "$repo/.git/always-on.lock" ] && [ ! -e "$repo/.git/always-on.lock" ]'
  ok "$sig: no done and one next row" '[ ! -e "$taskdir/always-on.done" ] && [ "$(ledger_count next)" = 1 ]'
  rm -f "$FAKE_PID" "$FAKE_MARKER" "$FAKE_RELEASE"
}
signal_case TERM 143
signal_case INT 130

# --- stale lock takeover is atomic under a racing runner
setup_valid topic 5
ln -s "999999 dead" "$repo/.git/always-on.lock"
mkdir -p "$root/aoracebin"
printf '#!/usr/bin/env bash\nif ( set -C; : > "%s" ) 2>/dev/null; then\n  : > "%s"\n  sleep 1\nfi\nexec /bin/rm "$@"\n' "$root/aoracewon" "$root/aoracemark" > "$root/aoracebin/rm" # sleep-ok: hold stale takeover open so the second runner attempts it
chmod +x "$root/aoracebin/rm"
( cd "$repo" && PATH="$root/aoracebin:$PATH" "$tools/always-on" run ) >"$root/ao1.out" 2>"$root/ao1.err" & bgp=$!
n=0; while [ ! -e "$root/aoracemark" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until first runner enters stale removal
( cd "$repo" && PATH="$root/aoracebin:$PATH" "$tools/always-on" run ) >"$root/ao2.out" 2>"$root/ao2.err" & bgp2=$!
wait "$bgp"; r1=$?; bgp=
wait "$bgp2"; r2=$?; bgp2=
rcs="$r1$r2"
ok "lock race: one runner lands, the other refuses with exit 2" '[ "$(cat "$root/ao1.out" "$root/ao2.out" | grep -c "landed 1")" -eq 1 ] && [ "$(cat "$root/ao1.err" "$root/ao2.err" | grep -c "runner is live")" -eq 1 ] && [ "$(wc -l < "$FAKE_ARGS" | tr -d " ")" -eq 1 ] && { [ "$rcs" = 02 ] || [ "$rcs" = 20 ]; }'
ok "lock race: lock released and slice done" '[ ! -L "$repo/.git/always-on.lock" ] && [ ! -e "$repo/.git/always-on.lock" ] && [ "$(cat "$taskdir/always-on.done")" = s1 ]'

# --- a guard left by a crash is cleaned and the stale lock is taken over
setup_valid topic 5
ln -s "999999 dead" "$repo/.git/always-on.lock"
mkdir -p "$repo/.git/always-on.lock.guard"
printf '999999 dead\n' > "$repo/.git/always-on.lock.guard/owner"
run_ao run
ok "stale guard: crash-left guard is cleared and slice lands" '[ "$rc" -eq 0 ] && out_has "landed 1" && [ ! -d "$repo/.git/always-on.lock.guard" ] && [ ! -L "$repo/.git/always-on.lock" ] && [ ! -e "$repo/.git/always-on.lock" ]'

# --- invalid count file refuses with exit 2 and names the file
setup_valid topic 2
printf 'abc\n' > "$taskdir/always-on.count"
run_ao run
ok "invalid count: exit 2, names file, no spawn, count kept" '[ "$rc" -eq 2 ] && err_has "always-on.count" && [ ! -s "$FAKE_ARGS" ] && [ "$(cat "$taskdir/always-on.count")" = abc ] && [ ! -e "$taskdir/always-on.done" ] && [ ! -L "$repo/.git/always-on.lock" ] && [ "$(ledger_count next)" = 0 ]'
run_ao status
ok "invalid count: status names the file instead of showing zero" '[ "$rc" -eq 0 ] && out_has "invalid" && out_has "always-on.count"'
setup_valid topic 1
printf '\n' > "$taskdir/always-on.count"
run_ao run
ok "invalid count: empty count file refuses with exit 2" '[ "$rc" -eq 2 ] && err_has "always-on.count" && [ ! -s "$FAKE_ARGS" ]'

# --- a second TERM or INT during cleanup does not abort cleanup
double_signal_case() { # signal name exit expected
  local sig=$1 exp=$2 tflag wpid rpid realrm
  setup_valid topic 5
  export DEVKIT_ALWAYS_ON_SPAWN="$root/fakes/spawn-block" FAKE_PID="$root/spawn.pid" FAKE_MARKER="$root/spawn.mark" FAKE_RELEASE="$root/spawn.rel"
  rm -rf "$root/ao-tmp" "$root/aormbin"
  mkdir -p "$root/ao-tmp" "$root/aormbin"
  realrm=/bin/rm
  cat > "$root/aormbin/rm" <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  case "\$a" in
    "$root/ao-tmp"/always-on.*)
      printf '%s\n' "\$\$" > "$root/ao-rm-pid"
      : > "$root/ao-rm-mark"
      n=0
      while [ ! -f "$root/ao-rm-release" ] && [ "\$n" -lt 400 ]; do sleep 0.05; n=\$((n+1)); done # sleep-ok: bounded poll for the test release
      ;;
  esac
done
exec "$realrm" "\$@"
SH
  chmod +x "$root/aormbin/rm"
  rm -f "$FAKE_PID" "$FAKE_MARKER" "$FAKE_RELEASE" "$root/ao-rm-mark" "$root/ao-rm-release" "$root/ao-rm-pid"
  if [ "$sig" = INT ]; then
    ( cd "$repo" && TMPDIR="$root/ao-tmp" PATH="$root/aormbin:$PATH" exec perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' -- "$tools/always-on" run ) >"$root/out" 2>"$root/err" & bgp=$!
  else
    ( cd "$repo" && TMPDIR="$root/ao-tmp" PATH="$root/aormbin:$PATH" exec "$tools/always-on" run ) >"$root/out" 2>"$root/err" & bgp=$!
  fi
  n=0; while [ ! -s "$FAKE_PID" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until fake spawn starts
  wpid=$(cat "$FAKE_PID" 2>/dev/null)
  kill -"$sig" "$bgp" 2>/dev/null
  n=0; while [ ! -e "$root/ao-rm-mark" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((10#$n + 1)); done # sleep-ok: bounded poll until cleanup stalls in rm
  kill -"$sig" "$bgp" 2>/dev/null
  sleep 0.1 # sleep-ok: let the second signal land during stalled cleanup
  : > "$root/ao-rm-release"
  wait "$bgp"; tflag=$?; bgp=
  rpid=$(cat "$root/ao-rm-pid" 2>/dev/null)
  [ -z "$rpid" ] || kill -KILL "$rpid" 2>/dev/null
  ok "$sig x2: exit $exp" '[ "$tflag" -eq '"$exp"' ]'
  ok "$sig x2: lock released, temp work gone, child stopped" '[ ! -L "$repo/.git/always-on.lock" ] && [ ! -e "$repo/.git/always-on.lock" ] && [ -z "$(ls -A "$root/ao-tmp")" ] && [ -n "$wpid" ] && ! kill -0 "$wpid" 2>/dev/null'
  ok "$sig x2: no done and one next row" '[ ! -e "$taskdir/always-on.done" ] && [ "$(ledger_count next)" = 1 ]'
}
double_signal_case TERM 143
double_signal_case INT 130

echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
