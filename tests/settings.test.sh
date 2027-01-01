#!/usr/bin/env bash
# Tests for bin/settings (one file for switches and role cli/model). Usage: tests/settings.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_TASK DEVKIT_DIR CLAUDE_CODE_SESSION_ID DEVKIT_LEDGER_MIRROR DEVKIT_SETTINGS 2>/dev/null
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
clis3="$t/allclis"; mkdir -p "$clis3"
for c in claude codex opencode; do printf '#!/bin/sh\n:\n' > "$clis3/$c"; chmod +x "$clis3/$c"; done
mode_of() { if stat -f %Lp "$1" >/dev/null 2>&1; then stat -f %Lp "$1"; else stat -c %a "$1"; fi; }

if [ ! -x "$here/bin/settings" ]; then
  echo "FAIL bin/settings is missing or not executable"
  echo "0 passed, 1 failed"
  exit 1
fi

write_kit() { # file: scratch kit defaults; never the repo settings.conf
  cat > "$1" <<'K'
# scratch kit settings
# main lead.
role.main = codex
# build role.
role.build = opencode:scratch/build-model
# normal research.
role.research = claude
# deep research.
role.research-deep = claude:scratch/deep-model
# spec review.
role.review1 = opencode:scratch/review-model
# style review.
role.review2 = codex:scratch/review2-model
# bug hunter one.
role.hunt1 = codex:scratch/hunt-model
# bug hunter two.
role.hunt2 = claude
# bug hunter three.
role.hunt3 = opencode:scratch/hunt3-model
# blind judge.
role.judge = codex
# Builds slices in a row.
# On: more detail.
feature.always-on = off
# Most runs for one task.
feature.always-on.limit = 0
# Compares speed before and after.
feature.speed-gate = off
# Lean proofs.
feature.lean = off
# Swarms workers by default.
# On: fan work out without asking.
feature.swarm = on
# Saves usage numbers and desk context.
# Needs: python3.
feature.usage = off
# Where worker tabs open.
view = herdr
K
}

newrepo() { # scratch git repo with copies of settings and ledger; prints its path
  local r
  r=$(mktemp -d "$t/repo.XXXXXX") || exit 1
  mkdir -p "$r/bin"
  cp "$here/bin/settings" "$r/bin/settings"
  cp "$here/bin/ledger" "$r/bin/ledger"
  chmod +x "$r/bin/settings" "$r/bin/ledger"
  write_kit "$r/settings.conf"
  git -C "$r" init -q
  printf '%s\n' "$r"
}
runf() { # dir args...: run in dir, capture rc, out, err
  local r=$1; shift
  ( cd "$r" && "$@" ) >"$t/out" 2>"$t/err"
  rc=$?
  out=$(cat "$t/out"); err=$(cat "$t/err")
}
rows() { awk -F'\t' -v p="$1" 'NR>1 && $2==p{n++} END{print n+0}' "$2"; }

# the full lock wait takes 10s, so it runs beside the other tests; its asserts are in the lock section
r=$(newrepo); lw="$t/home-lockwait"; lwf="$lw/.config/dev-kit/settings.conf"; mkdir -p "$lw/.config/dev-kit"
sleep 120 & lwp=$!; lwown="$lwp $(LC_ALL=C TZ=UTC ps -o lstart= -p "$lwp")" # sleep-ok: fake live lock owner, killed at its asserts
printf 'view = herdr\n' > "$lwf"; ln -s "$lwown" "$lwf.lock"
( s=$(date +%s); HOME="$lw" "$r/bin/settings" set --computer view rex >/dev/null 2>"$t/lw.err"; echo "$? $(( $(date +%s) - s ))" > "$t/lw.res" ) & lwt=$! # pitfall-ok: decimal-arith epoch seconds

# --- show, defaults, get, role and is
r=$(newrepo); f="$r/bin/settings"
runf "$r" "$f" show
ok "show prints every key, its value and source" '[ $rc -eq 0 ] && echo "$out" | grep -q "^role.build = opencode:scratch/build-model  \[kit\]$" && echo "$out" | grep -q "^feature.always-on = off  \[kit\]  # Builds slices in a row\.$" && echo "$out" | grep -q "^view = herdr  \[kit\]$" && echo "$out" | grep -q "^asked = no  \[default\]$"'
ok "show ends each feature line with its first comment line" 'echo "$out" | grep -q "^feature.speed-gate = off  \[kit\]  # Compares speed before and after\.$" && echo "$out" | grep -q "^feature.always-on.limit = 0  \[kit\]  # Most runs for one task\.$"'
ok "show lists every known key" 'for k in role.main role.build role.research role.research-deep role.review1 role.review2 role.hunt1 role.hunt2 role.hunt3 role.judge feature.always-on feature.always-on.limit feature.speed-gate feature.lean feature.swarm feature.usage asked view; do echo "$out" | grep -q "^$k = " || exit 1; done'
runf "$r" "$f"
ok "no command is the same as show" '[ $rc -eq 0 ] && [ "$out" = "$(cd "$r" && "$f" show)" ]'
ok "list prints one line per known feature, swarm on and the rest off" 'echo "$out" | grep -q "^feature.always-on = off" && echo "$out" | grep -q "^feature.speed-gate = off" && echo "$out" | grep -q "^feature.lean = off" && echo "$out" | grep -q "^feature.swarm = on  \[kit\]  # Swarms workers by default\.$" && echo "$out" | grep -q "^feature.usage = off  \[kit\]  # Saves usage numbers and desk context\.$"'
ok "list shows a description for each feature" 'echo "$out" | grep -q "^feature.always-on = .*# Builds slices in a row" && echo "$out" | grep -q "^feature.speed-gate = .*# Compares speed" && echo "$out" | grep -q "^feature.lean = .*# Lean proofs" && echo "$out" | grep -q "^feature.swarm = .*# Swarms workers by default" && echo "$out" | grep -q "^feature.usage = .*# Saves usage numbers" && echo "$out" | grep -q "^feature.usage = .*# Saves usage numbers and desk context\.$"'
runf "$r" "$f" get role.build
ok "get prints the value in force" '[ $rc -eq 0 ] && [ "$out" = opencode:scratch/build-model ]'
runf "$r" "$f" get feature.lean
ok "get prints a switch value" '[ $rc -eq 0 ] && [ "$out" = off ]'
runf "$r" "$f" get asked
ok "asked defaults to no" '[ $rc -eq 0 ] && [ "$out" = no ]'
runf "$r" "$f" is always-on
ok "is always-on is 1 by default" '[ $rc -eq 1 ]'
runf "$r" "$f" is speed-gate
ok "is speed-gate is 1 by default" '[ $rc -eq 1 ]'
runf "$r" "$f" is lean
ok "is lean is 1 by default" '[ $rc -eq 1 ]'
runf "$r" "$f" is swarm
ok "is swarm is 0 by default (kit on)" '[ $rc -eq 0 ]'
runf "$r" "$f" is feature.swarm
ok "is feature.swarm is 0 by default" '[ $rc -eq 0 ]'
runf "$r" "$f" get feature.swarm
ok "get feature.swarm prints on from the kit" '[ $rc -eq 0 ] && [ "$out" = on ]'
runf "$r" "$f" explain feature.swarm
ok "explain prints the feature.swarm comment block" '[ $rc -eq 0 ] && echo "$out" | grep -q "Swarms workers by default"'
runf "$r" "$f" is feature.speed-gate
ok "is also accepts the full feature key" '[ $rc -eq 1 ]'
runf "$r" "$f" is usage
ok "is usage is 1 by default (off)" '[ $rc -eq 1 ]'
runf "$r" "$f" is feature.usage
ok "is feature.usage is 1 by default" '[ $rc -eq 1 ]'
runf "$r" "$f" get feature.usage
ok "get feature.usage prints off from the kit" '[ $rc -eq 0 ] && [ "$out" = off ]'
runf "$r" "$f" explain feature.usage
ok "explain prints the feature.usage comment block" '[ $rc -eq 0 ] && echo "$out" | grep -q "Saves usage numbers"'
runf "$r" "$f" role research
ok "role prints cli and an empty model when none" '[ $rc -eq 0 ] && [ "$out" = "claude " ]'
runf "$r" "$f" role build
ok "role prints cli and model" '[ $rc -eq 0 ] && [ "$out" = "opencode scratch/build-model" ]'
runf "$r" "$f" role research-deep
ok "role supports hyphenated job names" '[ $rc -eq 0 ] && [ "$out" = "claude scratch/deep-model" ]'
runf "$r" "$f" explain role.build
ok "explain prints the comment block above a role" '[ $rc -eq 0 ] && [ "$out" = "# build role." ]'
runf "$r" "$f" explain feature.always-on
ok "explain prints the whole comment block above a feature" '[ $rc -eq 0 ] && [ "$out" = "$(printf "# Builds slices in a row.\n# On: more detail.")" ]'
runf "$r" "$f" explain bogus.key
ok "explain on an unknown key exits 2" '[ $rc -eq 2 ]'
runf "$r" "$f" role bogus
ok "unknown role exits 2, lists known roles and names the file to edit" '[ $rc -eq 2 ] && echo "$err" | grep -q bogus && echo "$err" | grep -q role.main && echo "$err" | grep -q "$r/settings.conf"'
runf "$r" "$f" is bogus
ok "unknown name exits 2 and lists the known names" '[ $rc -eq 2 ] && echo "$err" | grep -q always-on && echo "$err" | grep -q speed-gate && echo "$err" | grep -q lean'
runf "$r" "$f" set feature.bogus on
ok "on with unknown name exits 2" '[ $rc -eq 2 ]'
runf "$r" "$f" get bogus.key
ok "get on an unknown key exits 2" '[ $rc -eq 2 ]'

# --- project overrides kit per key
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit"
printf '# project\nrole.build = claude:project-model\nfeature.speed-gate = on\n' > "$r/.devkit/settings.conf"
runf "$r" "$f" show
ok "project value wins per key and its source is project" '[ $rc -eq 0 ] && echo "$out" | grep -q "^role.build = claude:project-model  \[project\]$" && echo "$out" | grep -q "^role.main = codex  \[kit\]$" && echo "$out" | grep -q "^feature.speed-gate = on  \[project\]"'
runf "$r" "$f" get role.build
ok "get returns the project override" '[ $rc -eq 0 ] && [ "$out" = claude:project-model ]'
runf "$r" "$f" role build
ok "role uses the project override" '[ $rc -eq 0 ] && [ "$out" = "claude project-model" ]'
runf "$r" "$f" is speed-gate
ok "is sees the project override" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "project override leaves other switches alone" '[ $rc -eq 1 ]'

# --- DEVKIT_SETTINGS overrides the kit path
r=$(newrepo); f="$r/bin/settings"; alt="$t/alt-kit.conf"
printf 'feature.speed-gate = on\nview = rex\n' > "$alt"
runf "$r" env DEVKIT_SETTINGS="$alt" "$f" get feature.speed-gate
ok "DEVKIT_SETTINGS selects another kit file" '[ $rc -eq 0 ] && [ "$out" = on ]'
runf "$r" env DEVKIT_SETTINGS="$alt" "$f" get view
ok "DEVKIT_SETTINGS file supplies view" '[ $rc -eq 0 ] && [ "$out" = rex ]'

# --- computer file sits between project and kit, and set --computer creates it
r=$(newrepo); f="$r/bin/settings"; hc="$t/home-comp"; mkdir -p "$hc/.config/dev-kit"
printf 'role.build = claude:computer-model\nfeature.speed-gate = on\nasked = yes\n' > "$hc/.config/dev-kit/settings.conf"
runf "$r" env HOME="$hc" "$f" show
ok "computer value wins over kit and shows source computer" '[ $rc -eq 0 ] && echo "$out" | grep -q "^role.build = claude:computer-model  \[computer\]$" && echo "$out" | grep -q "^feature.speed-gate = on  \[computer\]" && echo "$out" | grep -q "^role.main = codex  \[kit\]$"'
mkdir -p "$r/.devkit"; printf 'role.build = codex:project-model\n' > "$r/.devkit/settings.conf"
runf "$r" env HOME="$hc" "$f" show
ok "project value wins over computer per key" '[ $rc -eq 0 ] && echo "$out" | grep -q "^role.build = codex:project-model  \[project\]$" && echo "$out" | grep -q "^feature.speed-gate = on  \[computer\]"'
runf "$r" env HOME="$hc" "$f" role build
ok "role uses project over computer" '[ $rc -eq 0 ] && [ "$out" = "codex project-model" ]'
hc2="$t/home-comp2"; mkdir -p "$hc2"
runf "$r" env HOME="$hc2" "$f" set --computer view rex
ok "set --computer creates the folder and writes the computer file" '[ $rc -eq 0 ] && [ -f "$hc2/.config/dev-kit/settings.conf" ] && grep -qx "view = rex" "$hc2/.config/dev-kit/settings.conf"'
runf "$r" env HOME="$hc2" "$f" get view
ok "computer set is in force" '[ $rc -eq 0 ] && [ "$out" = rex ]'
runf "$r" env HOME="$hc2" "$f" set --computer --kit view off
ok "set refuses --computer with --kit" '[ $rc -eq 2 ]'

# --- bad role values exit 2 naming the file to edit
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit"
printf 'role.build = boguscli:model\n' > "$r/.devkit/settings.conf"
runf "$r" "$f" role build
ok "bad cli exits 2 and names the file to edit" '[ $rc -eq 2 ] && echo "$err" | grep -q boguscli && echo "$err" | grep -q ".devkit/settings.conf"'
printf 'role.build = opencode:-badmodel\n' > "$r/.devkit/settings.conf"
runf "$r" "$f" role build
ok "model starting with a dash exits 2 and names the file to edit" '[ $rc -eq 2 ] && echo "$err" | grep -q ".devkit/settings.conf"'

# --- set writes the project file atomically, keeps other lines and comments
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit"; pf="$r/.devkit/settings.conf"
printf '# top comment\n\nrole.build = claude:keep\nfeature.speed-gate = off\n# trailing comment\n' > "$pf"
runf "$r" "$f" set feature.speed-gate on
ok "set succeeds" '[ $rc -eq 0 ]'
ok "on speed-gate succeeds" '[ $rc -eq 0 ]'
ok "state file is features under ledger base" '[ -f "$r/.devkit/settings.conf" ]'
ok "set changes only that line" '[ "$(grep -c "^feature.speed-gate = on$" "$pf")" -eq 1 ] && grep -qx "role.build = claude:keep" "$pf"'
ok "set keeps comments and blank lines and line count" 'grep -qx "# top comment" "$pf" && grep -qx "# trailing comment" "$pf" && [ "$(wc -l < "$pf" | tr -d " ")" -eq 5 ]'
ok "state write leaves no temp file" '! ls "$r/.devkit"/settings.conf.tmp.* >/dev/null 2>&1'
runf "$r" "$f" is speed-gate
ok "is speed-gate is 0 after on" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "on speed-gate leaves always-on off" '[ $rc -eq 1 ]'
runf "$r" "$f" show
ok "list shows speed-gate on" 'echo "$out" | grep -q "^feature.speed-gate = on  \[project\]"'
runf "$r" "$f" set feature.speed-gate off
ok "off speed-gate succeeds" '[ $rc -eq 0 ]'
runf "$r" "$f" is speed-gate
ok "is speed-gate is 1 after off" '[ $rc -eq 1 ]'
runf "$r" "$f" show
ok "list shows speed-gate off again" 'echo "$out" | grep -q "^feature.speed-gate = off  \[project\]"'
runf "$r" "$f" set feature.swarm off
ok "off swarm succeeds" '[ $rc -eq 0 ]'
runf "$r" "$f" is swarm
ok "is swarm is 1 after off" '[ $rc -eq 1 ]'
runf "$r" "$f" show
ok "list shows swarm off with source project" 'echo "$out" | grep -q "^feature.swarm = off  \[project\]"'
runf "$r" "$f" set feature.swarm on
ok "on swarm succeeds" '[ $rc -eq 0 ]'
runf "$r" "$f" is swarm
ok "is swarm is 0 after on" '[ $rc -eq 0 ]'
runf "$r" "$f" set feature.swarm maybe
ok "set refuses a bad swarm value" '[ $rc -eq 2 ]'
runf "$r" "$f" set --kit view rex
ok "set --kit writes the kit file, not the project file" '[ $rc -eq 0 ] && grep -qx "view = rex" "$r/settings.conf" && ! grep -q "^view =" "$pf"'
runf "$r" "$f" get view
ok "kit set is in force" '[ $rc -eq 0 ] && [ "$out" = rex ]'
runf "$r" "$f" set --kit asked yes
ok "set --kit appends a missing key" '[ $rc -eq 0 ] && grep -qx "asked = yes" "$r/settings.conf"'
runf "$r" "$f" set role.hunt1 "opencode:org/model-1.2_3@x:y"
ok "model allows letters, digits and . _ / : @ -" '[ $rc -eq 0 ]'
runf "$r" "$f" role hunt1
ok "stored model is returned whole" '[ $rc -eq 0 ] && [ "$out" = "opencode org/model-1.2_3@x:y" ]'
runf "$r" "$f" set role.hunt2 "claude:-dash"
ok "set refuses a model starting with a dash" '[ $rc -eq 2 ]'
runf "$r" "$f" set role.hunt2 "claude:bad space"
ok "set refuses a space in a model" '[ $rc -eq 2 ]'
runf "$r" "$f" set bogus.key x
ok "set refuses an unknown key" '[ $rc -eq 2 ]'
runf "$r" "$f" set feature.speed-gate maybe
ok "set refuses a bad switch value" '[ $rc -eq 2 ]'
runf "$r" "$f" set view nowhere
ok "set refuses a bad view value" '[ $rc -eq 2 ]'
su=$(printf 'role.hunt3 = claude:$(touch %s/pwned)' "$r")
printf '%s\n' "$su" > "$r/.devkit/settings.conf"
runf "$r" "$f" show
ok "settings files are data: value text is never executed" '[ $rc -eq 0 ] && [ ! -e "$r/pwned" ]'

# --- missing final newline, extra spaces and CRLF
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit"; pf="$r/.devkit/settings.conf"
printf 'feature.speed-gate = off' > "$pf"
runf "$r" "$f" set feature.speed-gate on
ok "set works on a file missing its final newline" '[ $rc -eq 0 ] && grep -qx "feature.speed-gate = on" "$pf"'
printf '   feature.speed-gate   =   on   \n' > "$pf"
runf "$r" "$f" is speed-gate
ok "extra spaces around key and value work with no warning" '[ $rc -eq 0 ] && [ -z "$err" ]'
printf 'feature.speed-gate = on\r\n' > "$pf"
runf "$r" "$f" is speed-gate
ok "CRLF speed-gate line reads as on with no warning" '[ $rc -eq 0 ] && [ -z "$err" ]'
runf "$r" "$f" set role.main codex
runf "$r" "$f" is speed-gate
ok "next write keeps CRLF speed-gate state" '[ $rc -eq 0 ] && grep -q "feature.speed-gate = on" "$pf"'
runf "$r" "$f" is lean
ok "a default line still reads correctly after CRLF state" '[ $rc -eq 1 ]'
printf 'asked = yes\r\nfeature.always-on = on\r\nfeature.always-on.limit = 25\r\nfeature.lean = on\r\n' > "$pf"
runf "$r" "$f" show
ok "CRLF asked, always-on limit and lean lines all apply" '[ $rc -eq 0 ] && [ -z "$err" ] && echo "$out" | grep -q "^asked = yes" && echo "$out" | grep -q "^feature.always-on = on" && echo "$out" | grep -q "^feature.always-on.limit = 25" && echo "$out" | grep -q "^feature.lean = on"'
runf "$r" "$f" asked
ok "CRLF asked yes applies" '[ $rc -eq 0 ]'
printf 'feature.speed-gate = on\r\r\n' > "$pf"
runf "$r" "$f" is speed-gate
ok "only one trailing CR is stripped; a second CR stays malformed" '[ $rc -eq 1 ] && echo "$err" | grep -qi malformed && echo "$err" | grep -q ".devkit/settings.conf:1"'

# --- malformed lines warn with file:line and never turn a feature on
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit"; pf="$r/.devkit/settings.conf"
printf 'feature.speed-gate = on extra\nfeature.lean = maybe\nfeature.always-on = on\nbogus row\n' > "$pf"
runf "$r" "$f" is speed-gate
ok "malformed lines leave speed-gate off with a warning" '[ $rc -eq 1 ] && echo "$err" | grep -qi malformed && echo "$err" | grep -q ".devkit/settings.conf:1"'
printf 'feature.speed-gate = on\nfeature.lean = maybe\n' > "$pf"
runf "$r" "$f" is speed-gate
ok "a valid line still applies beside a malformed one" '[ $rc -eq 0 ] && echo "$err" | grep -qi malformed && echo "$err" | grep -q ".devkit/settings.conf:2"'
runf "$r" "$f" is lean
ok "the malformed lean line does not turn lean on" '[ $rc -eq 1 ]'
printf 'feature.always-on = on\n' > "$pf"
runf "$r" "$f" is always-on
ok "malformed always-on limit leaves it off with a warning" '[ $rc -eq 1 ] && echo "$err" | grep -qi "always-on" && echo "$err" | grep -qi warn'
printf 'asked = yes junk\n' > "$pf"
runf "$r" "$f" asked
ok "asked with trailing junk is malformed and stays not asked" '[ $rc -eq 1 ] && echo "$err" | grep -qi malformed && echo "$err" | grep -q ".devkit/settings.conf:1"'
printf '\nasked = yes\n' > "$pf"
runf "$r" "$f" asked
ok "a blank line gives no warning" '[ $rc -eq 0 ] && [ -z "$err" ]'

# --- always-on on without a valid limit counts as off with a warning
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit"; pf="$r/.devkit/settings.conf"
printf 'feature.always-on = on\n' > "$pf"
runf "$r" "$f" is always-on
ok "always-on on with no valid limit is off with a file:line warning" '[ $rc -eq 1 ] && echo "$err" | grep -qi always-on && echo "$err" | grep -q ".devkit/settings.conf:1"'
runf "$r" "$f" get feature.always-on
ok "get reports off for always-on with no valid limit" '[ $rc -eq 0 ] && [ "$out" = off ] && echo "$err" | grep -qi always-on'

# --- all worktrees of a repo share the project settings file
r=$(newrepo); f="$r/bin/settings"
git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
wt="$t/wt-shared"
git -C "$r" worktree add -q --detach "$wt"
runf "$wt" "$r/bin/settings" set feature.speed-gate on
ok "on from a worktree succeeds" '[ $rc -eq 0 ]'
runf "$r" "$r/bin/settings" is speed-gate
ok "main checkout sees the feature turned on in a worktree" '[ $rc -eq 0 ]'
ok "worktree did not get its own features file" '[ ! -e "$wt/.devkit/settings.conf" ]'

# --- always-on preconditions keep the old feature preconditions
r=$(newrepo); f="$r/bin/settings"
runf "$r" "$f" set feature.always-on on
ok "always-on refused without GOALS.md, bin/mutate and a valid limit, naming all three" '[ $rc -eq 1 ] && echo "$err" | grep -q GOALS.md && echo "$err" | grep -q "bin/mutate" && echo "$err" | grep -qi "limit"'
ok "always-on refused without GOALS.md and bin/mutate, naming both" '[ $rc -eq 1 ] && echo "$err" | grep -q GOALS.md && echo "$err" | grep -q "bin/mutate"'
runf "$r" "$f" is always-on
ok "refused always-on stays off" '[ $rc -eq 1 ]'
touch "$r/GOALS.md"; printf '#!/bin/sh\n' > "$r/bin/mutate"; chmod +x "$r/bin/mutate"
runf "$r" "$f" set feature.always-on on
ok "always-on without a limit is refused, naming the limit" '[ $rc -eq 1 ] && echo "$err" | grep -q "feature.always-on.limit"'
runf "$r" "$f" set feature.always-on.limit
ok "always-on with --limit missing its value is refused without hanging" '[ $rc -eq 2 ]'
for bad in 0 501 abc 3.5 -1; do
  if [ "$bad" = 0 ]; then
    runf "$r" "$f" set feature.always-on.limit 0
    runf "$r" "$f" set feature.always-on on
    ok "always-on refuses limit $bad" '[ $rc -eq 1 ] && echo "$err" | grep -q "feature.always-on.limit"'
  else
    runf "$r" "$f" set feature.always-on.limit "$bad"
    ok "bad limit $bad is refused" '[ $rc -eq 2 ] && ! grep -q "^feature.always-on.limit = $bad" "$r/.devkit/settings.conf" 2>/dev/null'
  fi
done
runf "$r" "$f" is always-on
ok "invalid limit attempts leave always-on off" '[ $rc -eq 1 ]'
runf "$r" "$f" set feature.always-on.limit 25
runf "$r" "$f" set feature.always-on on
ok "always-on on with goals, mutate and a valid limit" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "is always-on is 0 after on" '[ $rc -eq 0 ]'
runf "$r" "$f" show
ok "list shows always-on on with its limit" 'echo "$out" | grep -q "^feature.always-on = on" && echo "$out" | grep -q "^feature.always-on.limit = 25"'
runf "$r" "$f" set feature.always-on off
ok "off always-on succeeds" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "is always-on is 1 after off" '[ $rc -eq 1 ]'
runf "$r" "$f" set feature.always-on.limit 500
runf "$r" "$f" set feature.always-on on
ok "limit 500 is accepted" '[ $rc -eq 0 ]'
runf "$r" "$f" is always-on
ok "always-on is on at limit 500" '[ $rc -eq 0 ]'
mkdir -p "$r/sub"
runf "$r/sub" "$f" is always-on
ok "GOALS.md is found from a subdirectory" '[ $rc -eq 0 ]'

# --- lean needs lean on PATH; never install anything
r=$(newrepo); f="$r/bin/settings"
sys="$t/sys"; mkdir -p "$sys"
for n in bash basename cat date dirname env git ln mkdir mv ps readlink rm sleep tail; do p=$(sysbin "$n") && ln -s "$p" "$sys/$n"; done
runf "$r" env PATH="$sys" "$f" set feature.lean on
ok "lean refused when not on PATH, naming the user approval needed" '[ $rc -eq 1 ] && echo "$err" | grep -qi "approval"'
runf "$r" env PATH="$sys" "$f" is lean
ok "refused lean stays off" '[ $rc -eq 1 ]'
ok "nothing was installed into scratch HOME" '[ -z "$(ls -A "$HOME")" ]'
lb="$t/leanbin"; mkdir -p "$lb"; printf '#!/bin/sh\n' > "$lb/lean"; chmod +x "$lb/lean"
runf "$r" env PATH="$lb:$sys" "$f" set feature.lean on
ok "lean on when lean is on PATH" '[ $rc -eq 0 ]'
runf "$r" env PATH="$lb:$sys" "$f" is lean
ok "is lean is 0 after on" '[ $rc -eq 0 ]'

# --- asked / mark-asked persist as asked = yes in the project file
r=$(newrepo); f="$r/bin/settings"
runf "$r" "$f" asked
ok "asked is 1 before mark-asked" '[ $rc -eq 1 ]'
runf "$r" "$f" mark-asked
ok "mark-asked succeeds" '[ $rc -eq 0 ]'
ok "asked is stored as asked = yes in the project file" 'grep -qx "asked = yes" "$r/.devkit/settings.conf"'
runf "$r" "$f" asked
ok "asked is 0 after mark-asked" '[ $rc -eq 0 ]'
runf "$r" "$f" set feature.speed-gate on
runf "$r" "$f" asked
ok "asked stays 0 after turning a feature on" '[ $rc -eq 0 ]'
runf "$r" "$f" mark-asked
runf "$r" "$f" is speed-gate
ok "mark-asked does not turn features on or off" '[ $rc -eq 0 ]'

# --- feature on and off write one ledger row when a task is set, and work without a task
r=$(newrepo); f="$r/bin/settings"
T=$(cd "$r" && "$r/bin/ledger" start set-test)
L="$r/.devkit/tasks/$T/ledger.tsv"
runf "$r" env DEVKIT_TASK="$T" "$f" set feature.speed-gate on
ok "on writes one feature ledger row with a task set" '[ $rc -eq 0 ] && [ "$(rows feature "$L")" = 1 ]'
runf "$r" env DEVKIT_TASK="$T" "$f" set feature.speed-gate off
ok "off writes a second feature ledger row" '[ $rc -eq 0 ] && [ "$(rows feature "$L")" = 2 ]'
runf "$r" env DEVKIT_TASK="$T" "$f" set feature.swarm off
ok "swarm off writes a feature ledger row" '[ $rc -eq 0 ] && [ "$(rows feature "$L")" = 3 ] && grep "${tab}feature${tab}off swarm${tab}" "$L" | grep -q "off"'
runf "$r" env DEVKIT_TASK="$T" "$f" set feature.swarm on
ok "swarm on writes a feature ledger row" '[ $rc -eq 0 ] && [ "$(rows feature "$L")" = 4 ] && grep "${tab}feature${tab}on swarm${tab}" "$L" | grep -q "on"'
runf "$r" env DEVKIT_TASK="$T" "$f" set feature.usage on
ok "usage on writes a feature ledger row" '[ $rc -eq 0 ] && [ "$(rows feature "$L")" = 5 ] && grep "${tab}feature${tab}on usage${tab}" "$L" | grep -q "on"'
runf "$r" env DEVKIT_TASK="$T" "$f" set feature.usage off
ok "usage off writes a feature ledger row" '[ $rc -eq 0 ] && [ "$(rows feature "$L")" = 6 ] && grep "${tab}feature${tab}off usage${tab}" "$L" | grep -q "off"'
runf "$r" env DEVKIT_TASK="$T" "$f" mark-asked
ok "mark-asked writes no feature row" '[ $rc -eq 0 ] && [ "$(rows feature "$L")" = 6 ]'
touch "$r/GOALS.md"; printf '#!/bin/sh\n' > "$r/bin/mutate"; chmod +x "$r/bin/mutate"
runf "$r" env DEVKIT_TASK="$T" "$f" set feature.always-on.limit 7
runf "$r" env DEVKIT_TASK="$T" "$f" set feature.always-on on
ok "always-on on logs its limit in the feature ledger row" '[ $rc -eq 0 ] && grep "${tab}feature${tab}on always-on${tab}" "$L" | grep -q "on limit 7"'
r2=$(newrepo); f2="$r2/bin/settings"
runf "$r2" "$f2" set feature.speed-gate on
ok "on works with no task set" '[ $rc -eq 0 ]'
runf "$r2" "$f2" set feature.speed-gate off
ok "off works with no task set" '[ $rc -eq 0 ]'
ok "no task directory was created without a task" '[ ! -d "$r2/.devkit/tasks" ]'

# --- check accepts the real settings.conf and names file:line for every error
clean=$(mktemp -d "$t/clean.XXXXXX")
(cd "$clean" && PATH="$clis3:$PATH" "$here/bin/settings" check) >"$t/out" 2>"$t/err"; rc=$?
ok "the real settings.conf passes settings check" '[ $rc -eq 0 ] && [ -z "$(cat "$t/err")" ]'
runf "$clean" env PATH="$clis3:$PATH" "$here/bin/settings" get feature.swarm
ok "the shipped kit defaults swarm on" '[ $rc -eq 0 ] && [ "$out" = on ]'
runf "$clean" env PATH="$clis3:$PATH" "$here/bin/settings" is swarm
ok "is swarm exits 0 on the shipped kit" '[ $rc -eq 0 ]'
runf "$clean" env PATH="$clis3:$PATH" "$here/bin/settings" get feature.speed-gate
ok "the shipped kit keeps the other features off" '[ $rc -eq 0 ] && [ "$out" = off ]'
runf "$clean" env PATH="$clis3:$PATH" "$here/bin/settings" get feature.usage
ok "the shipped kit defaults usage off" '[ $rc -eq 0 ] && [ "$out" = off ]'
runf "$clean" env PATH="$clis3:$PATH" "$here/bin/settings" is usage
ok "is usage exits 1 on the shipped kit" '[ $rc -eq 1 ]'
r=$(newrepo); f="$r/bin/settings"
runf "$r" env PATH="$clis3:$PATH" "$f" check
ok "a valid scratch kit passes check" '[ $rc -eq 0 ] && [ -z "$err" ]'
mkdir -p "$r/.devkit"; pf="$r/.devkit/settings.conf"
printf 'bogus.key = x\nfeature.speed-gate = maybe\nfeature.speed-gate = on\n' > "$pf"
runf "$r" "$f" check
ok "check reports unknown key, bad value and duplicate key with file:line, exit 1" '[ $rc -eq 1 ] && echo "$err" | grep -q ".devkit/settings.conf:1" && echo "$err" | grep -q "unknown key" && echo "$err" | grep -q ".devkit/settings.conf:2" && echo "$err" | grep -q "bad value" && echo "$err" | grep -q ".devkit/settings.conf:3" && echo "$err" | grep -q "duplicate"'
printf 'no equals here\n' > "$pf"
runf "$r" "$f" check
ok "check reports a malformed line with file:line, exit 1" '[ $rc -eq 1 ] && echo "$err" | grep -q ".devkit/settings.conf:1" && echo "$err" | grep -qi malformed'
rm -f "$pf"
runf "$r" "$f" set --kit role.review1 opencode:scratch/build-model
runf "$r" env PATH="$clis3:$PATH" "$f" check
ok "one reviewer on build's model is allowed when the other differs" '[ $rc -eq 0 ] && [ -z "$err" ]'
runf "$r" "$f" set --kit role.hunt2 opencode:scratch/build-model
runf "$r" env PATH="$clis3:$PATH" "$f" check
ok "a hunter on build's model is allowed" '[ $rc -eq 0 ] && [ -z "$err" ]'
runf "$r" "$f" set --kit role.review2 opencode:scratch/build-model
runf "$r" "$f" check
ok "check rejects both reviews on build's cli and model, naming file:line" '[ $rc -eq 1 ] && echo "$err" | grep -q "opencode" && echo "$err" | grep -q "scratch/build-model" && echo "$err" | grep -q "settings.conf:[0-9]*"'
r=$(newrepo); f="$r/bin/settings"; badkit="$t/noblock.conf"
printf 'feature.speed-gate = on\n' > "$badkit"
runf "$r" env DEVKIT_SETTINGS="$badkit" "$f" check
ok "check fails when a kit feature has no comment block above it" '[ $rc -eq 1 ] && echo "$err" | grep -q "$badkit:1" && echo "$err" | grep -qi "comment block"'
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit"
printf 'feature.always-on = on\nfeature.always-on.limit = 0\n' > "$r/.devkit/settings.conf"
runf "$r" "$f" check
ok "check rejects always-on on without a valid limit, naming file:line" '[ $rc -eq 1 ] && echo "$err" | grep -qi always-on && echo "$err" | grep -q ".devkit/settings.conf:1"'

# --- detect: one line per CLI, models when listed, computer file path last, read-only
detbin="$t/detbin"; mkdir -p "$detbin"
cat > "$detbin/claude" <<'S'
#!/bin/sh
case "${1:-}" in --version) echo "claude 2.1.0";; *) exit 1;; esac
S
cat > "$detbin/codex" <<'S'
#!/bin/sh
case "${1:-}" in --version) echo "codex 0.9.1";; *) exit 1;; esac
S
cat > "$detbin/opencode" <<'S'
#!/bin/sh
case "${1:-}" in
  --version) echo "opencode 1.2.3";;
  models) printf 'opencode-go/model-a\n\nopencode-go/model-b\n';;
  *) exit 1;;
esac
S
chmod +x "$detbin/claude" "$detbin/codex" "$detbin/opencode"
r=$(newrepo); f="$r/bin/settings"
before=$(find "$r" "$HOME" -mindepth 1 2>/dev/null | sort)
runf "$r" env PATH="$detbin:$PATH" "$f" detect
ok "detect exits 0" '[ $rc -eq 0 ]'
ok "detect prints one line per CLI with its version" 'echo "$out" | grep -qx "claude  installed  2.1.0" && echo "$out" | grep -qx "codex  installed  0.9.1" && echo "$out" | grep -qx "opencode  installed  1.2.3"'
ok "detect lists opencode models one per indented line" 'echo "$out" | grep -qx "  opencode-go/model-a" && echo "$out" | grep -qx "  opencode-go/model-b"'
ok "detect says cannot list models for claude and codex" '[ "$(echo "$out" | grep -c "^  cannot list models; name one and test it$")" -eq 2 ]'
ok "detect ends with the computer file path and missing" '[ "$(printf "%s\n" "$out" | tail -1)" = "computer file: $HOME/.config/dev-kit/settings.conf (missing)" ]'
ok "detect is read-only" '[ "$before" = "$(find "$r" "$HOME" -mindepth 1 2>/dev/null | sort)" ]'
mkdir -p "$HOME/.config/dev-kit"; printf 'view = off\n' > "$HOME/.config/dev-kit/settings.conf"
runf "$r" env PATH="$detbin:$PATH" "$f" detect
ok "detect reports an existing computer file" '[ "$(printf "%s\n" "$out" | tail -1)" = "computer file: $HOME/.config/dev-kit/settings.conf (exists)" ]'
rm -f "$HOME/.config/dev-kit/settings.conf"; rmdir "$HOME/.config/dev-kit" "$HOME/.config" 2>/dev/null || :
pbin="$t/partialbin"; mkdir -p "$pbin"
cat > "$pbin/codex" <<'S'
#!/bin/sh
echo "codex exploded" >&2
exit 3
S
cat > "$pbin/opencode" <<'S'
#!/bin/sh
case "${1:-}" in
  --version) echo "opencode 1.2.3";;
  models) echo "model list broke" >&2; exit 1;;
esac
S
chmod +x "$pbin/codex" "$pbin/opencode"
runf "$r" env PATH="$pbin:/usr/bin:/bin" "$f" detect
ok "detect reports missing, version failure and models failure, continues, exit 0" '[ $rc -eq 0 ] && echo "$out" | grep -qx "claude  not installed" && echo "$out" | grep -q "^codex  installed  version failed: codex exploded$" && echo "$out" | grep -q "^opencode  installed  1.2.3  models failed: model list broke$" && echo "$out" | grep -qx "  cannot list models; name one and test it"'
hbin="$t/hangbin"; mkdir -p "$hbin"
cp "$detbin/claude" "$detbin/opencode" "$hbin/"
cat > "$hbin/codex" <<'S'
#!/bin/sh
sleep 30 # sleep-ok: fake hung CLI, bounded by DEVKIT_DETECT_TIMEOUT
S
chmod +x "$hbin/codex"
runf "$r" env DEVKIT_DETECT_TIMEOUT=1 PATH="$hbin:$PATH" "$f" detect
ok "detect reports a hung CLI and still checks the rest" '[ $rc -eq 0 ] && echo "$out" | grep -q "^codex  installed  version timed out" && echo "$out" | grep -qx "opencode  installed  1.2.3"'
mbin="$t/modelhangbin"; mkdir -p "$mbin"
cp "$detbin/claude" "$detbin/codex" "$mbin/"
cat > "$mbin/opencode" <<'S'
#!/bin/sh
case "${1:-}" in
  --version) echo "opencode 1.2.3";;
  models) sleep 30;; # sleep-ok: fake hung model list, bounded by DEVKIT_DETECT_TIMEOUT
esac
S
chmod +x "$mbin/opencode"
runf "$r" env DEVKIT_DETECT_TIMEOUT=1 PATH="$mbin:$PATH" "$f" detect
ok "detect reports a hung models list and ends with the computer file" '[ $rc -eq 0 ] && echo "$out" | grep -q "^opencode  installed  1.2.3  models timed out" && echo "$out" | grep -qx "  cannot list models; name one and test it" && echo "$out" | tail -1 | grep -q "^computer file: "'

# --- test: one headless call, empty temp folder, stdin closed, ok or FAIL with first error line
tbin="$t/testbin"; mkdir -p "$tbin"
for c in claude codex opencode; do
  cat > "$tbin/$c" <<'S'
#!/usr/bin/env bash
printf '%s %s\n' "$(basename "$0")" "$*" >> "$FAKE_LOG"
printf 'pwd=%s\n' "$PWD" >> "$FAKE_LOG"
printf 'files=%s\n' "$(ls -A)" >> "$FAKE_LOG"
if [ /dev/stdin -ef /dev/null ]; then printf 'stdin=null\n' >> "$FAKE_LOG"; else printf 'stdin=open\n' >> "$FAKE_LOG"; fi
case "$*" in
  *badmodel*) printf 'first error line\nsecond line\n' >&2; exit 1;;
  *quietexit*) exit 3;;
esac
echo ok
S
  chmod +x "$tbin/$c"
done
tlog="$t/tlog"; : > "$tlog"
r=$(newrepo); f="$r/bin/settings"
out=$(cd "$r" && env PATH="$tbin:$PATH" FAKE_LOG="$tlog" "$f" test claude:scratch/okmodel); rc=$?
ok "test claude:model prints ok and exits 0" '[ $rc -eq 0 ] && [ "$out" = ok ]'
ok "test claude:model runs headless with the model, closed stdin and empty cwd" 'grep -q "^claude -p Reply with the single word ok .*--model scratch/okmodel$" "$tlog" && grep -q "^pwd=" "$tlog" && ! grep -q "^pwd=$r$" "$tlog" && grep -qx "files=" "$tlog" && grep -qx "stdin=null" "$tlog"'
: > "$tlog"; out=$(cd "$r" && env PATH="$tbin:$PATH" FAKE_LOG="$tlog" "$f" test codex); rc=$?
ok "test codex prints ok without a model flag" '[ $rc -eq 0 ] && [ "$out" = ok ] && grep -q "^codex exec -C .*--dangerously-bypass-approvals-and-sandbox --skip-git-repo-check --ephemeral Reply with the single word ok$" "$tlog" && ! grep -q -- " -m " "$tlog"'
: > "$tlog"; out=$(cd "$r" && env PATH="$tbin:$PATH" FAKE_LOG="$tlog" "$f" test opencode:opencode-go/okmodel); rc=$?
ok "test opencode:model prints ok and passes -m" '[ $rc -eq 0 ] && [ "$out" = ok ] && grep -q "^opencode run --auto -m opencode-go/okmodel Reply with the single word ok$" "$tlog"'
: > "$tlog"; out=$(cd "$r" && env PATH="$tbin:$PATH" FAKE_LOG="$tlog" "$f" test opencode); rc=$?
ok "test opencode prints ok without a model flag" '[ $rc -eq 0 ] && [ "$out" = ok ] && grep -q "^opencode run --auto Reply with the single word ok$" "$tlog"'
: > "$tlog"; out=$(cd "$r" && env PATH="$tbin:$PATH" FAKE_LOG="$tlog" "$f" test claude:badmodel); rc=$?
ok "test failure exits 1 and prints FAIL with the first error line" '[ $rc -eq 1 ] && [ "$out" = "FAIL first error line" ]'
: > "$tlog"; out=$(cd "$r" && env PATH="$tbin:$PATH" FAKE_LOG="$tlog" "$f" test claude:quietexit); rc=$?
ok "a silent nonzero CLI fails with exit code" '[ $rc -eq 1 ] && [ "$out" = "FAIL exit 3" ]'
tokbin="$t/tokbin"; mkdir -p "$tokbin"; printf '#!/usr/bin/env bash\necho "invalid token, look it up"\n' > "$tokbin/claude"; chmod +x "$tokbin/claude"
out=$(cd "$r" && env PATH="$tokbin:$PATH" "$f" test claude); rc=$?
ok "an answer that only contains the letters ok inside a word fails" '[ $rc -eq 1 ] && [ "$out" = "FAIL invalid token, look it up" ]'
ansbin="$t/ansbin"; mkdir -p "$ansbin"
printf '#!/usr/bin/env bash\nprintf "%%b\\n" "$FAKE_ANSWER"\n' > "$ansbin/claude"; chmod +x "$ansbin/claude"
out=$(cd "$r" && env PATH="$ansbin:$PATH" FAKE_ANSWER="Not OK: model unavailable" "$f" test claude); rc=$?
ok "test fails when the answer says Not OK" '[ $rc -eq 1 ] && [ "$out" = "FAIL Not OK: model unavailable" ]'
out=$(cd "$r" && env PATH="$ansbin:$PATH" FAKE_ANSWER="not ok." "$f" test claude); rc=$?
ok "test fails when the answer says not ok with punctuation" '[ $rc -eq 1 ] && [ "$out" = "FAIL not ok." ]'
out=$(cd "$r" && env PATH="$ansbin:$PATH" FAKE_ANSWER="OK!" "$f" test claude); rc=$?
ok "test passes an ok answer in uppercase with punctuation around it" '[ $rc -eq 0 ] && [ "$out" = ok ]'
out=$(cd "$r" && env PATH="$ansbin:$PATH" FAKE_ANSWER="  (ok)  " "$f" test claude); rc=$?
ok "test passes an ok answer surrounded by spaces and punctuation" '[ $rc -eq 0 ] && [ "$out" = ok ]'
out=$(cd "$r" && env PATH="$ansbin:$PATH" FAKE_ANSWER='\033[32mok\033[0m' "$f" test claude); rc=$?
ok "test passes ok wrapped in ANSI colours" '[ $rc -eq 0 ] && [ "$out" = ok ]'
out=$(cd "$r" && env PATH="$ansbin:$PATH" FAKE_ANSWER='Not OK\nok' "$f" test claude); rc=$?
ok "test passes when one answer line is exactly ok" '[ $rc -eq 0 ] && [ "$out" = ok ]'
out=$(cd "$r" && env PATH="$ansbin:$PATH" FAKE_ANSWER='Not OK\nstill not ok' "$f" test claude); rc=$?
ok "test fails when no answer line is exactly ok" '[ $rc -eq 1 ] && [ "$out" = "FAIL Not OK" ]'
runf "$r" "$f" test a b
ok "test with two arguments exits 2" '[ $rc -eq 2 ]'
runf "$r" "$f" test bogus
ok "test with an unknown CLI exits 2" '[ $rc -eq 2 ]'
runf "$r" "$f" test claude:
ok "test with a trailing colon exits 2" '[ $rc -eq 2 ]'
runf "$r" "$f" test claude:-dash
ok "test with a model starting with a dash exits 2" '[ $rc -eq 2 ]'
runf "$r" env PATH="/usr/bin:/bin" "$f" test claude
ok "test with an uninstalled CLI exits 2 and names it" '[ $rc -eq 2 ] && echo "$err" | grep -q claude'
: > "$tlog"
out=$(cd "$r" && env PATH="$tbin:$PATH" FAKE_LOG="$tlog" "$f" test); rc=$?
ok "test with no argument tests each distinct choice in force once" '[ $rc -eq 0 ] && [ "$(grep -c "^\(claude\|codex\|opencode\) " "$tlog")" -eq 8 ] && [ "$(printf "%s\n" "$out" | grep -c ": ok$")" -eq 8 ] && [ "$(grep -c "^claude " "$tlog")" -eq 2 ] && [ "$(grep -c "^claude .*--model scratch/deep-model$" "$tlog")" -eq 1 ] && [ "$(grep -c "^opencode " "$tlog")" -eq 3 ] && [ "$(grep -c "^codex " "$tlog")" -eq 3 ]'
r2=$(newrepo); f2="$r2/bin/settings"; mkdir -p "$r2/.devkit"
printf 'role.build = opencode:badmodel\n' > "$r2/.devkit/settings.conf"
: > "$tlog"
out=$(cd "$r2" && env PATH="$tbin:$PATH" FAKE_LOG="$tlog" "$f2" test); rc=$?
ok "test with no argument continues after a failure, exits 1, names the choice" '[ $rc -eq 1 ] && [ "$(grep -c "^\(claude\|codex\|opencode\) " "$tlog")" -eq 8 ] && printf "%s\n" "$out" | grep -qx "opencode:badmodel: FAIL first error line" && printf "%s\n" "$out" | grep -qx "claude: ok"'
sbin="$t/slowbin"; mkdir -p "$sbin" "$t/pidf"
cat > "$sbin/claude" <<'S'
#!/bin/sh
echo $$ > "$FAKE_PID_DIR/main.pid"
sleep 60 & # sleep-ok: fake hung CLI, bounded by DEVKIT_TEST_TIMEOUT
echo $! > "$FAKE_PID_DIR/child.pid"
wait
S
chmod +x "$sbin/claude"
out=$(cd "$r" && env PATH="$sbin:/usr/bin:/bin" FAKE_PID_DIR="$t/pidf" DEVKIT_TEST_TIMEOUT=3 "$f" test claude); rc=$? # 3s so a busy machine still starts the fake
ok "test timeout exits 1 and prints FAIL timed out" '[ $rc -eq 1 ] && [ "$out" = "FAIL timed out after 3s" ]'
mp=$(cat "$t/pidf/main.pid" 2>/dev/null); cp=$(cat "$t/pidf/child.pid" 2>/dev/null)
n=0; while [ -n "$mp$cp" ] && { kill -0 "${mp:-x}" 2>/dev/null || kill -0 "${cp:-x}" 2>/dev/null; } && [ $n -lt 20 ]; do sleep 0.1; n=$((n+1)); done # sleep-ok: bounded poll for the killed process group
ok "the hung fake started its child before the limit" '[ -n "$mp" ] && [ -n "$cp" ]'
ok "test timeout kills the process group" '[ -n "$mp" ] && [ -n "$cp" ] && ! kill -0 "$mp" 2>/dev/null && ! kill -0 "$cp" 2>/dev/null'
[ -z "${mp:-}" ] || kill "$mp" 2>/dev/null || :
[ -z "${cp:-}" ] || kill "$cp" 2>/dev/null || :

# --- check warns (exit 0) when a job in force names a CLI not installed here
r=$(newrepo); f="$r/bin/settings"
cbin="$t/only-codex"; mkdir -p "$cbin"; printf '#!/bin/sh\n:\n' > "$cbin/codex"; chmod +x "$cbin/codex"
runf "$r" env PATH="$cbin:/usr/bin:/bin" "$f" check
ok "check warns for a missing CLI role, naming job, file and /dev-setup, exit 0" '[ $rc -eq 0 ] && echo "$err" | grep -q "role.build" && echo "$err" | grep -q "opencode" && echo "$err" | grep -q "$r/settings.conf" && echo "$err" | grep -q "/dev-setup"'
ok "check does not warn for a role whose CLI is installed" '! echo "$err" | grep -q "role.main"'
hc="$t/home-warn"; mkdir -p "$hc/.config/dev-kit"; printf 'role.main = claude\n' > "$hc/.config/dev-kit/settings.conf"
runf "$r" env HOME="$hc" PATH="$cbin:/usr/bin:/bin" "$f" check
ok "check names the computer file that set the missing-CLI job" '[ $rc -eq 0 ] && echo "$err" | grep -q "role.main" && echo "$err" | grep -q "$hc/.config/dev-kit/settings.conf" && echo "$err" | grep -q "/dev-setup"'

# --- set on a symlinked settings file writes through the link and keeps link and mode
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit" "$r/dotfiles"
printf 'feature.speed-gate = off\n' > "$r/dotfiles/settings.conf"
chmod 600 "$r/dotfiles/settings.conf"
ln -s ../dotfiles/settings.conf "$r/.devkit/settings.conf"
runf "$r" "$f" set feature.speed-gate on
ok "set through a symlink keeps the link" '[ $rc -eq 0 ] && [ -L "$r/.devkit/settings.conf" ] && [ "$(readlink "$r/.devkit/settings.conf")" = ../dotfiles/settings.conf ]'
ok "set through a symlink updates the target" 'grep -qx "feature.speed-gate = on" "$r/dotfiles/settings.conf"'
ok "set through a symlink keeps the target file mode" '[ "$(mode_of "$r/dotfiles/settings.conf")" = 600 ]'
ok "set through a symlink leaves no temp file" '! ls "$r/dotfiles"/settings.conf.tmp.* "$r/.devkit"/settings.conf.tmp.* >/dev/null 2>&1'

# --- inline comments: # is a comment only after a space or tab; set keeps it
r=$(newrepo); f="$r/bin/settings"; mkdir -p "$r/.devkit"; pf="$r/.devkit/settings.conf"
printf 'view = off # no tabs\n' > "$pf"
runf "$r" "$f" get view
ok "inline comment after a space is stripped from the value" '[ $rc -eq 0 ] && [ "$out" = off ] && [ -z "$err" ]'
printf 'view = rex\t# tab comment\n' > "$pf"
runf "$r" "$f" get view
ok "inline comment after a tab is stripped from the value" '[ $rc -eq 0 ] && [ "$out" = rex ] && [ -z "$err" ]'
printf 'view = rex#not-a-comment\n' > "$pf"
runf "$r" "$f" get view
ok "a # with no space or tab before it stays part of the value and is malformed" '[ $rc -eq 0 ] && [ "$out" = herdr ] && echo "$err" | grep -qi malformed && echo "$err" | grep -q "$pf:1"'
printf 'role.build = claude # fallback\n' > "$pf"
runf "$r" "$f" role build
ok "role resolution strips an inline comment" '[ $rc -eq 0 ] && [ "$out" = "claude " ] && [ -z "$err" ]'
printf 'view = off # no tabs\n' > "$pf"
runf "$r" "$f" set view rex
ok "set keeps an inline comment after the value" '[ $rc -eq 0 ] && grep -qx "view = rex # no tabs" "$pf"'
printf 'view = herdr\t# tab kept\n' > "$pf"
runf "$r" "$f" set view off
ok "set keeps an inline comment after a tab" '[ $rc -eq 0 ] && [ "$(cat "$pf")" = "$(printf "view = off\t# tab kept")" ]'

# --- an existing but unreadable settings file (or a folder) is an error, never silently ignored
r=$(newrepo); f="$r/bin/settings"; hu="$t/home-unread"; huf="$hu/.config/dev-kit/settings.conf"
mkdir -p "$hu/.config/dev-kit"; printf 'role.build = claude\nview = rex\n' > "$huf"; chmod 000 "$huf"
runf "$r" env HOME="$hu" "$f" show
ok "unreadable computer file: show exits 2 and names the file" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$huf" && [ -z "$out" ]'
runf "$r" env HOME="$hu" "$f" get view
ok "unreadable computer file: get exits 2 and names the file" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$huf" && [ -z "$out" ]'
runf "$r" env HOME="$hu" "$f" role build
ok "unreadable computer file: role exits 2 and names the file" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$huf" && [ -z "$out" ]'
runf "$r" env HOME="$hu" "$f" is speed-gate
ok "unreadable computer file: is exits 2 and names the file" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$huf"'
runf "$r" env HOME="$hu" "$f" check
ok "unreadable computer file: check exits 1 and names the file" '[ $rc -eq 1 ] && echo "$err" | grep -qF "$huf"'
runf "$r" env HOME="$hu" "$f" test
ok "unreadable computer file: test exits 2 and names the file" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$huf" && [ -z "$out" ]'
runf "$r" env HOME="$hu" "$f" set --computer view rex
ok "unreadable computer file: set exits 2 and names the file" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$huf"'
chmod 600 "$huf"
ok "unreadable computer file: set left it unchanged" '[ "$(cat "$huf")" = "$(printf "role.build = claude\nview = rex")" ]'

hd="$t/home-dir"; hdf="$hd/.config/dev-kit/settings.conf"; mkdir -p "$hdf"
runf "$r" env HOME="$hd" "$f" check
ok "computer settings path that is a folder: check exits 1 and names it" '[ $rc -eq 1 ] && echo "$err" | grep -qF "$hdf"'
runf "$r" env HOME="$hd" "$f" role build
ok "computer settings path that is a folder: role exits 2 and names it" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$hdf"'
runf "$r" env HOME="$hd" "$f" set --computer view rex
ok "computer settings path that is a folder: set exits 2 and names it" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$hdf"'

r2=$(newrepo); f2="$r2/bin/settings"; mkdir -p "$r2/.devkit"; pf2="$r2/.devkit/settings.conf"
printf 'view = off\n' > "$pf2"; chmod 000 "$pf2"
runf "$r2" "$f2" get view
ok "unreadable project file: get exits 2 and names the file" '[ $rc -eq 2 ] && echo "$err" | grep -qF "$pf2" && [ -z "$out" ]'
runf "$r2" "$f2" check
ok "unreadable project file: check exits 1 and names the file" '[ $rc -eq 1 ] && echo "$err" | grep -qF "$pf2"'
chmod 600 "$pf2"

# --- HOME unset or empty: no computer file; never fall back to the current folder
r=$(newrepo); f="$r/bin/settings"; cw="$t/cwd-home"; mkdir -p "$cw/.config/dev-kit"
printf 'role.build = claude\nview = off\n' > "$cw/.config/dev-kit/settings.conf"
out=$(cd "$cw" && env -u HOME -u DEVKIT_DIR -u DEVKIT_TASK "$f" get role.build 2>"$t/err"); rc=$?
ok "HOME unset: get ignores .config in the current folder and uses the kit" '[ $rc -eq 0 ] && [ "$out" = opencode:scratch/build-model ] && [ ! -s "$t/err" ]'
out=$(cd "$cw" && env -u DEVKIT_DIR -u DEVKIT_TASK HOME= "$f" get view 2>"$t/err"); rc=$?
ok "HOME empty: get ignores .config in the current folder and uses the kit" '[ $rc -eq 0 ] && [ "$out" = herdr ] && [ ! -s "$t/err" ]'
(cd "$cw" && env -u HOME -u DEVKIT_DIR -u DEVKIT_TASK "$f" set --computer view rex >"$t/out" 2>"$t/err"); rc=$?
ok "HOME unset: set --computer exits 2" '[ $rc -eq 2 ] && [ -s "$t/err" ]'
ok "HOME unset: set --computer leaves the folder file alone" '[ "$(cat "$cw/.config/dev-kit/settings.conf")" = "$(printf "role.build = claude\nview = off")" ]'
(cd "$cw" && env -u DEVKIT_DIR -u DEVKIT_TASK HOME= "$f" set --computer view rex >"$t/out" 2>"$t/err"); rc=$?
ok "HOME empty: set --computer exits 2 and leaves the folder file alone" '[ $rc -eq 2 ] && [ "$(cat "$cw/.config/dev-kit/settings.conf")" = "$(printf "role.build = claude\nview = off")" ]'
runf "$r" env -u HOME "$f" set view rex
ok "HOME unset: project set still works and writes under the project" '[ $rc -eq 0 ] && [ "$(cd "$r" && env -u HOME -u DEVKIT_DIR -u DEVKIT_TASK "$f" get view)" = rex ]'

# --- detect and test strip control and escape characters from what a CLI wrote
r=$(newrepo); f="$r/bin/settings"; dbin="$t/detect-esc-bin"; mkdir -p "$dbin"
cat > "$dbin/opencode" <<'S'
#!/usr/bin/env bash
if [ "${1:-}" = models ]; then
  printf 'opencode-go/x\033[2J\nopencode-go/y\033[31m\nopencode-go/z\033]0;title\007\001\n'
else
  echo 'opencode 1.0'
fi
S
cat > "$dbin/codex" <<'S'
#!/usr/bin/env bash
printf '\033[31mversion exploded\033[0m\001\n' >&2
exit 1
S
cat > "$dbin/claude" <<'S'
#!/usr/bin/env bash
echo 'claude 2.1.0'
S
chmod +x "$dbin/opencode" "$dbin/codex" "$dbin/claude"
out=$(cd "$r" && env PATH="$dbin:/usr/bin:/bin" "$f" detect 2>&1); rc=$?
ok "detect strips escape sequences and control characters from model lines" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -qx "  opencode-go/x" && printf "%s\n" "$out" | grep -qx "  opencode-go/y" && printf "%s\n" "$out" | grep -qx "  opencode-go/z"'
ok "detect strips escape sequences from a CLI error line" '[ $rc -eq 0 ] && printf "%s\n" "$out" | grep -qx "codex  installed  version failed: version exploded"'
ok "detect output carries no control or escape characters" '[ "$(printf "%s" "$out" | LC_ALL=C tr -cd "\000-\010\013-\037\177" | wc -c | tr -d " ")" -eq 0 ]'
ebin="$t/test-esc-bin"; mkdir -p "$ebin"
printf '#!/usr/bin/env bash\nprintf "\\033[31mfirst error\\033[0m\\001\\n" >&2\nexit 1\n' > "$ebin/claude"; chmod +x "$ebin/claude"
out=$(cd "$r" && env PATH="$ebin:/usr/bin:/bin" "$f" test claude 2>&1); rc=$?
ok "test failure line strips escape sequences and control characters" '[ $rc -eq 1 ] && [ "$out" = "FAIL first error" ]'
ok "test printed line carries no control or escape characters" '[ "$(printf "%s" "$out" | LC_ALL=C tr -cd "\000-\010\013-\037\177" | wc -c | tr -d " ")" -eq 0 ]'
printf '#!/usr/bin/env bash\nprintf "\\033[32mstdout error\\033[0m\\n"\nexit 3\n' > "$ebin/claude"
out=$(cd "$r" && env PATH="$ebin:/usr/bin:/bin" "$f" test claude 2>&1); rc=$?
ok "test stdout error line strips escape sequences too" '[ $rc -eq 1 ] && [ "$out" = "FAIL stdout error" ]'

# --- set locks the file being written; concurrent writes serialize, dead locks are taken over, signals clean up
r=$(newrepo); f="$r/bin/settings"; hc6="$t/home-conc"; cf="$hc6/.config/dev-kit/settings.conf"
mkdir -p "$hc6/.config/dev-kit"
mvbin="$t/conc-mv-bin"; mkdir -p "$mvbin"; MV=$(sysbin mv)
cat > "$mvbin/mv" <<S
#!/usr/bin/env bash
if [ -n "\${MV_WAIT:-}" ]; then
  : > "\${MV_MARK:?}"
  n=0
  while [ ! -e "\$MV_WAIT" ] && [ "\$n" -lt 200 ]; do sleep 0.05; n=\$((n+1)); done # sleep-ok: bounded wait for the test to release this mv
fi
if [ -n "\${MV_SIG_GO:-}" ]; then
  printf '%s\n' "\$\$" > "\${MV_SIG_PID:?}"
  : > "\${MV_SIG_MARK:?}"
  n=0
  while [ ! -e "\$MV_SIG_GO" ] && [ "\$n" -lt 200 ]; do sleep 0.05; n=\$((n+1)); done # sleep-ok: bounded wait for the test to release this mv
fi
exec "$MV" "\$@"
S
chmod +x "$mvbin/mv"
mark="$t/conc.mark"; go="$t/conc.go"; rm -f "$mark" "$go"
printf '# pad\nview = herdr\n' > "$cf"
env PATH="$mvbin:$PATH" HOME="$hc6" MV_WAIT="$go" MV_MARK="$mark" "$f" set --computer view rex >/dev/null 2>&1 & a=$!
n=0; while [ ! -e "$mark" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll until the first writer reaches mv
env PATH="$mvbin:$PATH" HOME="$hc6" "$f" set --computer asked yes >/dev/null 2>&1 & b=$!
sleep 0.3 # sleep-ok: let the second writer reach the lock or finish before releasing the first
: > "$go"
wait "$a"; ra=$?; wait "$b"; rb=$?
v=$(HOME="$hc6" "$f" get view); k=$(HOME="$hc6" "$f" get asked)
ok "two concurrent set calls both land" '[ "$ra/$rb/$v/$k" = "0/0/rex/yes" ]'
ok "concurrent set leaves no lock, guard or temp file" '[ ! -e "$cf.lock" ] && [ ! -d "$cf.lock.guard" ] && ! ls "$hc6/.config/dev-kit"/settings.conf.tmp.* >/dev/null 2>&1'

printf 'view = herdr\n' > "$cf"
ln -s "999999 dead" "$cf.lock"; mkdir -p "$cf.lock.guard"; printf '999999 dead\n' > "$cf.lock.guard/owner"
out=$(HOME="$hc6" "$f" set --computer view rex 2>"$t/err"); rc=$?
ok "a dead owner lock and guard are taken over" '[ $rc -eq 0 ] && [ "$(HOME="$hc6" "$f" get view)" = rex ] && [ "$(cat "$cf")" = "view = rex" ]'
ok "taking over a dead lock removes the lock, guard and temp" '[ ! -e "$cf.lock" ] && [ ! -d "$cf.lock.guard" ] && ! ls "$hc6/.config/dev-kit"/settings.conf.tmp.* >/dev/null 2>&1'

sleep 30 & hp=$!; own="$hp $(LC_ALL=C TZ=UTC ps -o lstart= -p "$hp")" # sleep-ok: fake live lock owner held until the test ends
printf 'view = herdr\n' > "$cf"; ln -sfn "$own" "$cf.lock"
wait "$lwt"; read -r rc took < "$t/lw.res"
ok "a live lock times out after about 10s with exit 2 naming the lock" '[ $rc -eq 2 ] && grep -qF "$lwf.lock" "$t/lw.err" && [ "$took" -ge 9 ]'
ok "a live lock timeout leaves the holder lock and the file unchanged" '[ "$(readlink "$lwf.lock")" = "$lwown" ] && [ "$(cat "$lwf")" = "view = herdr" ] && ! ls "$lw/.config/dev-kit"/settings.conf.tmp.* >/dev/null 2>&1'
kill "$lwp" 2>/dev/null

HOME="$hc6" "$f" set --computer view rex >"$t/out" 2>"$t/err" & sp=$!
sleep 0.3 # sleep-ok: let the waiter enter its lock wait
kill -TERM "$sp" 2>/dev/null; wait "$sp"; rc=$?
ok "TERM while waiting exits 143 and leaves no own lock, guard or temp" '[ $rc -eq 143 ] && [ "$(readlink "$cf.lock")" = "$own" ] && [ ! -d "$cf.lock.guard" ] && ! ls "$hc6/.config/dev-kit"/settings.conf.tmp.* >/dev/null 2>&1 && [ "$(cat "$cf")" = "view = herdr" ]'
rm -f "$cf.lock"
kill "$hp" 2>/dev/null; wait "$hp" 2>/dev/null

sm="$t/sig.mark"; sg="$t/sig.go"; spf="$t/sig.pid"; rm -f "$sm" "$sg" "$spf"
sigbin="$t/sig-cp-bin"; mkdir -p "$sigbin"; CP=$(sysbin cp)
cat > "$sigbin/cp" <<S
#!/usr/bin/env bash
printf '%s\n' "\$\$" > "\${SIG_PID:?}"
: > "\${SIG_MARK:?}"
n=0
while [ ! -e "\${SIG_GO:-/nonexistent}" ] && [ "\$n" -lt 200 ]; do sleep 0.05; n=\$((n+1)); done # sleep-ok: bounded wait for the test to release this cp
exec "$CP" "\$@"
S
chmod +x "$sigbin/cp"
printf 'view = herdr\n' > "$cf"
HOME="$hc6" PATH="$sigbin:$PATH" SIG_GO="$sg" SIG_MARK="$sm" SIG_PID="$spf" "$f" set --computer asked yes >/dev/null 2>&1 & sp=$!
n=0; while [ ! -e "$sm" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded poll until the writer is copying its temp
kill -TERM "$sp" 2>/dev/null; : > "$sg"; wait "$sp"; rc=$?
ok "TERM while writing exits 143 and leaves no lock or temp" '[ $rc -eq 143 ] && [ ! -e "$cf.lock" ] && [ ! -d "$cf.lock.guard" ] && ! ls "$hc6/.config/dev-kit"/settings.conf.tmp.* >/dev/null 2>&1 && [ "$(cat "$cf")" = "view = herdr" ]'
mpid=$(cat "$spf" 2>/dev/null); n=0; while [ -n "$mpid" ] && kill -0 "$mpid" 2>/dev/null && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n+1)); done # sleep-ok: bounded wait for the test cp child to exit

# --- always-on is switched on only per project; computer or kit on counts as off with a warning
r=$(newrepo); f="$r/bin/settings"; touch "$r/GOALS.md"; printf '#!/bin/sh\n' > "$r/bin/mutate"; chmod +x "$r/bin/mutate"
runf "$r" "$f" set feature.always-on.limit 5
ha7="$t/home-ao"; mkdir -p "$ha7/.config/dev-kit"; haf="$ha7/.config/dev-kit/settings.conf"
runf "$r" env HOME="$ha7" "$f" set --computer feature.always-on on
ok "set --computer refuses always-on on with exit 2 naming the project rule" '[ $rc -eq 2 ] && echo "$err" | grep -qi "per project" && echo "$err" | grep -q GOALS.md && [ ! -e "$haf" ]'
runf "$r" "$f" set --kit feature.always-on on
ok "set --kit refuses always-on on with exit 2 naming the project rule" '[ $rc -eq 2 ] && echo "$err" | grep -qi "per project" && echo "$err" | grep -q GOALS.md'
ok "set --kit refusal leaves the kit feature off" 'grep -qx "feature.always-on = off" "$r/settings.conf"'
printf 'feature.always-on = on\nfeature.always-on.limit = 5\n' > "$haf"
runf "$r" env HOME="$ha7" "$f" get feature.always-on
ok "computer always-on on counts as off with a warning naming the file" '[ $rc -eq 0 ] && [ "$out" = off ] && echo "$err" | grep -q WARN && echo "$err" | grep -qF "$haf"'
runf "$r" env HOME="$ha7" "$f" is always-on
ok "computer always-on on makes is always-on exit 1" '[ $rc -eq 1 ] && echo "$err" | grep -q WARN'
runf "$r" env HOME="$ha7" "$f" check
ok "computer always-on on warns but check still exits 0 when the rest is valid" '[ $rc -eq 0 ] && echo "$err" | grep -q WARN && echo "$err" | grep -qF "$haf"'
runf "$r" env HOME="$ha7" "$f" set --computer feature.always-on off
ok "set --computer always-on off is still allowed" '[ $rc -eq 0 ] && grep -qx "feature.always-on = off" "$haf"'
k7="$t/kit-ao.conf"; write_kit "$k7"; sed 's/^feature.always-on = off$/feature.always-on = on/' "$k7" > "$k7.new" && mv "$k7.new" "$k7"
runf "$r" env HOME="$ha7" DEVKIT_SETTINGS="$k7" "$f" get feature.always-on
ok "kit always-on on counts as off with a warning naming the kit file" '[ $rc -eq 0 ] && [ "$out" = off ] && echo "$err" | grep -q WARN && echo "$err" | grep -qF "$k7"'
runf "$r" env HOME="$ha7" DEVKIT_SETTINGS="$k7" "$f" is always-on
ok "kit always-on on makes is always-on exit 1" '[ $rc -eq 1 ] && echo "$err" | grep -q WARN'

# --- writing the project file keeps .devkit out of git, like ledger start
r=$(newrepo); f="$r/bin/settings"; printf 'my-sentinel\n' >> "$r/.git/info/exclude"
runf "$r" "$f" set view rex
ok "project set adds .devkit/ to the repo's local git exclude" '[ $rc -eq 0 ] && grep -qx "\.devkit/" "$r/.git/info/exclude"'
ok "project set keeps the existing exclude entries" 'grep -qx "my-sentinel" "$r/.git/info/exclude"'
ok "project set leaves .devkit out of git status" '[ -z "$(git -C "$r" status --porcelain -- .devkit)" ]'
runf "$r" "$f" set view herdr
ok "a second project set does not duplicate the exclude entry" '[ "$(grep -cx "\.devkit/" "$r/.git/info/exclude")" -eq 1 ]'
r2=$(newrepo); f2="$r2/bin/settings"
runf "$r2" "$f2" mark-asked
ok "mark-asked keeps .devkit out of git too" '[ $rc -eq 0 ] && grep -qx "\.devkit/" "$r2/.git/info/exclude"'
r3=$(newrepo); f3="$r3/bin/settings"
runf "$r3" "$f3" set --computer view rex
ok "computer set does not add a project exclude" '! grep -qx "\.devkit/" "$r3/.git/info/exclude" 2>/dev/null'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
