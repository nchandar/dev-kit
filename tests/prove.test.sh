#!/usr/bin/env bash
# Tests for bin/prove. Usage: tests/prove.test.sh
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
prove="$here/bin/prove"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); 
cleanup() {
  for f in "$t"/*.pid; do [ -f "$f" ] && kill -KILL "$(cat "$f")" 2>/dev/null; done
  rm -rf "$t"
}
trap cleanup EXIT
export HOME="$t/home"; mkdir -p "$HOME"
export TMPDIR="$t/tmp"; mkdir -p "$TMPDIR"
unset DEVKIT_TASK DEVKIT_DIR DEVKIT_DEPTH CLAUDE_CODE_SESSION_ID
reports="$t/reports"; mkdir -p "$reports"

mkrepo() {
  mkdir -p "$1"; cd "$1" || exit 1
  git init -q -b main
  git config user.name t; git config user.email t@t
  printf 'hello\n' > file.txt
  printf 'axb\n' > regex.txt
  printf 'pre\nMAGIC one\nMAGIC two\n' > lines.txt
  git add .; git commit -qm init
}
repo="$t/repo"; mkrepo "$repo"

# --- proven finding, exit 1, where/cmd/first matching line
cat > "$reports/basic.md" <<'EOF'
finding: hello bug
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" "$reports/basic.md"); rc=$?
ok "proven finding: exit 1" '[ $rc -eq 1 ]'
ok "proven output names where and cmd" 'printf "%s\n" "$out" | grep -Fq "1 report  where: file.txt:1" && printf "%s\n" "$out" | grep -Fq "cmd: cat file.txt"'
ok "proven output has first matching line" 'printf "%s\n" "$out" | grep -Fq "out: hello"'
ok "proven output keeps title" 'printf "%s\n" "$out" | grep -Fq "title: hello bug"'
ok "normal exit cleans the temp dir" '[ -z "$(ls -A "$TMPDIR" 2>/dev/null)" ]'

# --- unproven finding: exit 0, counts and titles only
cat > "$reports/unproven.md" <<'EOF'
finding: absent bug
where: file.txt:1
cmd: grep -q absent file.txt
shows: never-there
EOF
out=$(cd "$repo" && "$prove" "$reports/unproven.md"); rc=$?
ok "no proven finding: exit 0" '[ $rc -eq 0 ]'
ok "unproven count and title shown" 'printf "%s\n" "$out" | grep -qx "unproven: 1" && printf "%s\n" "$out" | grep -Fq -- "- absent bug"'
ok "unproven lists no where or cmd" '! printf "%s\n" "$out" | grep -Fq "where: file.txt:1" && ! printf "%s\n" "$out" | grep -Fq "cmd: "'

# --- malformed blocks: missing parts and shows echoed by cmd
cat > "$reports/malformed.md" <<'EOF'
finding: missing shows
where: file.txt:1
cmd: cat file.txt

finding: echo trick
where: file.txt:1
cmd: echo hello
shows: hello

finding: missing cmd
where: file.txt:1
shows: hello

finding: missing where
cmd: cat file.txt
shows: hello

finding:
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" "$reports/malformed.md"); rc=$?
ok "malformed: exit 0" '[ $rc -eq 0 ]'
ok "malformed: count 5" 'printf "%s\n" "$out" | grep -qx "malformed: 5"'
ok "malformed: titles listed" 'printf "%s\n" "$out" | grep -Fq -- "- missing shows" && printf "%s\n" "$out" | grep -Fq -- "- echo trick" && printf "%s\n" "$out" | grep -Fq -- "- missing cmd" && printf "%s\n" "$out" | grep -Fq -- "- missing where"'
ok "malformed: never proven" '! printf "%s\n" "$out" | grep -Fq "where: file.txt:1"'

# --- report names starting with a dash are files, not stdin or options
cat > "$repo/-" <<'EOF'
finding: dash report
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" -- - </dev/null); rc=$?
ok "report file named - is read from disk, not stdin" '[ "$rc" -eq 1 ] && printf "%s\n" "$out" | grep -Fq "title: dash report"'
rm -f "$repo/-"
cat > "$repo/-s.md" <<'EOF'
finding: dash s report
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" -- -s.md </dev/null); rc=$?
ok "report file named -s.md after -- is read from disk" '[ "$rc" -eq 1 ] && printf "%s\n" "$out" | grep -Fq "title: dash s report"'
rm -f "$repo/-s.md"

# --- fenced blocks are ignored
cat > "$reports/fences.md" <<'EOF'
prose before
```markdown
finding: fenced
where: file.txt:1
cmd: cat file.txt
shows: hello
```
~~~
finding: tilde fenced
where: file.txt:1
cmd: cat file.txt
shows: hello
~~~
EOF
out=$(cd "$repo" && "$prove" "$reports/fences.md"); rc=$?
ok "fenced findings ignored" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -qx "proven: 0" && printf "%s\n" "$out" | grep -qx "unproven: 0" && printf "%s\n" "$out" | grep -qx "malformed: 0"'

# --- block ends at next finding; duplicates in one report count once
cat > "$reports/blocks.md" <<'EOF'
finding: first
where: file.txt:1
cmd: cat file.txt
shows: hello
finding: second
where: lines.txt:1
cmd: cat lines.txt
shows: nope

finding: after blank
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" "$reports/blocks.md"); rc=$?
ok "block boundary and same-report dedupe" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -qx "proven: 1" && printf "%s\n" "$out" | grep -qx "unproven: 1" && printf "%s\n" "$out" | grep -Fq "1 report  where: file.txt:1" && printf "%s\n" "$out" | grep -Fq "title: first"'

# --- merge across reports, most reports first, first matching line
cat > "$reports/merge-a.md" <<'EOF'
finding: shared A
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
cat > "$reports/merge-b.md" <<'EOF'
finding: shared B
where: file.txt:1
cmd: cat file.txt
shows: hello

finding: solo
where: lines.txt:2
cmd: cat lines.txt
shows: MAGIC
EOF
out=$(cd "$repo" && "$prove" "$reports/merge-a.md" "$reports/merge-b.md"); rc=$?
line_shared=$(printf '%s\n' "$out" | grep -n "where: file.txt:1" | head -1 | cut -d: -f1)
line_solo=$(printf '%s\n' "$out" | grep -n "where: lines.txt:2" | head -1 | cut -d: -f1)
ok "merged finding: exit 1 and 2 reports" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "2 reports  where: file.txt:1  cmd: cat file.txt  out: hello  title: shared A"'
ok "most reports sorts first" '[ -n "$line_shared" ] && [ -n "$line_solo" ] && [ "$line_shared" -lt "$line_solo" ]'
ok "first matching output line only" 'printf "%s\n" "$out" | grep -Fq "out: MAGIC one" && ! printf "%s\n" "$out" | grep -Fq "MAGIC two"'

# --- merged finding tries each distinct cmd in order until one proves it
cat > "$reports/retry-a.md" <<'EOF'
finding: merged retry
where: file.txt:1
cmd: false
shows: hello
EOF
cat > "$reports/retry-b.md" <<'EOF'
finding: merged retry
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" "$reports/retry-a.md" "$reports/retry-b.md"); rc=$?
ok "merged finding tries later distinct cmd" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "2 reports  where: file.txt:1  cmd: cat file.txt  out: hello  title: merged retry"'

cat > "$reports/retry-fail-a.md" <<'EOF'
finding: three cmds
where: file.txt:1
cmd: false
shows: hello
EOF
cat > "$reports/retry-fail-b.md" <<'EOF'
finding: three cmds
where: file.txt:1
cmd: grep -q missing file.txt
shows: hello
EOF
cat > "$reports/retry-fail-c.md" <<'EOF'
finding: three cmds
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" "$reports/retry-fail-a.md" "$reports/retry-fail-b.md" "$reports/retry-fail-c.md"); rc=$?
ok "merged finding tries all cmds in order until the third proves" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "3 reports  where: file.txt:1  cmd: cat file.txt  out: hello  title: three cmds"'

cat > "$reports/retry-allfail-a.md" <<'EOF'
finding: all fail
where: file.txt:1
cmd: false
shows: hello
EOF
cat > "$reports/retry-allfail-b.md" <<'EOF'
finding: all fail
where: file.txt:1
cmd: grep -q missing file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" "$reports/retry-allfail-a.md" "$reports/retry-allfail-b.md"); rc=$?
ok "merged finding with all cmds failing is unproven once" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -qx "unproven: 1" && printf "%s\n" "$out" | grep -Fq -- "- all fail"'

cat > "$reports/retry-order-a.md" <<'EOF'
finding: first proves
where: file.txt:1
cmd: head -n 1 file.txt
shows: hello
EOF
cat > "$reports/retry-order-b.md" <<EOF
finding: later not run
where: file.txt:1
cmd: touch "$t/late-marker"; cat file.txt
shows: hello
EOF
rm -f "$t/late-marker"
out=$(cd "$repo" && "$prove" "$reports/retry-order-a.md" "$reports/retry-order-b.md"); rc=$?
ok "merged finding stops at the first cmd that proves" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "cmd: head -n 1 file.txt" && [ ! -e "$t/late-marker" ]'

calls="$t/retry-calls"; rm -f "$calls"
cat > "$reports/retry-dedupe-a.md" <<EOF
finding: duplicate cmd
where: file.txt:1
cmd: sh -c 'echo x >> "$calls"; false'
shows: hello
EOF
cat > "$reports/retry-dedupe-b.md" <<EOF
finding: duplicate cmd
where: file.txt:1
cmd: sh -c 'echo x >> "$calls"; false'
shows: hello
EOF
cat > "$reports/retry-dedupe-c.md" <<'EOF'
finding: duplicate cmd
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
out=$(cd "$repo" && "$prove" "$reports/retry-dedupe-a.md" "$reports/retry-dedupe-b.md" "$reports/retry-dedupe-c.md"); rc=$?
ok "merged finding runs each distinct cmd once" '[ $rc -eq 1 ] && [ "$(wc -l < "$calls" | tr -d " ")" -eq 1 ] && printf "%s\n" "$out" | grep -Fq "3 reports  where: file.txt:1  cmd: cat file.txt"'

# --- fixed string matching
cat > "$reports/fixed.md" <<'EOF'
finding: dot is literal
where: regex.txt:1
cmd: cat regex.txt
shows: a.b

finding: first match
where: lines.txt:1
cmd: cat lines.txt
shows: MAGIC
EOF
out=$(cd "$repo" && "$prove" "$reports/fixed.md"); rc=$?
ok "shows is a fixed string" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -qx "proven: 1" && printf "%s\n" "$out" | grep -qx "unproven: 1" && printf "%s\n" "$out" | grep -Fq -- "- dot is literal"'

# --- no-ref includes dirty, staged and untracked files; ref excludes them
repo2="$t/repo2"; mkrepo "$repo2"
printf 'gone\n' > "$repo2/gone.txt"; git -C "$repo2" add gone.txt; git -C "$repo2" commit -qm gone
rm "$repo2/gone.txt"
printf 'dirty-value\n' > "$repo2/file.txt"
printf 'untracked-value\n' > "$repo2/untracked.txt"
printf 'staged-value\n' > "$repo2/staged.txt"; git -C "$repo2" add staged.txt
cat > "$reports/dirty.md" <<'EOF'
finding: dirty file
where: file.txt:1
cmd: cat file.txt
shows: dirty-value

finding: untracked file
where: untracked.txt:1
cmd: cat untracked.txt
shows: untracked-value

finding: staged file
where: staged.txt:1
cmd: cat staged.txt
shows: staged-value

finding: deleted file
where: gone.txt:1
cmd: test ! -e gone.txt && cat file.txt
shows: dirty-value
EOF
out=$(cd "$repo2" && "$prove" "$reports/dirty.md"); rc=$?
ok "no --ref: working tree included" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -qx "proven: 4"'

cat > "$reports/ref.md" <<'EOF'
finding: dirty excluded by ref
where: file.txt:1
cmd: cat file.txt
shows: dirty-value

finding: untracked excluded by ref
where: untracked.txt:1
cmd: cat untracked.txt
shows: untracked-value

finding: staged excluded by ref
where: staged.txt:1
cmd: cat staged.txt
shows: staged-value

finding: committed included by ref
where: file.txt:1
cmd: cat file.txt
shows: hello
EOF
base2=$(git -C "$repo2" rev-parse HEAD)
out=$(cd "$repo2" && "$prove" --ref HEAD "$reports/ref.md"); rc=$?
ok "--ref: committed only" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -qx "proven: 1" && printf "%s\n" "$out" | grep -qx "unproven: 3" && printf "%s\n" "$out" | grep -Fq "committed included by ref"'
out=$(cd "$repo2" && "$prove" --ref "$base2" "$reports/basic.md"); rc=$?
ok "--ref accepts a commit sha" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "out: hello"'

# --- each command gets its own clone; real checkout untouched
cat > "$reports/isolate.md" <<EOF
finding: mutates clone
where: file.txt:1
cmd: sh -c 'printf changed > file.txt; cat file.txt | tr a-z A-Z'
shows: CHANGED

finding: sees original clone
where: file.txt:1
cmd: cat file.txt
shows: dirty-value

finding: creates clone file
where: new.txt:1
cmd: sh -c 'printf fresh > new.txt; cat new.txt | tr a-z A-Z'
shows: FRESH
EOF
out=$(cd "$repo2" && "$prove" "$reports/isolate.md"); rc=$?
ok "separate clones per command" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -qx "proven: 3"'
ok "real checkout file unchanged" '[ "$(cat "$repo2/file.txt")" = "dirty-value" ] && [ "$(cat "$repo2/untracked.txt")" = "untracked-value" ]'
ok "real checkout gets no clone files" '[ ! -e "$repo2/new.txt" ] && [ ! -e "$repo2/changed" ]'
ok "real checkout status unchanged" 'git -C "$repo2" status --porcelain | grep -q "staged.txt" && git -C "$repo2" status --porcelain | grep -q "gone.txt"'

# --- clone cannot reach the real repo: no origin remote, no hard-linked objects
cat > "$reports/remote.md" <<'EOF'
finding: clone has no origin
where: file.txt:1
cmd: sh -c 'test -z "$(git remote)" && test -z "$(git config --local --get-regexp "^remote\." || true)" && cat file.txt'
shows: hello
EOF
out=$(cd "$repo" && env -u GIT_CONFIG_COUNT -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 "$prove" "$reports/remote.md"); rc=$?
ok "clone has no origin remote" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "out: hello"'

cat > "$reports/push.md" <<'EOF'
finding: push cannot reach real repo
where: file.txt:1
cmd: sh -c 'git push -q origin HEAD:refs/heads/evil 2>/dev/null || true; cat file.txt'
shows: hello
EOF
out=$(cd "$repo" && env -u GIT_CONFIG_COUNT -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 "$prove" "$reports/push.md"); rc=$?
ok "clone push cannot create a branch in the real repo" '[ $rc -eq 1 ] && ! git -C "$repo" show-ref --verify --quiet refs/heads/evil'

cat > "$reports/links.md" <<EOF
finding: objects not hardlinked
where: file.txt:1
cmd: sh -c 'p=\$(find .git/objects -type f | head -1); test -n "\$p" && test ! -e .git/objects/info/alternates && ! [ "\$p" -ef "$repo/\$p" ] && cat file.txt'
shows: hello
EOF
out=$(cd "$repo" && "$prove" "$reports/links.md"); rc=$?
ok "clone object files are not hard-linked to the real repo" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "out: hello"'

# --- clean env, temp HOME, stdin closed
cat > "$reports/env.md" <<EOF
finding: clean env and home
where: file.txt:1
cmd: test "\$HOME" != "$HOME" && test -d "\$HOME" && test -z "\${DEVKIT_FOO:-}\${CLAUDE_X:-}\${REX_SESSION:-}\${HERDR_PANE:-}" && cat file.txt
shows: hello
EOF
out=$(cd "$repo" && DEVKIT_FOO=1 CLAUDE_X=1 REX_SESSION=x HERDR_PANE=x "$prove" "$reports/env.md"); rc=$?
ok "child HOME is temp and env vars are unset" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "out: hello"'

cat > "$reports/stdin.md" <<'EOF'
finding: stdin closed
where: file.txt:1
cmd: sh -c 'test "$(cat | wc -c | tr -d " ")" = 0 && cat file.txt'
shows: hello
EOF
out=$(cd "$repo" && printf 'junk-from-test\n' | "$prove" "$reports/stdin.md"); rc=$?
ok "stdin is closed" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "out: hello"'

# --- output goes to a file, so a leftover child does not hang us
cat > "$reports/leftover.md" <<EOF
finding: leftover child does not hang
where: file.txt:1
cmd: sh -c 'sleep 30 & echo \$! > "\$1"; cat file.txt' sh "$t/leftover.pid" # sleep-ok: report fixture, never executed by the test
shows: hello
EOF
out=$(cd "$repo" && perl -e 'alarm 8; exec @ARGV' -- "$prove" "$reports/leftover.md"); rc=$?
lpid=$(cat "$t/leftover.pid" 2>/dev/null)
ok "leftover child does not hang output" '[ $rc -eq 1 ] && printf "%s\n" "$out" | grep -Fq "out: hello"'
ok "leftover child is cleaned up" '[ -z "$lpid" ] || { n=0; while kill -0 "$lpid" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 0.05; n=$((n+1)); done; ! kill -0 "$lpid" 2>/dev/null; }' # sleep-ok: poll for killed leftover child
kill -KILL "$lpid" 2>/dev/null || true

# --- timeout applies to the whole process group
cat > "$reports/timeout.md" <<EOF
finding: hangs past timeout
where: file.txt:1
cmd: sh -c 'sleep 30 & echo \$! > "\$1"; wait' sh "$t/timeout.pid" # sleep-ok: report fixture, never executed by the test
shows: hello
EOF
out=$(cd "$repo" && perl -e 'alarm 8; exec @ARGV' -- "$prove" --timeout 1 "$reports/timeout.md"); rc=$?
tpid=$(cat "$t/timeout.pid" 2>/dev/null)
ok "timeout kills the command and leaves it unproven" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -qx "unproven: 1" && printf "%s\n" "$out" | grep -Fq -- "- hangs past timeout"'
ok "timeout kills the process group children" '[ -z "$tpid" ] || { n=0; while kill -0 "$tpid" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 0.05; n=$((n+1)); done; ! kill -0 "$tpid" 2>/dev/null; }' # sleep-ok: poll for killed timeout child
kill -KILL "$tpid" 2>/dev/null || true

# --- --out mirrors stdout and output is capped at 60 lines
out=$(cd "$repo" && "$prove" --out "$t/out.md" "$reports/basic.md"); rc=$?
ok "--out writes the same report" '[ $rc -eq 1 ] && [ -f "$t/out.md" ] && [ "$out" = "$(cat "$t/out.md")" ]'

: > "$reports/many.md"
i=0
while [ "$i" -lt 70 ]; do
  printf 'finding: bad %s\nwhere: file.txt:1\n\n' "$i" >> "$reports/many.md"
  i=$((i+1))
done
out=$(cd "$repo" && "$prove" "$reports/basic.md" "$reports/many.md"); rc=$?
ok "output capped at 60 lines, counts kept" '[ $rc -eq 1 ] && [ "$(printf "%s\n" "$out" | wc -l)" -le 60 ] && printf "%s\n" "$out" | grep -qx "proven: 1" && printf "%s\n" "$out" | grep -qx "malformed: 70" && printf "%s\n" "$out" | grep -Fq "out: hello"'

# --- exit 2 when it cannot run
(cd "$repo" && "$prove" "$t/no-such-report.md") >/dev/null 2>&1; rc=$?
ok "missing report: exit 2" '[ $rc -eq 2 ]'
(cd "$repo" && "$prove" --ref no-such-ref "$reports/basic.md") >/dev/null 2>&1; rc=$?
ok "bad --ref: exit 2" '[ $rc -eq 2 ]'
(cd "$repo" && "$prove" --timeout) >/dev/null 2>&1; rc=$?
ok "flag missing value: exit 2" '[ $rc -eq 2 ]'
(cd "$repo" && "$prove" --timeout abc "$reports/basic.md") >/dev/null 2>&1; rc=$?
ok "bad timeout value: exit 2" '[ $rc -eq 2 ]'
(cd "$repo" && "$prove") >/dev/null 2>&1; rc=$?
ok "no reports: exit 2" '[ $rc -eq 2 ]'
mkdir -p "$t/norepo"
(cd "$t/norepo" && "$prove" "$reports/basic.md") >/dev/null 2>&1; rc=$?
ok "not a git repo: exit 2" '[ $rc -eq 2 ]'

# --- INT and TERM clean up clones and children (started as background jobs)
cat > "$reports/hang.md" <<EOF
finding: hangs for signal
where: file.txt:1
cmd: sh -c 'echo \$\$ > "\$1"; pwd > "\$2"; sleep 30 & echo \$! > "\$3"; wait' sh "$t/hang.pid" "$t/hang.cwd" "$t/hang.sleep.pid" # sleep-ok: report fixture, never executed by the test
shows: hello
EOF
cd "$repo"
for sig in TERM INT; do
  rm -f "$t/hang.pid" "$t/hang.cwd" "$t/hang.sleep.pid" "$t/sig.out"
  td="$t/sig-$sig"; mkdir -p "$td"
  TMPDIR="$td" "$prove" "$reports/hang.md" >"$t/sig.out" 2>&1 &
  pp=$!
  n=0; while [ ! -s "$t/hang.sleep.pid" ] && [ "$n" -lt 100 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: wait for prove child to start
  hp=$(cat "$t/hang.pid" 2>/dev/null); sp=$(cat "$t/hang.sleep.pid" 2>/dev/null); hcwd=$(cat "$t/hang.cwd" 2>/dev/null)
  was_running=0; [ -n "$sp" ] && kill -0 "$sp" 2>/dev/null && was_running=1
  kill -"$sig" "$pp" 2>/dev/null
  wait "$pp" 2>/dev/null; src=$?
  ok "signal $sig: exits nonzero after child started" '[ "$was_running" -eq 1 ] && [ "$src" -ne 0 ]'
  n=0; while { [ -n "$hp" ] && kill -0 "$hp" 2>/dev/null; } || { [ -n "$sp" ] && kill -0 "$sp" 2>/dev/null; }; do
    [ "$n" -lt 20 ] || break
    sleep 0.05; n=$((n+1)) # sleep-ok: poll for killed signal children
  done
  ok "signal $sig: command children killed" '{ [ -z "$hp" ] || ! kill -0 "$hp" 2>/dev/null; } && { [ -z "$sp" ] || ! kill -0 "$sp" 2>/dev/null; }'
  ok "signal $sig: clone and work dir removed" '[ -n "$hcwd" ] && [ ! -d "$hcwd" ] && [ -z "$(ls -A "$td" 2>/dev/null)" ]'
  kill -KILL "$hp" "$sp" 2>/dev/null || true
done

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
