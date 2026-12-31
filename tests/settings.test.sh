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

# --- show, defaults, get, role and is
r=$(newrepo); f="$r/bin/settings"
runf "$r" "$f" show
ok "show prints every key, its value and source" '[ $rc -eq 0 ] && echo "$out" | grep -q "^role.build = opencode:scratch/build-model  \[kit\]$" && echo "$out" | grep -q "^feature.always-on = off  \[kit\]  # Builds slices in a row\.$" && echo "$out" | grep -q "^view = herdr  \[kit\]$" && echo "$out" | grep -q "^asked = no  \[default\]$"'
ok "show ends each feature line with its first comment line" 'echo "$out" | grep -q "^feature.speed-gate = off  \[kit\]  # Compares speed before and after\.$" && echo "$out" | grep -q "^feature.always-on.limit = 0  \[kit\]  # Most runs for one task\.$"'
ok "show lists every known key" 'for k in role.main role.build role.research role.research-deep role.review1 role.review2 role.hunt1 role.hunt2 role.hunt3 role.judge feature.always-on feature.always-on.limit feature.speed-gate feature.lean asked view; do echo "$out" | grep -q "^$k = " || exit 1; done'
runf "$r" "$f"
ok "no command is the same as show" '[ $rc -eq 0 ] && [ "$out" = "$(cd "$r" && "$f" show)" ]'
ok "list prints one line per known feature, all off" 'echo "$out" | grep -q "^feature.always-on = off" && echo "$out" | grep -q "^feature.speed-gate = off" && echo "$out" | grep -q "^feature.lean = off"'
ok "list shows a description for each feature" 'echo "$out" | grep -q "^feature.always-on = .*# Builds slices in a row" && echo "$out" | grep -q "^feature.speed-gate = .*# Compares speed" && echo "$out" | grep -q "^feature.lean = .*# Lean proofs"'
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
runf "$r" "$f" is feature.speed-gate
ok "is also accepts the full feature key" '[ $rc -eq 1 ]'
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
for n in bash basename cat dirname env git mkdir mv rm tail; do p=$(sysbin "$n") && ln -s "$p" "$sys/$n"; done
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
runf "$r" env DEVKIT_TASK="$T" "$f" mark-asked
ok "mark-asked writes no feature row" '[ $rc -eq 0 ] && [ "$(rows feature "$L")" = 2 ]'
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
out=$(cd "$r" && env PATH="$sbin:/usr/bin:/bin" FAKE_PID_DIR="$t/pidf" DEVKIT_TEST_TIMEOUT=1 "$f" test claude); rc=$?
ok "test timeout exits 1 and prints FAIL timed out" '[ $rc -eq 1 ] && [ "$out" = "FAIL timed out after 1s" ]'
mp=$(cat "$t/pidf/main.pid" 2>/dev/null); cp=$(cat "$t/pidf/child.pid" 2>/dev/null)
n=0; while [ -n "$mp$cp" ] && { kill -0 "${mp:-x}" 2>/dev/null || kill -0 "${cp:-x}" 2>/dev/null; } && [ $n -lt 20 ]; do sleep 0.1; n=$((n+1)); done # sleep-ok: bounded poll for the killed process group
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

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
