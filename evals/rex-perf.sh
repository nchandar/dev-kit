#!/usr/bin/env bash
# Real-rex performance probe: what the view backend's calls cost and what an idle poll spends.
# Needs a running Rex server, the rex CLI on PATH and REX_SESSION set (run it inside a Rex pane).
# Creates its own scratch session and kills it on exit. No tokens. Usage: evals/rex-perf.sh
# Env: EVAL_REX, REX_SESSION, PERF_N (20), PERF_MED_MS (300), PERF_P95_MS (800), EVAL_TIMEOUT (10)
set -u
REX=${EVAL_REX:-rex}; limit=${EVAL_TIMEOUT:-10}; CALLS=0
skip() { printf 'SKIP\trex-perf\t%s\n' "$1"; exit 2; }
command -v "$REX" >/dev/null 2>&1 || skip "rex not installed (tried: $REX)"
[ -n "${REX_SESSION:-}" ] || skip "REX_SESSION is unset; run inside a Rex pane or export it"
command -v perl >/dev/null 2>&1 || { echo "rex-perf: needs perl for a millisecond clock" >&2; exit 2; }
rx() { CALLS=$((CALLS + 1)); "$REX" --timeout "${limit}s" "$@"; }
rx whoami --json >/dev/null 2>&1 || skip "no running Rex server (tried: $REX whoami --json)"

N=${PERF_N:-20}; MED=${PERF_MED_MS:-300}; P95=${PERF_P95_MS:-800}
for v in "$N" "$MED" "$P95"; do case $v in ''|*[!0-9]*) echo "rex-perf: PERF_N, PERF_MED_MS and PERF_P95_MS must be positive integers" >&2; exit 2;; esac; done
[ "$N" -ge 1 ] || { echo "rex-perf: PERF_N must be at least 1" >&2; exit 2; }

S='' tmp='' CPU_SECONDS=''
cleanup() {
  [ -z "${S:-}" ] || "$REX" kill "$S" >/dev/null 2>&1
  [ -z "${tmp:-}" ] || rm -rf "$tmp"
}
trap cleanup EXIT INT TERM HUP
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rex-perf.XXXXXX") || { echo "rex-perf: cannot make a temp dir" >&2; exit 2; }

out=$(rx new "spike-evals-$$" --json 2>&1) || {
  printf 'FAIL\tnew scratch session\t%s\n' "$(printf '%s' "$out" | head -1)"; exit 1; }
S=$(printf '%s' "$out" | sed -n 's/.*"session_id": *"\([^"]*\)".*/\1/p')
[ -n "$S" ] || { printf 'FAIL\tnew scratch session\tno session_id\n'; exit 1; }

jfield() { printf '%s' "$1" | tr '\n' ' ' | sed -n "s/.*\"$2\": *\"\([^\"]*\)\".*/\1/p"; }
jblock() { printf '%s' "$1" | tr '\n' ' ' | sed -n 's/.*"block_ids": *\[ *"\([^"]*\)".*/\1/p'; }
wait_block() { local i=0; while [ "$i" -lt "$2" ]; do rx block inspect -s "$S" "$1" >/dev/null 2>&1 && return 0; i=$((i+1)); sleep 0.5; done; return 1; }
now_ms() { perl -MTime::HiRes=time -e 'printf "%.0f\n", time*1000'; }
stats() { sort -n "$1" | awk '
  { a[NR] = $1 }
  END {
    n = NR
    if (n == 0) { print "n=0 min=0 median=0 p95=0 max=0"; exit }
    if (n % 2) med = a[(n + 1) / 2]; else med = (a[n / 2] + a[n / 2 + 1]) / 2
    r = int(n * 0.95); if (r < n * 0.95) r++; if (r < 1) r = 1; if (r > n) r = n
    printf "n=%d min=%d median=%.1f p95=%d max=%d\n", n, a[1], med, a[r], a[n]
  }'; }
tick() { # file, command...
  local f=$1 t0 t1; shift
  t0=$(now_ms); "$@" >/dev/null 2>&1; t1=$(now_ms)
  printf '%s\n' "$((t1 - t0))" >> "$f"
}
cpu_now() { # sets CPU_SECONDS to cumulative child CPU; `times` must run in this shell, not a subshell
  local f=$tmp/times.out line
  times > "$f" 2>/dev/null
  line=$(sed -n '2p' "$f")
  CPU_SECONDS=''
  [ -n "$line" ] || return 0
  CPU_SECONDS=$(printf '%s\n' "$line" | awk '{ for (i = 1; i <= 2; i++) { gsub(/m/, " ", $i); gsub(/s/, "", $i); split($i, p, " "); s += p[1] * 60 + p[2] } } END { printf "%.3f\n", s }')
}

w=$(rx window new -s "$S" "perf-cat-$$" -c /tmp --focus=false --keep-open --json -- cat 2>&1)
B=$(jblock "$w")
[ -n "$B" ] || { printf 'FAIL\tperf target block\t%s\n' "$(printf '%s' "$w" | head -1)"; exit 1; }
wait_block "$B" 10

for op in program_status inspect capture window_new_close; do : > "$tmp/$op.ms"; done
wn_fail=0 i=1
while [ "$i" -le "$N" ]; do
  tick "$tmp/program_status.ms" rx block call -s "$S" --block "$B" program_status
  tick "$tmp/inspect.ms" rx block inspect -s "$S" "$B"
  tick "$tmp/capture.ms" rx capture -s "$S" -b "$B" --trim
  t0=$(now_ms)
  wo=$(rx window new -s "$S" "perf-w-$i-$$" -c /tmp --focus=false --json -- sh -c 'sleep 30' 2>&1)
  WID=$(jfield "$wo" window_id)
  [ -n "$WID" ] || wn_fail=$((wn_fail + 1))
  [ -z "$WID" ] || rx window close -s "$S" "$WID" >/dev/null 2>&1
  t1=$(now_ms)
  printf '%s\n' "$((t1 - t0))" >> "$tmp/window_new_close.ms"
  i=$((i + 1))
done

bad=0 n=0
res() { n=$((n+1)); if [ "$2" = 0 ]; then printf 'PASS\t%s\t%s\n' "$1" "${3:-}"; else printf 'FAIL\t%s\t%s\n' "$1" "${3:-}"; bad=1; fi; }

printf '# latency in ms\n'
printf '%-18s %4s %6s %8s %6s %6s\n' op n min median p95 max
for op in program_status inspect capture window_new_close; do
  op_n='' op_min='' op_med='' op_p95='' op_max=''
  for kv in $(stats "$tmp/$op.ms"); do
    case $kv in n=*) op_n=${kv#*=};; min=*) op_min=${kv#*=};; median=*) op_med=${kv#*=};; p95=*) op_p95=${kv#*=};; max=*) op_max=${kv#*=};; esac
  done
  printf '%-18s %4s %6s %8s %6s %6s\n' "$op" "$op_n" "$op_min" "$op_med" "$op_p95" "$op_max"
  printf 'perf_%s_n=%s\nperf_%s_min_ms=%s\nperf_%s_median_ms=%s\nperf_%s_p95_ms=%s\nperf_%s_max_ms=%s\n' \
    "$op" "$op_n" "$op" "$op_min" "$op" "$op_med" "$op" "$op_p95" "$op" "$op_max"
  awk -v v="$op_med" -v b="$MED" 'BEGIN { exit !(v < b) }'; med_rc=$?
  res "$op median under ${MED}ms" "$med_rc" "median=${op_med}ms"
  awk -v v="$op_p95" -v b="$P95" 'BEGIN { exit !(v < b) }'; p95_rc=$?
  res "$op p95 under ${P95}ms" "$p95_rc" "p95=${op_p95}ms"
  printf 'perf_%s_median_ok=%s\nperf_%s_p95_ok=%s\n' "$op" "$([ "$med_rc" = 0 ] && echo 1 || echo 0)" "$op" "$([ "$p95_rc" = 0 ] && echo 1 || echo 0)"
done
if [ "$wn_fail" = 0 ]; then pass_rc=0; else pass_rc=1; fi; res "every window new returned a window_id" "$pass_rc" "failures=$wn_fail"

# Idle poll: 15 polls at 2 s, state plus alive (2 rex calls each), and the client CPU they spend.
idle_polls=15
cpu_now; cpu0=$CPU_SECONDS; t0=$(now_ms); calls0=$CALLS
idle_err=0 i=1
while [ "$i" -le "$idle_polls" ]; do
  rx block call -s "$S" --block "$B" program_status >/dev/null 2>&1 || idle_err=$((idle_err + 1))
  rx block inspect -s "$S" "$B" >/dev/null 2>&1 || idle_err=$((idle_err + 1))
  [ "$i" -lt "$idle_polls" ] && sleep 2
  i=$((i + 1))
done
t1=$(now_ms); cpu_now; cpu1=$CPU_SECONDS
idle_calls=$((CALLS - calls0)); idle_ms=$((t1 - t0))
calls_per_min=$(awk -v c="$idle_calls" -v m="$idle_ms" 'BEGIN { if (m > 0) printf "%.1f", c * 60000 / m; else printf "0" }')
calls_per_poll=$(awk -v c="$idle_calls" -v p="$idle_polls" 'BEGIN { printf "%.2f", c / p }')
if [ -n "$cpu0" ] && [ -n "$cpu1" ]; then cpu_s=$(awk -v a="$cpu0" -v b="$cpu1" 'BEGIN { printf "%.3f", b - a }'); else cpu_s=unmeasurable; fi
if [ "$idle_err" = 0 ]; then pass_rc=0; else pass_rc=1; fi; res "idle state and alive calls all succeeded" "$pass_rc" "errors=$idle_err"
if [ "$idle_calls" -le $((idle_polls * 2)) ]; then pass_rc=0; else pass_rc=1; fi; res "idle poll makes at most 2 rex calls per poll" "$pass_rc" "calls=$idle_calls over $((idle_polls)) polls"

printf 'perf_idle_polls=%s\nperf_idle_interval_s=2\nperf_idle_calls=%s\nperf_idle_calls_per_poll=%s\n' "$idle_polls" "$idle_calls" "$calls_per_poll"
printf 'perf_idle_errors=%s\nperf_idle_seconds=%s\nperf_idle_calls_per_min=%s\nperf_idle_cpu_s=%s\n' \
  "$idle_err" "$(awk -v m="$idle_ms" 'BEGIN { printf "%.1f", m / 1000 }')" "$calls_per_min" "$cpu_s"
printf 'perf_med_bar_ms=%s\nperf_p95_bar_ms=%s\n' "$MED" "$P95"
if [ "$bad" = 0 ]; then printf 'perf_result=PASS\n'; exit 0; fi
printf 'perf_result=FAIL\n'; exit 1
