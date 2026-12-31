#!/usr/bin/env bash
# Fixture tests for bin/check-doc. Usage: tests/check-doc.test.sh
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
run_in() { local d=$1; shift; out=$(cd "$d" && "$doc" "$@" 2>&1); rc=$?; }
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
expect "unknown subcommand exits 2" 2 bogus "$t/x"
expect "plan without file exits 2" 2 plan
expect "plan with extra arg exits 2" 2 plan "$t/x" extra
expect "install-hook with extra arg exits 2" 2 install-hook extra
expect_msg "missing file exits 2" 2 "cannot read" plan "$t/nope.json"
mkdir -p "$t/adir"
expect_msg "directory exits 2" 2 "cannot read" spec "$t/adir"

# --- plan
cat > "$t/plan.json" <<'EOF'
[
  {"id":"a","goal":"first","check":"true","depends":[]},
  {"id":"b","goal":"second","check":"true","depends":["a"]},
  {"id":"c","goal":"third","check":"true","depends":["a","b"]}
]
EOF
expect "valid plan passes" 0 plan "$t/plan.json"
cp "$t/plan.json" "$t/p.json"

plan_case() { printf '%s\n' "$1" > "$t/p.json"; }
plan_case '{"id":"a","goal":"g","check":"c","depends":[]}'
expect_msg "plan must be a top-level array" 1 "array" plan "$t/p.json"
plan_case '['
expect_msg "malformed JSON fails with a fix" 1 "JSON" plan "$t/p.json"
plan_case '[{"goal":"g","check":"c","depends":[]}]'
expect_msg "plan item without id fails" 1 "id" plan "$t/p.json"
plan_case '[{"id":"a","goal":"  ","check":"c","depends":[]}]'
expect_msg "plan item with blank goal fails" 1 "goal" plan "$t/p.json"
plan_case '[{"id":"a","goal":"g","depends":[]}]'
expect_msg "plan item without check fails" 1 "check" plan "$t/p.json"
plan_case '[{"id":"a","goal":"g","check":"c","depends":"b"}]'
expect_msg "depends must be an array" 1 "depends" plan "$t/p.json"
plan_case '[{"id":"a","goal":"g","check":"c","depends":[1]}]'
expect_msg "depends entries must be strings" 1 "depends" plan "$t/p.json"
plan_case '[{"id":"a","goal":"g","check":"c","depends":[]},{"id":"a","goal":"g2","check":"c2","depends":[]}]'
expect_msg "duplicate ids fail" 1 "duplicate" plan "$t/p.json"
plan_case '[{"id":"a","goal":"g","check":"c","depends":["zz"]}]'
expect_msg "unknown depends fails" 1 "zz" plan "$t/p.json"
plan_case '[{"id":"a","goal":"g","check":"c","depends":["a"]}]'
expect_msg "self cycle fails" 1 "cycle" plan "$t/p.json"
plan_case '[{"id":"a","goal":"g","check":"c","depends":["b"]},{"id":"b","goal":"g","check":"c","depends":["a"]}]'
expect_msg "two-node cycle fails" 1 "cycle" plan "$t/p.json"
plan_case '[{"id":"a","goal":"g","check":"c","depends":[]},{"id":"a","goal":"g","check":"c","depends":[]},{"id":"b","goal":"","check":"c","depends":[]}]'
run plan "$t/p.json"
n=$(printf '%s\n' "$out" | grep -c '^FAIL ')
ok "plan prints one line per problem" '[ "$rc" -eq 1 ] && [ "$n" -eq 2 ]'

nopy="$t/nopy"; mkdir -p "$nopy"
for tool in bash env dirname basename cat grep awk sed tr wc; do
  p=$(command -v "$tool" 2>/dev/null) || continue
  case $p in /*) ln -sf "$p" "$nopy/$tool" ;; esac
done
out=$(PATH="$nopy" "$doc" plan "$t/plan.json" 2>&1); rc=$?
ok "missing python3 exits 2 and says so" '[ "$rc" -eq 2 ] && printf "%s\n" "$out" | grep -qi python3'

# --- spec
cat > "$t/good-spec.md" <<'EOF'
# spec
Goal: do the thing.
## Non-goals
- other things
## Requirements
- requirement one
## Acceptance
- check one passes
EOF
expect "valid spec passes" 0 spec "$t/good-spec.md"
{ awk 'BEGIN{for(i=1;i<=35;i++) print "line " i}'; printf '# spec\nGoal: g\nNon-goals: n\nRequirements: r\nAcceptance: a\n'; } > "$t/spec40.md"
expect "spec at 40 lines passes" 0 spec "$t/spec40.md"
{ awk 'BEGIN{for(i=1;i<=36;i++) print "line " i}'; printf '# spec\nGoal: g\nNon-goals: n\nRequirements: r\nAcceptance: a\n'; } > "$t/spec41.md"
expect_msg "spec over 40 lines fails" 1 "40" spec "$t/spec41.md"
printf '# spec\nNon-goals: n\nRequirements: r\nAcceptance: a\n' > "$t/s.md"
expect_msg "spec without goal fails" 1 "goal" spec "$t/s.md"
printf '# spec\nGoal: g\nRequirements: r\nAcceptance: a\n' > "$t/s.md"
expect_msg "spec without non-goals fails" 1 "non-goals" spec "$t/s.md"
printf '# spec\nGoal: g\nNon-goals: n\nAcceptance: a\n' > "$t/s.md"
expect_msg "spec without requirements fails" 1 "requirements" spec "$t/s.md"
printf '# spec\nGoal: g\nNon-goals: n\nRequirements: r\n' > "$t/s.md"
expect_msg "spec without acceptance fails" 1 "acceptance" spec "$t/s.md"
mkdir -p "$t/dash"
printf '# spec\nGoal: g\nNon-goals: n\nRequirements: r\nAcceptance: a\n' > "$t/dash/-s.md"
out=$(cd "$t/dash" && "$doc" spec -s.md 2>&1); rc=$?
ok "spec file named -s.md passes" '[ "$rc" -eq 0 ] && [ -z "$out" ]'
out=$(cd "$t/dash" && "$doc" spec ./-s.md 2>&1); rc=$?
ok "spec file named ./-s.md still passes" '[ "$rc" -eq 0 ]'

# --- report
mkreport() { # file extra-answer-line evidence-line open-heading
  local f=$1 extra=${2:-} ev=${3:-} oh=${4:-"## Open questions"}
  { printf '# R\n\n## Question\nQ?\n\n## Answer\n- line one\n- line two\n'
    [ -n "$extra" ] && printf '%s\n' "$extra"
    printf '\n## Evidence\n%s\n\n## Options\n- a\n\n## Recommendation\n- pick a\n\n%s\n- none\n\n## Build handoff\n- scope\n' "$ev" "$oh"
  } > "$f"
}
mkreport "$t/r.md" "" "- bin/check-doc:12 shows it"
expect "report with file:line evidence passes" 0 report "$t/r.md"
mkreport "$t/r.md" "" "- see https://example.com/doc"
expect "report with URL evidence passes" 0 report "$t/r.md"
mkreport "$t/r.md" "" "- tests/run-all.sh passed"
expect "report with command evidence passes" 0 report "$t/r.md"
mkreport "$t/r.md" "" "- I am confident"
expect_msg "report evidence without file:line, URL or command fails" 1 "evidence" report "$t/r.md"
mkreport "$t/r.md" "- line three" "- bin/check-doc:12"
expect "report answer at 3 non-blank lines passes" 0 report "$t/r.md"
mkreport "$t/r.md" "- line three

" "- bin/check-doc:12"
expect "blank answer lines do not count" 0 report "$t/r.md"
mkreport "$t/r.md" "- line three
- line four" "- bin/check-doc:12"
expect_msg "report answer over 3 non-blank lines fails" 1 "answer" report "$t/r.md"
mkreport "$t/r.md" '```
code
```' "- bin/check-doc:12"
expect_msg "code fence lines count toward the 3 answer lines" 1 "answer" report "$t/r.md"
mkreport "$t/r.md" "" "- bin/check-doc:12" "## Open Questions"
expect "report heading case is flexible" 0 report "$t/r.md"
mkreport "$t/r.md" "" "- bin/check-doc:12"
sed 's/^## Options$/## Option/' "$t/r.md" > "$t/r2.md"
expect_msg "report without options heading fails" 1 "Options" report "$t/r2.md"
mkreport "$t/r.md" "" "- bin/check-doc:12"
sed 's/^## Build handoff$/## Handoff/' "$t/r.md" > "$t/r2.md"
expect_msg "report without Build handoff heading fails" 1 "Build handoff" report "$t/r2.md"
mkreport "$t/dash/-" "" "- bin/check-doc:12"
out=$(cd "$t/dash" && "$doc" report - </dev/null 2>&1); rc=$?
ok "report file named - is read from disk, not stdin" '[ "$rc" -eq 0 ]'
mkreport "$t/dash/-r.md" "" "- bin/check-doc:12"
out=$(cd "$t/dash" && "$doc" report -r.md </dev/null 2>&1); rc=$?
ok "report file named -r.md passes" '[ "$rc" -eq 0 ]'

# --- commit
badtypes=""
for ty in feat fix docs refactor test chore perf build ci style merge revert; do
  printf '%s: do the thing\n' "$ty" > "$t/msg"; run commit "$t/msg"; [ "$rc" -eq 0 ] || badtypes="$badtypes $ty"
  printf '%s(scope): do the thing\n' "$ty" > "$t/msg"; run commit "$t/msg"; [ "$rc" -eq 0 ] || badtypes="$badtypes $ty-scoped"
done
ok "all 12 types pass plain and scoped" '[ -z "$badtypes" ]'
printf 'feat(api)!: drop x\n' > "$t/msg"; expect "breaking-change subject with scope passes" 0 commit "$t/msg"
printf 'feat!: drop x\n' > "$t/msg"; expect "breaking-change subject without scope passes" 0 commit "$t/msg"
printf 'fix!: drop x\n' > "$t/msg"; expect "breaking-change subject with another type passes" 0 commit "$t/msg"
printf 'feat!!: x\n' > "$t/msg"; expect_msg "double bang fails" 1 "subject" commit "$t/msg"
printf 'feat !: x\n' > "$t/msg"; expect_msg "space before bang fails" 1 "subject" commit "$t/msg"
printf 'feat(api)!!: x\n' > "$t/msg"; expect_msg "scoped double bang fails" 1 "subject" commit "$t/msg"
printf 'feat(api) !: x\n' > "$t/msg"; expect_msg "space before scoped bang fails" 1 "subject" commit "$t/msg"
printf 'feat!: \n' > "$t/msg"; expect_msg "breaking-change subject without text fails" 1 "subject" commit "$t/msg"
printf 'feat!:x\n' > "$t/msg"; expect_msg "breaking-change subject without space after colon fails" 1 "subject" commit "$t/msg"
printf 'Merge pull request #55 from nchandar/fix\n' > "$t/msg"; expect "Merge subject passes" 0 commit "$t/msg"
printf 'Revert "feat: do the thing"\n' > "$t/msg"; expect "Revert subject passes" 0 commit "$t/msg"
printf 'feature: do the thing\n' > "$t/msg"; expect_msg "unknown type fails" 1 "subject" commit "$t/msg"
printf 'feat do the thing\n' > "$t/msg"; expect_msg "subject without colon fails" 1 "subject" commit "$t/msg"
printf 'feat: \n' > "$t/msg"; expect_msg "subject without text fails" 1 "subject" commit "$t/msg"
printf 'feat(): x\n' > "$t/msg"; expect_msg "empty scope fails" 1 "subject" commit "$t/msg"
printf 'feat:x\n' > "$t/msg"; expect_msg "subject without space after colon fails" 1 "subject" commit "$t/msg"
printf '# only a comment\n\n' > "$t/msg"; expect_msg "message without a subject fails" 1 "subject" commit "$t/msg"
printf '# Please enter\n\nfeat: good\n' > "$t/msg"; expect "comment lines are ignored" 0 commit "$t/msg"
printf 'feat: good\n# Co-Authored-By: Claude <x@example.com>\n' > "$t/msg"
expect "commented AI credit is ignored" 0 commit "$t/msg"
printf 'feat: good\n\n # Co-Authored-By: Claude <x@example.com>\n' > "$t/msg"
expect_msg "indented # Co-Authored-By is not a comment and is rejected" 1 "Co-Authored-By" commit "$t/msg"
printf 'feat: good\n\n\t# Generated with OpenAI\n' > "$t/msg"
expect_msg "tab-indented # Generated with is not a comment and is rejected" 1 "Generated with" commit "$t/msg"
printf 'feat: good\n\n # Generated with OpenAI\n' > "$t/msg"
expect_msg "space-indented # Generated with is rejected" 1 "Generated with" commit "$t/msg"
printf 'feat: good\n\n  ## Co-Authored-By: Claude <x@example.com>\n' > "$t/msg"
expect_msg "indented double-hash Co-Authored-By is rejected" 1 "Co-Authored-By" commit "$t/msg"
printf 'feat: good\n# ------------------------ >8 ------------------------\nCo-Authored-By: Claude <x@example.com>\nGenerated with OpenAI\n' > "$t/msg"
expect "lines after the scissors line are ignored" 0 commit "$t/msg"
printf 'feat: good\n # ------------------------ >8 ------------------------\nCo-Authored-By: Claude <x@example.com>\n' > "$t/msg"
expect_msg "indented scissors line does not hide an AI credit" 1 "Co-Authored-By" commit "$t/msg"
printf 'feat: good\n\nCo-Authored-By: Jane Doe <jane@example.com>\n' > "$t/msg"
expect "a human co-author passes" 0 commit "$t/msg"
printf 'feat: good\n\nGenerated with care\n' > "$t/msg"
expect "Generated with without an AI name passes" 0 commit "$t/msg"
badnames=""
for name in Claude Anthropic OpenAI Codex OpenCode ChatGPT Copilot Gemini DeepSeek; do
  printf 'feat: good\n\nCo-Authored-By: %s <x@example.com>\n' "$name" > "$t/msg"
  run commit "$t/msg"; [ "$rc" -eq 1 ] || badnames="$badnames $name"
done
ok "Co-Authored-By naming any listed AI is rejected" '[ -z "$badnames" ]'
badnames=""
for name in Claude Anthropic OpenAI Codex OpenCode ChatGPT Copilot Gemini DeepSeek; do
  printf 'feat: good\n\nGenerated with %s\n' "$name" > "$t/msg"
  run commit "$t/msg"; [ "$rc" -eq 1 ] || badnames="$badnames $name"
done
ok "Generated with naming any listed AI is rejected" '[ -z "$badnames" ]'
printf 'feat: good\n\nco-authored-by: claude <x@example.com>\n' > "$t/msg"
expect_msg "AI credit match is case-insensitive and names the fix" 1 "remove" commit "$t/msg"
printf 'feat: good\n\nCo-Authored-By: Claude <x@example.com>\nGenerated with OpenAI\n' > "$t/msg"
run commit "$t/msg"
n=$(printf '%s\n' "$out" | grep -c '^FAIL ')
ok "commit prints one line per problem" '[ "$rc" -eq 1 ] && [ "$n" -eq 2 ]'

ref=main
git -C "$here" rev-parse --verify -q "$ref" >/dev/null || ref=origin/main
git -C "$here" rev-parse --verify -q "$ref" >/dev/null || ref=HEAD # a clone without remotes has neither
badsub=""; n=0
while IFS= read -r s; do
  [ -n "$s" ] || continue
  n=$((n+1))
  printf '%s\n' "$s" > "$t/msg"
  run commit "$t/msg"
  [ "$rc" -eq 0 ] || badsub="$badsub $s"
done < <(git -C "$here" log -30 --format=%s "$ref" 2>/dev/null)
if [ "$n" -ge 30 ] && [ -z "$badsub" ]; then pass=$((pass+1)); echo "ok   last 30 commit subjects on main pass"
else fail=$((fail+1)); echo "FAIL last 30 commit subjects on main pass (checked $n) $badsub"; fi

# --- install-hook
repo="$t/repo"; mkdir -p "$repo"; git -C "$repo" init -q
run_in "$repo" install-hook
ok "install-hook writes an executable commit-msg hook" '[ "$rc" -eq 0 ] && [ -x "$repo/.git/hooks/commit-msg" ]'
git -C "$repo" config user.name t; git -C "$repo" config user.email t@t
echo hi > "$repo/f.txt"; git -C "$repo" add f.txt
git -C "$repo" commit -qm "feat: good" >/dev/null 2>&1; rc_good=$?
out=$(git -C "$repo" commit --allow-empty -m "bad subject" 2>&1); rc_bad=$?
out_ai=$(git -C "$repo" commit --allow-empty -m "feat: good" -m "Co-Authored-By: Claude <x@example.com>" 2>&1); rc_ai=$?
count=$(git -C "$repo" rev-list --count HEAD 2>/dev/null || echo 0)
ok "installed hook accepts a good commit and blocks bad or AI-credited ones" \
  '[ "$rc_good" -eq 0 ] && [ "$rc_bad" -ne 0 ] && [ "$rc_ai" -ne 0 ] && [ "$count" -eq 1 ] && printf "%s\n" "$out" | grep -q "subject"'

repo2="$t/repo2"; mkdir -p "$repo2/.git/hooks"; git -C "$repo2" init -q
printf '#!/bin/sh\necho sentinel\n' > "$repo2/.git/hooks/commit-msg"
chmod 755 "$repo2/.git/hooks/commit-msg"
before=$(cat "$repo2/.git/hooks/commit-msg")
run_in "$repo2" install-hook
after=$(cat "$repo2/.git/hooks/commit-msg")
ok "existing commit-msg hook is untouched, reported and exits 1" \
  '[ "$rc" -eq 1 ] && [ "$before" = "$after" ] && printf "%s\n" "$out" | grep -q "exist"'

notgit="$t/notgit"; mkdir -p "$notgit"
run_in "$notgit" install-hook
ok "install-hook outside a git repo exits 2" '[ "$rc" -eq 2 ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
