#!/usr/bin/env bash
# Asserts the CI workflow exists and meets the brief. Usage: tests/ci.test.sh
set -u
here=$(cd "$(dirname "$0")/.." && pwd); wf="$here/.github/workflows/test.yml"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }

ok "workflow file exists"                            '[ -f "$wf" ]'
ok "runs on pull_request"                            '[ -f "$wf" ] && grep -q "pull_request" "$wf"'
ok "runs on push to main"                            '[ -f "$wf" ] && grep -q "push" "$wf" && grep -q "main" "$wf"'
# the arm64 macOS pool left jobs unassigned for 15 min and cancelled them, so the workflow names the Intel pool
job() { awk -v j="  $1:" '$0==j{f=1;next} /^  [a-z]/{f=0} f' "$wf" 2>/dev/null; } # one job's block
ok "matrix job tests over ubuntu and macos"          'job ubuntu | grep -q "runs-on: ubuntu-latest" && job macos-part | grep -q "runs-on: macos-15-intel"'
ok "ubuntu runs the whole suite"                     'job ubuntu | grep -qE "run: tests/run-all.sh$"'
ok "macOS runs four parts and a red one does not stop the others" 'job macos-part | grep -q "part: \[1, 2, 3, 4\]" && job macos-part | grep -qF "tests/run-all.sh --shard \${{ matrix.part }}/4" && job macos-part | grep -q "fail-fast: false"'
ok "the names the main rule requires are kept"       'job ubuntu | grep -qF "name: tests (ubuntu-latest)" && job macos | grep -qF "name: tests (macos-15-intel)"'
ok "the macOS summary always runs and needs every part to succeed" 'job macos | grep -q "needs: macos-part" && job macos | grep -q "if: always()" && job macos | grep -qF "needs.macos-part.result" && job macos | grep -qF "test \"\$RESULT\" = success"'
ok "no job asks for an arm64 macOS runner"           '[ -f "$wf" ] && ! grep -v "^[[:space:]]*#" "$wf" | grep -E "macos-(latest|[0-9]+)([^-0-9]|$)"'
ok "calls tests/run-all.sh"                          '[ -f "$wf" ] && grep -q "tests/run-all.sh" "$wf"'
ok "checkout pinned to a full commit SHA"            '[ -f "$wf" ] && grep -qE "actions/checkout@[0-9a-f]{40}( |$)" "$wf"'
ok "no floating action versions"                     '[ ! -f "$wf" ] || ! grep -qE "uses:[[:space:]]*[^ #]*@v[0-9]" "$wf"'
ok "minimal permissions (contents read)"             '[ -f "$wf" ] && grep -q "contents:[[:space:]]*read" "$wf"'
ok "concurrency cancel-in-progress"                  '[ -f "$wf" ] && grep -q "cancel-in-progress" "$wf"'
ok "timeout-minutes 20"                              '[ -f "$wf" ] && grep -q "timeout-minutes:[[:space:]]*20" "$wf"'
ok "sets git user.name and user.email"              '[ -f "$wf" ] && grep -q "user.name" "$wf" && grep -q "user.email" "$wf"'
ok "runs the model-drift report over models/*/coverage.env" '[ -f "$wf" ] && grep -qF "models/*/coverage.env" "$wf" && grep -q "bin/model-drift" "$wf"'
ok "model drift is informational"                    '[ -f "$wf" ] && grep -A2 "model drift (informational)" "$wf" | grep -q "continue-on-error: true"'
ok "the drift step says why: run the maintain skill" '[ -f "$wf" ] && grep -B2 "model drift (informational)" "$wf" | grep -qi "maintain skill"'
ok "checkout keeps history for the sync commits"    '[ -f "$wf" ] && grep -q "fetch-depth: 0" "$wf"'
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
