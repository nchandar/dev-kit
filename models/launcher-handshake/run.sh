#!/usr/bin/env bash
# Run one TLC config per line and compare the verdict to what the model promises.
# Clean configs must pass; every broken variant must fail the rule it guards.
# Full output goes to <spec>-<cfg>.log (git-ignored); -deadlock is needed because
# a finished run is a legitimate terminal state.
# usage: ./run.sh [spec:cfg...]   (from anywhere; no args runs the whole matrix)
set -u
here=$(cd "$(dirname "$0")" && pwd)
cd "$here" || exit 2
J=${TLA2TOOLS:-$HOME/.local/share/tla/tla2tools.jar}
[ -f "$J" ] || { echo "run: no tla2tools.jar at $J (set TLA2TOOLS)" >&2; exit 2; }
rm -rf states; mkdir -p states
fail=0
expect() { # $1=spec module  $2=cfg stem  $3=expected verdict regex
  local name="$1-$2" line rc
  java -XX:+UseParallelGC -cp "$J" tlc2.TLC -workers 4 -deadlock \
    -metadir "states/$name" -config "$2.cfg" "$1.tla" > "$name.log" 2>&1
  rc=$?
  line=$(grep -m1 -E '^Error: [A-Za-z].*|No error has been found' "$name.log" || true)
  if printf '%s' "$line" | grep -Eq -- "$3"; then
    printf 'ok   %-40s %s\n' "$name" "$line"
  else
    printf 'FAIL %-40s want /%s/ got: %s (rc=%s, log %s.log)\n' "$name" "$3" "${line:-no verdict}" "$rc" "$name"
    fail=$((fail+1))
  fi
}

# clean: the fixed protocol at 2 and 3 actors (one spawn + bootstrap; two runs + bootstrap)
expect LauncherHandshake LauncherHandshake-2actors 'No error has been found'
expect LauncherHandshake LauncherHandshake-3actors 'No error has been found'
# chart projection: 2 actors, the fixed protocol, stale plus clean initial states
expect LauncherHandshakeChart LauncherHandshakeChart 'No error has been found'
# broken copies: each fails the rule its removed mechanism guards
expect LauncherHandshakeNoRemove         broken-NoRemove-2actors           'BootstrapRunsOwnGeneration is violated'
expect LauncherHandshakeNoRemove         broken-NoRemove-respawn-3actors   'BootstrapRunsOwnGeneration is violated'
expect LauncherHandshakeNoRegularCheck   broken-NoRegularCheck-2actors     'BootstrapRunsOwnGeneration is violated'
expect LauncherHandshakePredictableTmp   broken-PredictableTmp-2actors     'TempNeverFollowsSymlink is violated'
expect LauncherHandshakeNoCleanup        broken-NoCleanup-2actors          'NoLauncherAfterCleanRun is violated'
# today's code before s10: a stale file runs and the temp follows a symlink
expect LauncherHandshakeToday today-stale-2actors 'BootstrapRunsOwnGeneration is violated'
expect LauncherHandshakeToday today-3actors       'BootstrapRunsOwnGeneration is violated'
expect LauncherHandshakeToday today-temp-2actors  'TempNeverFollowsSymlink is violated'

[ "$fail" -eq 0 ] || { echo "run: $fail cfg(s) did not match" >&2; exit 1; }
