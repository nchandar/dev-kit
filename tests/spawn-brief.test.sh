#!/usr/bin/env bash
# Brief checks before launch: empty/blank or over 40 lines exits 2 with the fix; a ship brief file
# missing Goal: or Done check: warns (one ledger row) or exits 2 under DEVKIT_BRIEF_STRICT=1;
# dry-run gives the same verdict and writes no row. Usage: tests/spawn-brief.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_WORKER CLAUDE_CODE_SESSION_ID DEVKIT_TASK
unset DEVKIT_MODEL DEVKIT_SAFE DEVKIT_DRYRUN DEVKIT_MAX_WORKERS DEVKIT_MAX_LEADS DEVKIT_MAX_DEPTH DEVKIT_CHILD_WAIT DEVKIT_TIMEOUT
unset DEVKIT_VIEW DEVKIT_VIEW_KEEP DEVKIT_VIEW_NOTIFY DEVKIT_BRIEF_STRICT DEVKIT_IDLE_WAIT DEVKIT_NUDGE_WAIT GIT_CONFIG_COUNT
for i in 0 1 2 3 4 5 6 7 8 9; do unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"; done
export DEVKIT_MODE=headless DEVKIT_TIMEOUT=0 DEVKIT_VIEW=off DEVKIT_VIEW_CLOSE_DELAY=0
here=$(cd "$(dirname "$0")/.." && pwd); spawn="$here/bin/spawn"; ledger="$here/bin/ledger"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export HOME="$t/home"; mkdir -p "$HOME" "$t/b" "$t/out"
export DEVKIT_LEARN_DIR="$t/learn"
mkdir "$t/repo"; cd "$t/repo" || exit 1
git init -q -b main && echo base > f.txt
printf '/fake\n' > .gitignore
git add -A && git -c user.name=t -c user.email=t@t commit -qm init
export DEVKIT_DIR="$t/repo/.devkit"
mkdir "$t/tripwire"
export HERDR_TRIPWIRE_LOG="$t/out/herdr.log"; : > "$HERDR_TRIPWIRE_LOG"
printf '#!/usr/bin/env bash\necho "$*" >> "$HERDR_TRIPWIRE_LOG"\nexit 1\n' > "$t/tripwire/herdr"
chmod +x "$t/tripwire/herdr"; export PATH="$t/tripwire:$PATH"
T=$("$ledger" start brief-checks x); export DEVKIT_TASK=$T
TD="$DEVKIT_DIR/tasks/$T"; C="$TD/run"; E="$DEVKIT_DIR/events"
cat > "$t/fake" <<'F'
#!/usr/bin/env bash
echo "start ${FAKE_ID:-x}" >> "$DEVKIT_DIR/events"
printf 'ok %s\n\n## Checklist\n- [x] done\n' "${FAKE_ID:-x}" > "$2"
echo "end ${FAKE_ID:-x}" >> "$DEVKIT_DIR/events"
F
chmod +x "$t/fake"; export DEVKIT_FAKE="$t/fake"

rows() { awk 'END{print NR-1}' "$TD/ledger.tsv" 2>/dev/null; }
warn_rows() { awk -F'\t' 'NR>1 && $2=="spawn" && $6=="warning"{n++} END{print n+0}' "$TD/ledger.tsv" 2>/dev/null; }
starts() { if [ -f "$E" ]; then grep -c "^start $1\$" "$E" || true; else echo 0; fi; }
unchanged() { local id=$1 before=$2
  [ "$(rows)" -eq "$before" ] && [ "$(starts "$id")" -eq 0 ] &&
  [ -z "$(ls -d "$TD/run/$id"* "$TD/briefs/$id"* "$TD/handoffs/$id"* "$TD/wt/$id" "$DEVKIT_DIR"/run/slot.* 2>/dev/null)" ] &&
  [ -z "$(git branch --list "devkit/$T-$id")" ]; }

: > "$t/b/empty.md"
printf '   \n\t\n' > "$t/b/blank.md"
{ echo "route: not-a-route"; i=1; while [ $i -le 40 ]; do echo "detail $i"; i=$((i+1)); done; } > "$t/b/long.md"
{ echo 'Goal: do it'; echo 'Done check: done'; i=3; while [ $i -le 40 ]; do echo "detail $i"; i=$((i+1)); done; } > "$t/b/ok40.md"
longp=$(awk 'BEGIN{for(i=1;i<=41;i++) printf "line %d\n", i}')
printf 'Do the thing\n' > "$t/b/missboth.md"
printf 'Do it\nDone check: x\n' > "$t/b/missgoal.md"
printf 'goal: do it\nDo it\n' > "$t/b/missdone.md"
printf 'goal: do it\ndone check: x\n' > "$t/b/goodlower.md"

# --- hard refusals: exit 2, message names limit and fix, and nothing is created
before=$(rows)
"$spawn" e1 fake "$t/b/empty.md" >"$t/out/e1.out" 2>"$t/out/e1.err"; rc=$?
ok "an empty brief file exits 2" '[ $rc -eq 2 ]'
ok "empty-file error names empty/blank and the fix" 'grep -Eqi "empty|blank" "$t/out/e1.err" && grep -Eqi "write|add" "$t/out/e1.err"'
ok "empty brief leaves no slot, worktree, ledger row or run file" 'unchanged e1 "$before"'

before=$(rows)
"$spawn" b1 fake "$t/b/blank.md" >"$t/out/b1.out" 2>"$t/out/b1.err"; rc=$?
ok "a whitespace-only brief file exits 2" '[ $rc -eq 2 ]'
ok "blank-file error names the limit and fix" 'grep -Eqi "empty|blank" "$t/out/b1.err" && grep -Eqi "write|add" "$t/out/b1.err"'
ok "blank brief leaves no slot, worktree, ledger row or run file" 'unchanged b1 "$before"'

before=$(rows)
"$spawn" --prompt "" ue1 fake >"$t/out/ue1.out" 2>"$t/out/ue1.err"; rc=$?
ok "an empty --prompt exits 2 with the blank-brief error" '[ $rc -eq 2 ] && grep -Eqi "empty|blank" "$t/out/ue1.err" && ! grep -q "usage:" "$t/out/ue1.err"'
ok "empty --prompt leaves no slot, worktree, ledger row or run file" 'unchanged ue1 "$before"'

before=$(rows)
"$spawn" --prompt "  " ub1 fake >"$t/out/ub1.out" 2>"$t/out/ub1.err"; rc=$?
ok "a whitespace-only --prompt exits 2" '[ $rc -eq 2 ] && grep -Eqi "empty|blank" "$t/out/ub1.err"'
ok "blank --prompt leaves no slot, worktree, ledger row or run file" 'unchanged ub1 "$before"'

before=$(rows)
"$spawn" --worktree l1 fake "$t/b/long.md" >"$t/out/l1.out" 2>"$t/out/l1.err"; rc=$?
ok "a 41-line brief file exits 2 before launch" '[ $rc -eq 2 ]'
ok "over-limit error names 40 and the fix" 'grep -q "40" "$t/out/l1.err" && grep -Eqi "trim|shorten|fewer" "$t/out/l1.err"'
ok "over-limit brief leaves no slot, worktree, ledger row or run file" 'unchanged l1 "$before"'

before=$(rows)
"$spawn" --prompt "$longp" l2 fake >"$t/out/l2.out" 2>"$t/out/l2.err"; rc=$?
ok "a 41-line --prompt exits 2" '[ $rc -eq 2 ] && grep -q "40" "$t/out/l2.err"'
ok "over-limit --prompt leaves no slot, worktree, ledger row or run file" 'unchanged l2 "$before"'

before=$(rows)
DEVKIT_DRYRUN=1 "$spawn" ok40 fake "$t/b/ok40.md" >"$t/out/ok40.out" 2>"$t/out/ok40.err"; rc=$?
ok "a 40-line brief with both parts dry-runs cleanly" '[ $rc -eq 0 ] && ! grep -q "WARN" "$t/out/ok40.err"'
ok "clean dry run writes no ledger row or run file" 'unchanged ok40 "$before"'

before=$(rows)
DEVKIT_DRYRUN=1 "$spawn" l3 fake "$t/b/long.md" >"$t/out/l3.out" 2>"$t/out/l3.err"; rc=$?
ok "dry run refuses an over-limit brief with exit 2" '[ $rc -eq 2 ] && grep -q "40" "$t/out/l3.err"'
ok "dry-run refusal writes no ledger row or run file" 'unchanged l3 "$before"'

# --- missing Goal:/Done check: on a ship brief file warns, writes one row, still launches
before=$(warn_rows)
FAKE_ID=w1 "$spawn" w1 fake "$t/b/missboth.md" >"$t/out/w1.out" 2>"$t/out/w1.err"; rc=$?
ok "ship brief missing Goal: and Done check: warns and still launches" '[ $rc -eq 0 ] && [ "$(starts w1)" -eq 1 ] && grep -q "^done 0" "$TD/run/w1.status"'
ok "WARN names both missing parts" 'grep "WARN" "$t/out/w1.err" | grep -q "Goal:" && grep "WARN" "$t/out/w1.err" | grep -q "Done check:"'
ok "missing-part warning writes exactly one ledger row" '[ "$(( $(warn_rows) - before ))" -eq 1 ] && grep -q "w1 brief-warning" "$TD/ledger.tsv"'

before=$(warn_rows)
FAKE_ID=w2 "$spawn" w2 fake "$t/b/missgoal.md" >"$t/out/w2.out" 2>"$t/out/w2.err"; rc=$?
ok "missing Goal: only warns about Goal:" '[ $rc -eq 0 ] && grep "WARN" "$t/out/w2.err" | grep -q "Goal:" && ! grep "WARN" "$t/out/w2.err" | grep -q "Done check:"'
ok "single missing part writes one warning row" '[ "$(( $(warn_rows) - before ))" -eq 1 ]'

before=$(warn_rows)
FAKE_ID=w3 "$spawn" w3 fake "$t/b/missdone.md" >"$t/out/w3.out" 2>"$t/out/w3.err"; rc=$?
ok "lowercase goal: counts, so only Done check: warns" '[ $rc -eq 0 ] && grep "WARN" "$t/out/w3.err" | grep -q "Done check:" && ! grep "WARN" "$t/out/w3.err" | grep -q "Goal:"'
ok "missing Done check: writes one warning row" '[ "$(( $(warn_rows) - before ))" -eq 1 ]'

before=$(warn_rows)
FAKE_ID=g1 "$spawn" g1 fake "$t/b/goodlower.md" >"$t/out/g1.out" 2>"$t/out/g1.err"; rc=$?
ok "lowercase goal: and done check: pass with no warning" '[ $rc -eq 0 ] && ! grep -q "WARN" "$t/out/g1.err" && [ "$(( $(warn_rows) - before ))" -eq 0 ]'

before=$(warn_rows)
FAKE_ID=pi "$spawn" --prompt "do the thing" pi fake >"$t/out/pi.out" 2>"$t/out/pi.err"; rc=$?
ok "--prompt text gets no missing-part warning" '[ $rc -eq 0 ] && [ "$(starts pi)" -eq 1 ] && ! grep -q "WARN" "$t/out/pi.err" && [ "$(( $(warn_rows) - before ))" -eq 0 ]'

before=$(warn_rows)
FAKE_ID=sc "$spawn" --shape scout sc fake "$t/b/missboth.md" >"$t/out/sc.out" 2>"$t/out/sc.err"; rc=$?
ok "a scout brief file gets no missing-part warning" '[ $rc -eq 0 ] && [ "$(starts sc)" -eq 1 ] && ! grep -q "WARN" "$t/out/sc.err" && [ "$(( $(warn_rows) - before ))" -eq 0 ]'

# --- DEVKIT_BRIEF_STRICT=1 refuses missing parts before any side effect
before=$(rows)
DEVKIT_BRIEF_STRICT=1 "$spawn" s1 fake "$t/b/missboth.md" >"$t/out/s1.out" 2>"$t/out/s1.err"; rc=$?
ok "DEVKIT_BRIEF_STRICT=1 turns missing parts into exit 2" '[ $rc -eq 2 ]'
ok "strict error names the missing parts and the fix" 'grep -q "Goal:" "$t/out/s1.err" && grep -q "Done check:" "$t/out/s1.err" && grep -Eqi "add|fix" "$t/out/s1.err"'
ok "strict refusal leaves no slot, worktree, ledger row or run file" 'unchanged s1 "$before"'

before=$(rows)
DEVKIT_DRYRUN=1 DEVKIT_BRIEF_STRICT=1 "$spawn" s2 fake "$t/b/missboth.md" >"$t/out/s2.out" 2>"$t/out/s2.err"; rc=$?
ok "dry run strict gives the same exit 2 verdict" '[ $rc -eq 2 ] && grep -q "Goal:" "$t/out/s2.err"'
ok "strict dry run writes no ledger row or run file" 'unchanged s2 "$before"'

before=$(warn_rows)
DEVKIT_BRIEF_STRICT=1 FAKE_ID=sv "$spawn" sv fake "$t/b/goodlower.md" >"$t/out/sv.out" 2>"$t/out/sv.err"; rc=$?
ok "strict launches a complete ship brief" '[ $rc -eq 0 ] && ! grep -q "WARN" "$t/out/sv.err" && [ "$(( $(warn_rows) - before ))" -eq 0 ]'

before=$(warn_rows)
DEVKIT_BRIEF_STRICT=1 FAKE_ID=ss "$spawn" --shape scout ss fake "$t/b/missboth.md" >"$t/out/ss.out" 2>"$t/out/ss.err"; rc=$?
ok "strict leaves scout brief files alone" '[ $rc -eq 0 ] && ! grep -q "WARN" "$t/out/ss.err" && [ "$(( $(warn_rows) - before ))" -eq 0 ]'

# --- dry run warns the same way but writes no ledger row
before=$(rows); beforew=$(warn_rows)
DEVKIT_DRYRUN=1 "$spawn" dw1 fake "$t/b/missboth.md" >"$t/out/dw1.out" 2>"$t/out/dw1.err"; rc=$?
ok "dry run prints the same missing-part WARN" '[ $rc -eq 0 ] && grep -q "WARN" "$t/out/dw1.err" && grep -q "Goal:" "$t/out/dw1.err" && grep -q "Done check:" "$t/out/dw1.err"'
ok "dry run warning writes no ledger row or run file" '[ "$(rows)" -eq "$before" ] && [ "$(warn_rows)" -eq "$beforew" ] && unchanged dw1 "$before"'

ok "no call escaped to the tripwire herdr" '[ ! -s "$HERDR_TRIPWIRE_LOG" ]'
ok "no claim or slot is left behind" '[ -z "$(ls -d "$C"/*.claim "$DEVKIT_DIR"/run/slot.* 2>/dev/null)" ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
