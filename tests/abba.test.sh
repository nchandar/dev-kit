#!/usr/bin/env bash
# Tests for bin/abba. Usage: tests/abba.test.sh
set -u
here=$(cd "$(dirname "$0")/.." && pwd); abba="$here/bin/abba"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
real_home=$HOME
export HOME="$t/home"; mkdir -p "$HOME"
export TMPDIR="$t/tmp"; mkdir -p "$TMPDIR"
cd "$t" || exit 1

# --- fixed-number statistics via the hidden --stats-file seam (no timing noise)
cat > "$t/slower" <<'EOF'
A 1.0
A 1.1
A 0.9
A 1.05
A 0.95
A 1.0
B 1.5
B 1.6
B 1.4
B 1.55
B 1.45
B 1.5
EOF
out=$("$abba" --stats-file "$t/slower" 2>&1); rc=$?
ok "slower beyond limit: exit 1" '[ $rc -eq 1 ]'
ok "slower: A median, min, max, runs" 'echo "$out" | grep -q "^A median 1.000000 min 0.900000 max 1.100000 runs 6$"'
ok "slower: B median, min, max, runs" 'echo "$out" | grep -q "^B median 1.500000 min 1.400000 max 1.600000 runs 6$"'
ok "slower: percent change of medians" 'echo "$out" | grep -q "change B vs A: +50.00%"'
ok "slower: load average printed" 'echo "$out" | grep -q "^load average: "'
ok "slower: verdict slower" 'echo "$out" | grep -q "^verdict: slower$"'

cat > "$t/within" <<'EOF'
A 0.99
A 1.0
A 1.01
A 0.99
A 1.0
A 1.01
B 1.04
B 1.05
B 1.06
B 1.04
B 1.05
B 1.06
EOF
out=$("$abba" --stats-file "$t/within" 2>&1); rc=$?
ok "slower within default limit: exit 0, still reported slower" '[ $rc -eq 0 ] && echo "$out" | grep -q "^verdict: slower$" && echo "$out" | grep -q "change B vs A: +5.00%"'
"$abba" --stats-file "$t/within" --max-slowdown 4 >/dev/null 2>&1; rc=$?
ok "--max-slowdown 4: +5% slows past the limit, exit 1" '[ $rc -eq 1 ]'
"$abba" --stats-file "$t/within" --max-slowdown 5 >/dev/null 2>&1; rc=$?
ok "--max-slowdown 5: +5% is not more than the limit, exit 0" '[ $rc -eq 0 ]'

cat > "$t/overlap" <<'EOF'
A 1.0
A 1.1
A 1.2
A 1.3
A 1.4
A 1.5
B 1.0
B 1.2
B 1.4
B 1.6
B 1.8
B 2.0
EOF
out=$("$abba" --stats-file "$t/overlap" 2>&1); rc=$?
ok "overlapping spread: +20% is no measurable difference, exit 0" '[ $rc -eq 0 ] && echo "$out" | grep -q "change B vs A: +20.00%" && echo "$out" | grep -q "^verdict: no measurable difference$"'

cat > "$t/faster" <<'EOF'
A 1.9
A 2.0
A 2.1
A 1.95
A 2.05
A 2.0
B 0.9
B 1.0
B 1.1
B 0.95
B 1.05
B 1.0
EOF
out=$("$abba" --stats-file "$t/faster" 2>&1); rc=$?
ok "B faster: exit 0, verdict faster, -50%" '[ $rc -eq 0 ] && echo "$out" | grep -q "^verdict: faster$" && echo "$out" | grep -q "change B vs A: -50.00%"'

cat > "$t/even" <<'EOF'
A 1
A 2
A 3
A 4
B 4
B 5
B 6
B 7
EOF
out=$("$abba" --stats-file "$t/even" 2>&1); rc=$?
ok "even count: median averages the middle two, runs 4, +120%, exit 1" '[ $rc -eq 1 ] && echo "$out" | grep -q "^A median 2.500000 min 1.000000 max 4.000000 runs 4$" && echo "$out" | grep -q "^B median 5.500000 min 4.000000 max 7.000000 runs 4$" && echo "$out" | grep -q "change B vs A: +120.00%"'

# --- live scratch repo: clones, working-tree state, order, failures, signals
repo="$t/repo"; mkdir -p "$repo"; cd "$repo" || exit 1
git init -q -b main
printf 'old\n' > ver
git add ver
git -c user.name=t -c user.email=t@example.com commit -q -m base
base=$(git rev-parse HEAD)

marker="$t/default.order"
out=$("$abba" --max-slowdown 100000 --base "$base" -- sh -c 'echo "${PWD##*/}" >> "$1"' _ "$marker" 2>&1); rc=$?
ok "default pairs: exit 0 with a huge limit" '[ $rc -eq 0 ]'
ok "default 6 pairs: 2 warm-ups then 12 timed runs in ABBA order" '[ "$(tr "\n" " " < "$marker")" = "A B A B B A A B B A A B B A " ]'
ok "successful run removes the clones" '[ -z "$(ls -A "$TMPDIR")" ]'

printf 'new\n' > ver
printf 'extra\n' > extra.txt
before=$(git status --porcelain)
order="$t/order"
out=$("$abba" --pairs 3 --base "$base" -- sh -c 'echo "${PWD##*/} $HOME" >> "$1"; if [ "$(cat ver)" = new ] && [ -f extra.txt ]; then sleep 0.2; else sleep 0.5; fi' _ "$order" 2>&1); rc=$? # sleep-ok: large side gap so the speed verdict does not depend on machine load
ok "e2e: uncommitted and untracked files reach B, so B is faster" '[ $rc -eq 0 ] && echo "$out" | grep -q "^verdict: faster$"'
ok "e2e: warm-up order A B then timed ABBA ABBA" '[ "$(awk "{print \$1}" "$order" | tr "\n" " ")" = "A B A B B A A B " ]'
homes=$(awk '{print $2}' "$order" | sort -u)
ok "e2e: HOME is a temp dir, never the real HOME" '[ -n "$homes" ] && ! printf "%s\n" "$homes" | grep -qx "$real_home" && ! printf "%s\n" "$homes" | grep -v "^$t/tmp/" | grep -q .'
after=$(git status --porcelain)
ok "e2e: real checkout untouched (status, HEAD, files)" '[ "$before" = "$after" ] && [ "$(git rev-parse HEAD)" = "$base" ] && [ "$(cat ver)" = new ] && [ "$(cat extra.txt)" = extra ]'

tmp_fail="$t/tmp-fail"; mkdir -p "$tmp_fail"
err="$t/failB.err"
out=$(TMPDIR="$tmp_fail" "$abba" --base "$base" -- sh -c 'if [ "$(cat ver)" = new ]; then echo "B boom" >&2; exit 7; fi; echo "A ok"' 2>"$err"); rc=$?
log=$(sed -n 's/.*log: //p' "$err" | head -1)
ok "failed B run: exit 2" '[ $rc -eq 2 ]'
ok "failed B run: names side B and its existing log" 'grep -q "side B" "$err" && [ -n "$log" ] && [ -f "$log" ] && grep -q "B boom" "$log"'

err="$t/failA.err"
out=$(TMPDIR="$tmp_fail" "$abba" --base "$base" -- sh -c 'if [ "$(cat ver)" = old ]; then echo "A boom" >&2; exit 9; fi' 2>"$err"); rc=$?
logA=$(sed -n 's/.*log: //p' "$err" | head -1)
ok "failed A run: exit 2, names side A and its existing log" '[ $rc -eq 2 ] && grep -q "side A" "$err" && [ -n "$logA" ] && [ -f "$logA" ] && grep -q "A boom" "$logA"'

signal_case() { # name SIG
  name=$1; sig=$2; td="$t/tmp-$name"; mkdir -p "$td"; pf="$t/$name.pids"; rm -f "$pf"
  TMPDIR="$td" perl -e '$SIG{INT}="DEFAULT"; $SIG{TERM}="DEFAULT"; exec @ARGV' "$abba" --pairs 1 --base "$base" -- sh -c 'p=$$; sleep 30 & printf "%s\n%s\n" "$p" $! > "$1.tmp" && mv "$1.tmp" "$1"; wait' _ "$pf" > "$t/$name.out" 2>&1 & # sleep-ok: long kill target for the signal case
  apid=$!
  n=0; while [ ! -s "$pf" ] && [ "$n" -lt 200 ]; do n=$((n+1)); sleep 0.05; done # sleep-ok: bounded poll for the abba child to start
  ok "$name: clones exist before the signal" 'ls -d "$td"/*/A >/dev/null 2>&1 && ls -d "$td"/*/B >/dev/null 2>&1'
  kill -s "$sig" "$apid"
  wait "$apid" 2>/dev/null; rc=$?
  ok "$name: abba exits non-zero" '[ $rc -ne 0 ]'
  ok "$name: clones removed (temp dir empty)" '[ -z "$(ls -A "$td")" ]'
  pids=$(cat "$pf" 2>/dev/null)
  gone=1
  for p in $pids; do
    n=0; while kill -0 "$p" 2>/dev/null && [ "$n" -lt 100 ]; do n=$((n+1)); sleep 0.05; done # sleep-ok: bounded wait for the signalled child to disappear
    kill -0 "$p" 2>/dev/null && gone=0
  done
  ok "$name: child and grandchild stopped" '[ $gone -eq 1 ] && [ "$(printf "%s\n" "$pids" | grep -c .)" -ge 2 ]'
}
signal_case INT INT
signal_case TERM TERM

# --- --base resolves in the real repo, from another branch; clones have no remote
brepo="$t/base-repo"; mkdir -p "$brepo"; cd "$brepo" || exit 1
git init -q -b main
printf 'old\n' > ver
git add ver
git -c user.name=t -c user.email=t@example.com commit -q -m one
first=$(git rev-parse HEAD)
printf 'new\n' > ver
git add ver
git -c user.name=t -c user.email=t@example.com commit -q -m two
git tag v1 "$first"
git checkout -q -b target
printf 'target\n' > ver
git add ver
git -c user.name=t -c user.email=t@example.com commit -q -m three

base_case() { # name base want_a want_b
  local name=$1 ref=$2 want_a=$3 want_b=$4 marker="$t/base-$1.marker"
  "$abba" --pairs 1 --max-slowdown 100000 --base "$ref" -- sh -c 'echo "${PWD##*/} $(cat ver)" >> "$1"' _ "$marker" >/dev/null 2>&1; local rc=$?
  ok "--base $name from another branch: exit 0, A=$want_a B=$want_b" '[ $rc -eq 0 ] && [ "$(sort -u "$marker" | tr "\n" " ")" = "A '"$want_a"' B '"$want_b"' " ]'
}
base_case "branch~1" "main~1" old target
base_case "tag" "v1" old target
base_case "commit id" "$first" old target
base_case "branch" "main" new target

remotes="$t/remotes.marker"
"$abba" --pairs 1 --max-slowdown 100000 --base "$first" -- sh -c 'r=$(git config --local --get-regexp "^remote[.]"); echo "${PWD##*/} ${r:-none}" >> "$1"' _ "$remotes" >/dev/null 2>&1; rc=$?
ok "clones have no remote: A and B local config report none" '[ $rc -eq 0 ] && [ "$(sort -u "$remotes" | tr "\n" " ")" = "A none B none " ]'

# --- too few runs cannot show a difference, whatever the numbers say
printf 'A 1.0\nA 1.0\nB 2.0\nB 2.0\n' > "$t/few"
out=$("$abba" --stats-file "$t/few" 2>&1); rc=$?
ok "two runs per side: no measurable difference, exit 0" '[ $rc -eq 0 ] && echo "$out" | grep -q "verdict: no measurable difference"'

# --- run from a subdirectory: CMD starts in the same subdirectory of each clone; an untracked dir may start with a dash
sd="$t/subrepo"; mkdir -p "$sd/sub" "$sd/-d"; git -C "$sd" init -q; git -C "$sd" config user.name t; git -C "$sd" config user.email t@example.com
printf '#!/bin/sh\necho ok\n' > "$sd/sub/bench.sh"; chmod +x "$sd/sub/bench.sh"; git -C "$sd" add sub; git -C "$sd" commit -qm init; echo x > "$sd/-d/y"
( cd "$sd/sub" && "$abba" --pairs 1 --base HEAD -- ./bench.sh ) >/dev/null 2>&1; rc=$?
ok "a command relative to the caller's subdirectory runs" '[ $rc -eq 0 ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
