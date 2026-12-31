#!/usr/bin/env bash
# A reviewer on the author's model misses its own mistakes: --reviews WHO refuses a
# same-cli same-model spawn before any side effect, unless --same-model-ok gives a reason;
# every spawn records its cli and model in <task>/run/<id>.model. Usage: tests/spawn-reviewer.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_WORKER CLAUDE_CODE_SESSION_ID DEVKIT_TASK
unset DEVKIT_MODEL DEVKIT_SAFE DEVKIT_DRYRUN DEVKIT_MAX_WORKERS DEVKIT_MAX_LEADS DEVKIT_MAX_DEPTH DEVKIT_CHILD_WAIT DEVKIT_TIMEOUT
unset DEVKIT_VIEW DEVKIT_VIEW_KEEP DEVKIT_VIEW_NOTIFY DEVKIT_BRIEF_STRICT DEVKIT_IDLE_WAIT DEVKIT_NUDGE_WAIT DEVKIT_SETTINGS GIT_CONFIG_COUNT
for i in 0 1 2 3 4 5 6 7 8 9; do unset "GIT_CONFIG_KEY_$i" "GIT_CONFIG_VALUE_$i"; done
export DEVKIT_MODE=headless DEVKIT_TIMEOUT=0 DEVKIT_VIEW=off DEVKIT_VIEW_CLOSE_DELAY=0
here=$(cd "$(dirname "$0")/.." && pwd); spawn="$here/bin/spawn"; ledger="$here/bin/ledger"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
cat > "$t/kit.conf" <<'K'
role.main = codex
role.build = opencode:scratch/build-model
role.research = claude
role.research-deep = claude:scratch/deep-model
role.review1 = opencode:scratch/review-model
role.review2 = codex:scratch/review2-model
role.hunt1 = claude:scratch/hunt-model
role.hunt2 = claude
role.hunt3 = opencode:scratch/hunt3-model
role.judge = codex
feature.always-on = off
feature.always-on.limit = 0
feature.speed-gate = off
feature.lean = off
view = off
K
export DEVKIT_SETTINGS="$t/kit.conf"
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
T=$("$ledger" start reviewer x); export DEVKIT_TASK=$T
TD="$DEVKIT_DIR/tasks/$T"; C="$TD/run"; E="$DEVKIT_DIR/events"
cat > "$t/fake" <<'F'
#!/usr/bin/env bash
echo "start ${FAKE_ID:-x}" >> "$DEVKIT_DIR/events"
printf 'ok %s\n\n## Checklist\n- [x] done\n' "${FAKE_ID:-x}" > "$2"
echo "end ${FAKE_ID:-x}" >> "$DEVKIT_DIR/events"
F
chmod +x "$t/fake"; export DEVKIT_FAKE="$t/fake"
printf 'Goal: review\nDone check: tests pass\n' > "$t/b/good.md"

rows() { awk 'END{print NR-1}' "$TD/ledger.tsv" 2>/dev/null; }
starts() { if [ -f "$E" ]; then grep -c "^start $1\$" "$E"; else echo 0; fi; }
waiver_rows() { awk -F'\t' 'NR>1 && $2=="spawn" && $3 ~ / same-model-ok$/ {n++} END{print n+0}' "$TD/ledger.tsv" 2>/dev/null; }
unchanged() { local id=$1 before=$2
  [ "$(rows)" -eq "$before" ] && [ "$(starts "$id")" -eq 0 ] &&
  [ -z "$(ls -d "$TD/run/$id"* "$TD/briefs/$id"* "$TD/handoffs/$id"* "$TD/wt/$id" "$DEVKIT_DIR"/run/slot.* 2>/dev/null)" ] &&
  [ -z "$(git branch --list "devkit/$T-$id")" ]; }

# --- every spawn records cli and model in <task>/run/<id>.model
before=$(rows)
FAKE_ID=au "$spawn" --prompt "do it" au fake >"$t/out/au.out" 2>"$t/out/au.err"; rc=$?
ok "default-model spawn succeeds" '[ $rc -eq 0 ] && [ "$(starts au)" -eq 1 ]'
ok "spawn records cli<TAB>default in run/<id>.model" '[ "$(cat "$TD/run/au.model" 2>/dev/null)" = "$(printf "fake\tdefault")" ] && [ "$(wc -l < "$TD/run/au.model" | tr -d " ")" = 1 ]'
FAKE_ID=am "$spawn" --model m-one --prompt "do it" am fake >"$t/out/am.out" 2>"$t/out/am.err"; rc=$?
ok "named-model spawn records cli<TAB>model" '[ $rc -eq 0 ] && [ "$(cat "$TD/run/am.model" 2>/dev/null)" = "$(printf "fake\tm-one")" ]'

# --- same cli, same model: exit 2 before any slot, worktree, ledger row or run file
before=$(rows)
"$spawn" --reviews au --prompt "do it" r1 fake >"$t/out/r1.out" 2>"$t/out/r1.err"; rc=$?
ok "same cli and both default models exits 2" '[ $rc -eq 2 ]'
ok "refusal names reviewer and author and suggests another --model or cli" 'grep -q "r1" "$t/out/r1.err" && grep -q "au" "$t/out/r1.err" && grep -qi "fake" "$t/out/r1.err" && grep -q -- "--model" "$t/out/r1.err" && grep -q "cli" "$t/out/r1.err"'
ok "refusal leaves no slot, worktree, ledger row or run file" 'unchanged r1 "$before"'

before=$(rows)
"$spawn" --model m-one --reviews am --prompt "do it" r2 fake >"$t/out/r2.out" 2>"$t/out/r2.err"; rc=$?
ok "same cli and same named model exits 2" '[ $rc -eq 2 ] && grep -q "m-one" "$t/out/r2.err" && grep -q "am" "$t/out/r2.err"'
ok "same-model refusal leaves no slot, worktree, ledger row or run file" 'unchanged r2 "$before"'

before=$(rows)
"$spawn" --reviews am --prompt "do it" r3 fake >"$t/out/r3.out" 2>"$t/out/r3.err"; rc=$?
ok "same cli, reviewer default and author named exits 2" '[ $rc -eq 2 ]'
ok "one-side-default refusal says to name the model" 'grep -qi "name the model" "$t/out/r3.err" && unchanged r3 "$before"'

before=$(rows)
"$spawn" --model m-one --reviews au --prompt "do it" r4 fake >"$t/out/r4.out" 2>"$t/out/r4.err"; rc=$?
ok "same cli, reviewer named and author default exits 2" '[ $rc -eq 2 ]'
ok "named-vs-default refusal says to name the model" 'grep -qi "name the model" "$t/out/r4.err" && unchanged r4 "$before"'

before=$(rows)
"$spawn" --reviews fake --prompt "do it" r5 fake >"$t/out/r5.out" 2>"$t/out/r5.err"; rc=$?
ok "cli author with default model refuses a same-cli default reviewer" '[ $rc -eq 2 ] && grep -q "fake" "$t/out/r5.err" && unchanged r5 "$before"'

before=$(rows)
"$spawn" --worktree --reviews au --prompt "do it" rw1 fake >"$t/out/rw1.out" 2>"$t/out/rw1.err"; rc=$?
ok "worktree refusal creates no worktree, branch, row or run file" '[ $rc -eq 2 ] && unchanged rw1 "$before"'

# --- allowed pairings
before=$(rows)
FAKE_ID=a1 "$spawn" --model m-two --reviews am --prompt "do it" a1 fake >"$t/out/a1.out" 2>"$t/out/a1.err"; rc=$?
ok "same cli with a different named model is allowed" '[ $rc -eq 0 ] && [ "$(starts a1)" -eq 1 ] && [ "$(cat "$TD/run/a1.model" 2>/dev/null)" = "$(printf "fake\tm-two")" ]'

before=$(rows)
FAKE_ID=a2 "$spawn" --model m-one --reviews claude --prompt "do it" a2 fake >"$t/out/a2.out" 2>"$t/out/a2.err"; rc=$?
ok "a different cli is allowed even with the same model name" '[ $rc -eq 0 ] && [ "$(starts a2)" -eq 1 ]'

before=$(rows)
FAKE_ID=a3 "$spawn" --model m-one --reviews claude:sonnet --prompt "do it" a3 fake >"$t/out/a3.out" 2>"$t/out/a3.err"; rc=$?
ok "cli:model author form with a different cli is allowed" '[ $rc -eq 0 ] && [ "$(starts a3)" -eq 1 ]'

before=$(rows)
FAKE_ID=a4 "$spawn" --model m-two --reviews fake:one --prompt "do it" a4 fake >"$t/out/a4.out" 2>"$t/out/a4.err"; rc=$?
ok "cli:model author form with a different model is allowed" '[ $rc -eq 0 ] && [ "$(starts a4)" -eq 1 ]'

before=$(rows)
FAKE_ID=a5 "$spawn" --model m-two --reviews am --reviews claude --prompt "do it" a5 fake >"$t/out/a5.out" 2>"$t/out/a5.err"; rc=$?
ok "repeatable --reviews allows when every author is compatible" '[ $rc -eq 0 ] && [ "$(starts a5)" -eq 1 ]'

before=$(rows)
"$spawn" --model m-one --reviews claude --reviews am --prompt "do it" r6 fake >"$t/out/r6.out" 2>"$t/out/r6.err"; rc=$?
ok "repeatable --reviews refuses when any later author matches" '[ $rc -eq 2 ] && grep -q "am" "$t/out/r6.err" && unchanged r6 "$before"'

before=$(rows)
"$spawn" --model one --reviews fake:one --prompt "do it" r7 fake >"$t/out/r7.out" 2>"$t/out/r7.err"; rc=$?
ok "cli:model author form with the same model exits 2" '[ $rc -eq 2 ] && grep -q "fake:one" "$t/out/r7.err" && unchanged r7 "$before"'

# --- unknown or unrecorded authors exit 2
before=$(rows)
"$spawn" --reviews ghost --prompt "do it" u1 fake >"$t/out/u1.out" 2>"$t/out/u1.err"; rc=$?
ok "unknown worker id exits 2 before any side effect" '[ $rc -eq 2 ] && grep -qi "ghost" "$t/out/u1.err" && unchanged u1 "$before"'

before=$(rows)
"$spawn" --reviews "" --prompt "do it" u0 fake >"$t/out/u0.out" 2>"$t/out/u0.err"; rc=$?
ok "empty --reviews value exits 2 before any side effect" '[ $rc -eq 2 ] && unchanged u0 "$before"'

before=$(rows)
"$spawn" --reviews bogus:x --prompt "do it" u2 fake >"$t/out/u2.out" 2>"$t/out/u2.err"; rc=$?
ok "unknown cli prefix exits 2 before any side effect" '[ $rc -eq 2 ] && grep -qi "bogus" "$t/out/u2.err" && unchanged u2 "$before"'

mkdir -p "$TD/run"; : > "$TD/run/emptyw.model"
before=$(rows)
"$spawn" --reviews emptyw --prompt "do it" u3 fake >"$t/out/u3.out" 2>"$t/out/u3.err"; rc=$?
ok "worker id with an empty record exits 2" '[ $rc -eq 2 ] && unchanged u3 "$before"'
rm -f "$TD/run/emptyw.model"

T2=$("$ledger" start other x); export DEVKIT_TASK=$T
mkdir -p "$DEVKIT_DIR/tasks/$T2/run"; printf 'fake\tdefault\n' > "$DEVKIT_DIR/tasks/$T2/run/o2.model"
before=$(rows)
"$spawn" --reviews o2 --prompt "do it" u4 fake >"$t/out/u4.out" 2>"$t/out/u4.err"; rc=$?
ok "worker id from another task is unknown here and exits 2" '[ $rc -eq 2 ] && grep -qi "o2" "$t/out/u4.err" && unchanged u4 "$before"'

# --- --same-model-ok: non-empty reason overrides, one ledger row with the reason
before=$(waiver_rows)
FAKE_ID=ok1 "$spawn" --reviews au --same-model-ok "legacy script has no second model" --prompt "do it" ok1 fake >"$t/out/ok1.out" 2>"$t/out/ok1.err"; rc=$?
ok "--same-model-ok overrides the refusal and launches" '[ $rc -eq 0 ] && [ "$(starts ok1)" -eq 1 ] && grep -q "^done 0" "$TD/run/ok1.status"'
ok "override writes exactly one same-model-ok ledger row" '[ "$(( $(waiver_rows) - before ))" -eq 1 ]'
ok "override ledger row carries the reason" 'grep "ok1 same-model-ok" "$TD/ledger.tsv" | grep -q "legacy script has no second model"'

before=$(rows)
"$spawn" --reviews au --same-model-ok "" --prompt "do it" e1 fake >"$t/out/e1.out" 2>"$t/out/e1.err"; rc=$?
ok "empty --same-model-ok reason exits 2" '[ $rc -eq 2 ] && grep -Eqi "same-model-ok|reason" "$t/out/e1.err" && unchanged e1 "$before"'

before=$(rows)
"$spawn" --reviews au --same-model-ok "   " --prompt "do it" e2 fake >"$t/out/e2.out" 2>"$t/out/e2.err"; rc=$?
ok "blank --same-model-ok reason exits 2" '[ $rc -eq 2 ] && unchanged e2 "$before"'

before=$(rows); beforew=$(waiver_rows)
FAKE_ID=nw "$spawn" --model m-two --reviews am --same-model-ok "not needed" --prompt "do it" nw fake >"$t/out/nw.out" 2>"$t/out/nw.err"; rc=$?
ok "--same-model-ok writes no row when no refusal happened" '[ $rc -eq 0 ] && [ "$(waiver_rows)" -eq "$beforew" ]'

# --- dry run gives the same verdict and writes nothing
before=$(rows)
DEVKIT_DRYRUN=1 "$spawn" --reviews au --prompt "do it" dr1 fake >"$t/out/dr1.out" 2>"$t/out/dr1.err"; rc=$?
ok "dry run gives the same refusal exit 2 and message" '[ $rc -eq 2 ] && grep -q "au" "$t/out/dr1.err" && grep -q -- "--model" "$t/out/dr1.err"'
ok "dry-run refusal writes no ledger row, run file or model record" 'unchanged dr1 "$before"'

before=$(rows)
DEVKIT_DRYRUN=1 "$spawn" --model m-two --reviews am --prompt "do it" dr2 fake >"$t/out/dr2.out" 2>"$t/out/dr2.err"; rc=$?
ok "dry run allows a compatible reviewer" '[ $rc -eq 0 ] && [ -s "$t/out/dr2.out" ]'
ok "dry-run allowed spawn writes no ledger row, run file or model record" 'unchanged dr2 "$before"'

before=$(rows)
DEVKIT_DRYRUN=1 "$spawn" --reviews au --same-model-ok "why" --prompt "do it" dr3 fake >"$t/out/dr3.out" 2>"$t/out/dr3.err"; rc=$?
ok "dry run override succeeds without writing the ledger row" '[ $rc -eq 0 ] && [ "$(rows)" -eq "$before" ] && unchanged dr3 "$before"'

before=$(rows)
DEVKIT_DRYRUN=1 "$spawn" --reviews ghost --prompt "do it" dr4 fake >"$t/out/dr4.out" 2>"$t/out/dr4.err"; rc=$?
ok "dry run unknown worker id exits 2 and writes nothing" '[ $rc -eq 2 ] && unchanged dr4 "$before"'

# --- without --reviews nothing changes
before=$(rows)
FAKE_ID=pl "$spawn" --model m-one --prompt "do it" pl fake >"$t/out/pl.out" 2>"$t/out/pl.err"; rc=$?
ok "spawn without --reviews stays allowed on the same cli and model" '[ $rc -eq 0 ] && [ "$(starts pl)" -eq 1 ] && [ "$(cat "$TD/run/pl.model" 2>/dev/null)" = "$(printf "fake\tm-one")" ]'


# a fake opencode: CI has none installed
oc="$t/oc-role"; mkdir -p "$oc"
cat > "$oc/opencode" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CL_LOG"
p=${!#}
hf=$(printf '%s\n' "$p" | sed -n 's/.*to this absolute path: \(.*\)$/\1/p' | head -1)
printf 'ok %s\n\n## Checklist\n- [x] 1. done\n' "${FAKE_ID:-x}" > "$hf"
S
chmod +x "$oc/opencode"
# --- role cli: --reviews, recorded model and dry run see the resolved cli and model
before=$(rows)
PATH="$oc:$PATH" DEVKIT_MODEL=env-model DEVKIT_DRYRUN=1 "$spawn" --reviews opencode:scratch/build-model --prompt "do it" rr1 @build >"$t/out/rr1.out" 2>"$t/out/rr1.err"; rc=$?
ok "role author resolves before --reviews and the role model beats DEVKIT_MODEL" '[ $rc -eq 2 ] && grep -q "scratch/build-model" "$t/out/rr1.err" && grep -q "opencode" "$t/out/rr1.err" && grep -q "rr1" "$t/out/rr1.err" && unchanged rr1 "$before"'
before=$(rows)
PATH="$oc:$PATH" DEVKIT_DRYRUN=1 "$spawn" --model other-model --reviews opencode:scratch/build-model --prompt "do it" rr2 @build >"$t/out/rr2.out" 2>"$t/out/rr2.err"; rc=$?
ok "role author with --model override allows a different model reviewer" '[ $rc -eq 0 ] && grep -q "cli=opencode model=other-model" "$t/out/rr2.out" && unchanged rr2 "$before"'

PATH="$oc:$PATH" CL_LOG="$t/out/oc-role.log" "$spawn" --prompt "do it" rolew @build >"$t/out/rolew.out" 2>"$t/out/rolew.err"; rc=$?
ok "role run records the resolved cli and model in run/<id>.model" '[ $rc -eq 0 ] && [ "$(cat "$TD/run/rolew.model" 2>/dev/null)" = "$(printf "opencode\tscratch/build-model")" ]'
before=$(rows)
PATH="$oc:$PATH" DEVKIT_DRYRUN=1 "$spawn" --reviews rolew --prompt "do it" rr3 @build >"$t/out/rr3.out" 2>"$t/out/rr3.err"; rc=$?
ok "the recorded role model drives --reviews refusal" '[ $rc -eq 2 ] && grep -q "rolew" "$t/out/rr3.err" && grep -q "scratch/build-model" "$t/out/rr3.err" && unchanged rr3 "$before"'

ok "no call escaped to the tripwire herdr" '[ ! -s "$HERDR_TRIPWIRE_LOG" ]'
ok "no claim or slot is left behind" '[ -z "$(ls -d "$C"/*.claim "$DEVKIT_DIR"/run/slot.* 2>/dev/null)" ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
