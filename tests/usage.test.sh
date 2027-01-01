#!/usr/bin/env bash
# Tests for bin/usage (claude, opencode, codex numbers and ledger outcomes). Usage: tests/usage.test.sh
set -u
unset DEVKIT_DEPTH DEVKIT_TASK DEVKIT_DIR CLAUDE_CODE_SESSION_ID DEVKIT_WORKER DEVKIT_LEDGER_MIRROR
here=$(cd "$(dirname "$0")/.." && pwd); usage="$here/bin/usage"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export HOME="$t/home"; mkdir -p "$HOME"
export DEVKIT_DIR="$t/devkit"
fakebin="$t/fakebin"; mkdir -p "$fakebin"
export FAKE_OPENCODE_LOG="$t/opencode.log"
export FAKE_OC_EXPORT="$t/oc_w2.json"
for b in claude rex herdr; do
  printf '#!/usr/bin/env bash\nprintf "%%s %%s\\n" "%s" "$*" >> "%s/calls.log"\nexit 1\n' "$b" "$t" > "$fakebin/$b"
  chmod +x "$fakebin/$b"
done
cat > "$fakebin/opencode" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_OPENCODE_LOG"
if [ "$1" = session ] && [ "$2" = list ]; then
  printf '%s\n' '[{"id":"ses_dk_tk_w2_1700000000","title":"w2"},{"id":"ses_dk_other_x_1","title":"x"}]'
  exit
fi
if [ "$1" = session ] && [ "$2" = export ]; then
  if [ "$3" = ses_dk_tk_w2_1700000000 ]; then cat "$FAKE_OC_EXPORT"; exit; fi
  echo "no such session" >&2
  exit 1
fi
exit 1
S
chmod +x "$fakebin/opencode"
export PATH="$fakebin:$PATH"

jf() { python3 -c '
import json,sys
d=json.load(open(sys.argv[1]))
for k in sys.argv[2:]:
    d=d[k] if isinstance(d,dict) else None
if isinstance(d,bool): print("true" if d else "false")
elif isinstance(d,(dict,list)): print(json.dumps(d,sort_keys=True))
elif d is None: print("null")
else: print(d)
' "$@"; }
wfield() { python3 -c '
import json,sys
d=json.load(sys.stdin)
for x in d:
    if x.get("id")==sys.argv[1]:
        v=x.get(sys.argv[2],"MISSING")
        print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
        break
else: print("NOID")
' "$1" "$2"; }
rfield() { python3 -c '
import json,sys
d=json.load(sys.stdin)
for x in d:
    if x.get("role")==sys.argv[1] and x.get("model")==sys.argv[2]:
        v=x.get(sys.argv[3],"MISSING")
        print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
        break
else: print("NOGROUP")
' "$1" "$2" "$3"; }

# --- ledger and run records for task tk ---
T="tk"; D="$DEVKIT_DIR/tasks/$T"; mkdir -p "$D/run" "$D/briefs"
printf 'time\tphase\tdecision\treason\tevidence\tresult\n' > "$D/ledger.tsv"
cat >> "$D/ledger.tsv" <<'EOF'
2027-01-01T00:00:00Z	spawn	w1 running	cli=claude shape=ship parent=main	.devkit/tasks/tk/briefs/w1.prompt	running
2027-01-01T00:02:00Z	spawn	w1 done	cli=claude shape=ship	.devkit/tasks/tk/handoffs/w1.md	done
2027-01-01T00:02:10Z	accept	w1 accepted	checked		ok
2027-01-01T00:00:00Z	spawn	w2 running	cli=opencode shape=scout parent=main	.devkit/tasks/tk/briefs/w2.prompt	running
2027-01-01T00:01:30Z	spawn	w2 done	cli=opencode shape=scout	.devkit/tasks/tk/handoffs/w2.md	done
2027-01-01T00:00:00Z	spawn	w3 running	cli=claude shape=scout parent=main	.devkit/tasks/tk/briefs/w3.prompt	running
2027-01-01T00:00:30Z	spawn	w3 failed	cli=claude shape=scout	.devkit/tasks/tk/handoffs/w3.md	failed
2027-01-01T00:00:00Z	spawn	w4 running	cli=claude shape=ship parent=main	.devkit/tasks/tk/briefs/w4.prompt	running
2027-01-01T00:00:10Z	spawn	w4 failed	cli=claude shape=ship	.devkit/tasks/tk/handoffs/w4.md	failed
2027-01-01T00:00:20Z	accept	w4 rejected	reproduced		no
2027-01-01T00:00:00Z	spawn	w5 running	cli=claude shape=ship parent=main	.devkit/tasks/tk/briefs/w5.prompt	running
2027-01-01T00:00:05Z	spawn	w5 done	cli=claude shape=ship	.devkit/tasks/tk/handoffs/w5.md	done
2027-01-01T00:00:06Z	accept	w5 accepted	checked		ok
EOF
printf 'claude\tclaude-sonnet-5-6\n' > "$D/run/w1.model"
printf 'opencode\topencode-go/deepseek-v4.1-flash\n' > "$D/run/w2.model"
printf 'claude\tclaude-sonnet-5-6\n' > "$D/run/w4.model"
printf 'claude\tclaude-sonnet-5-6\n' > "$D/run/w5.model"
: > "$D/briefs/w1.prompt"; : > "$D/briefs/w2.prompt"; : > "$D/briefs/w3.prompt"; : > "$D/briefs/w4.prompt"; : > "$D/briefs/w5.prompt"

# --- claude transcripts ---
P="$HOME/.claude/projects/-proj"; mkdir -p "$P"
S1=11111111-1111-1111-1111-111111111111
cat > "$P/$S1.jsonl" <<EOF
{"type":"user","message":{"role":"user","content":"Read $DEVKIT_DIR/tasks/tk/briefs/w1.prompt and follow it."},"timestamp":"2027-01-01T00:00:05Z"}
{"type":"assistant","message":{"id":"msg_a","model":"claude-sonnet-5-6","role":"assistant","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":0,"output_tokens":5}},"timestamp":"2027-01-01T00:00:10Z"}
{"type":"assistant","message":{"id":"msg_a","model":"claude-sonnet-5-6","role":"assistant","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":0,"output_tokens":5}},"timestamp":"2027-01-01T00:00:11Z"}
{"type":"assistant","message":{"id":"msg_b","model":"claude-sonnet-5-6","role":"assistant","usage":{"input_tokens":4,"cache_creation_input_tokens":0,"cache_read_input_tokens":200,"output_tokens":7}},"timestamp":"2027-01-01T00:00:20Z"}
{"type":"assistant","message":{"id":"msg_c","model":"claude-sonnet-5-6","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":20,"cache_read_input_tokens":300,"output_tokens":9}},"timestamp":"2027-01-01T00:00:30Z"}
this line is not json
EOF
mkdir -p "$P/$S1/subagents"
cat > "$P/$S1/subagents/agent-s.jsonl" <<'EOF'
{"type":"assistant","message":{"id":"msg_s","model":"claude-sonnet-5-6","role":"assistant","usage":{"input_tokens":1,"cache_creation_input_tokens":10,"cache_read_input_tokens":100,"output_tokens":3}},"timestamp":"2027-01-01T00:00:25Z"}
EOF
cat > "$P/w3-session.jsonl" <<EOF
{"type":"user","message":{"role":"user","content":"Read $DEVKIT_DIR/tasks/tk/briefs/w3.prompt and follow it."},"timestamp":"2027-01-01T00:00:05Z"}
{"type":"assistant","message":{"id":"msg_w3","model":"claude-sonnet-5-6","role":"assistant","usage":{"input_tokens":1,"cache_creation_input_tokens":10,"cache_read_input_tokens":20,"output_tokens":2}},"timestamp":"2027-01-01T00:00:20Z"}
EOF
cat > "$P/w5-session.jsonl" <<EOF
{"type":"user","message":{"role":"user","content":"Read $DEVKIT_DIR/tasks/tk/briefs/w5.prompt and follow it."},"timestamp":"2027-01-01T00:00:01Z"}
{"type":"assistant","message":{"id":"msg_w5","model":"claude-sonnet-5-6","role":"assistant","usage":{"input_tokens":1,"cache_creation_input_tokens":10,"cache_read_input_tokens":100,"output_tokens":9}},"timestamp":"2027-01-01T00:00:04Z"}
EOF
mkdir -p "$HOME/.claude/projects/-other"
printf 'garbage line\nmore garbage\n' > "$HOME/.claude/projects/-other/broken.jsonl"

# --- opencode export fixture ---
cat > "$FAKE_OC_EXPORT" <<'EOF'
{"info":{"id":"ses_dk_tk_w2_1700000000","model":{"id":"deepseek-v4.1-flash","providerID":"opencode-go"},"tokens":{"input":100,"output":20,"reasoning":5,"cache":{"read":400,"write":10}},"time":{"created":1700000000000,"updated":1700000060000}},"messages":[{"id":"m1","type":"user","text":"go"},{"id":"m2","type":"assistant","tokens":{"input":40,"output":8,"cache":{"read":100,"write":10}}},{"id":"m3","type":"assistant","tokens":{"input":60,"output":12,"cache":{"read":300,"write":0}}}]}
EOF

# --- snap claude: dedupe by message.id, subagents added to totals ---
out=$("$usage" snap "$T" w1 claude 2>&1); rc=$?
ok "snap claude exits 0 and writes run/w1.usage" '[ $rc -eq 0 ] && [ -s "$DEVKIT_DIR/tasks/tk/run/w1.usage" ]'
W1="$DEVKIT_DIR/tasks/tk/run/w1.usage"
ok "snap json has turns deduped plus subagent (4)" '[ "$(jf "$W1" turns)" = "4" ]'
ok "snap json fresh input adds main and subagent (17)" '[ "$(jf "$W1" fresh_input)" = "17" ]'
ok "snap json cache write adds main and subagent (130)" '[ "$(jf "$W1" cache_write)" = "130" ]'
ok "snap json cache read adds main and subagent (600)" '[ "$(jf "$W1" cache_read)" = "600" ]'
ok "snap json output adds main and subagent (24)" '[ "$(jf "$W1" output)" = "24" ]'
ok "snap json peak context is 322" '[ "$(jf "$W1" peak_context)" = "322" ]'
ok "snap json last context is main transcript last (322)" '[ "$(jf "$W1" last_context)" = "322" ]'
ok "snap json cache hit share is 600/747" '[ "$(jf "$W1" cache_hit_share)" = "0.8032" ]'
ok "snap json outcome accepted from ledger" '[ "$(jf "$W1" outcome)" = "accepted" ]'
ok "snap json wall seconds 120 from ledger" '[ "$(jf "$W1" wall_seconds)" = "120" ]'
ok "snap json counts broken line and broken file skipped (2)" '[ "$(jf "$W1" skipped)" = "2" ]'
ok "snap json model from run/w1.model" '[ "$(jf "$W1" model)" = "claude-sonnet-5-6" ]'

# --- snap opencode: list then export, real token shape ---
out=$("$usage" snap "$T" w2 opencode 2>&1); rc=$?
W2="$DEVKIT_DIR/tasks/tk/run/w2.usage"
ok "snap opencode exits 0 and writes run/w2.usage" '[ $rc -eq 0 ] && [ -s "$W2" ]'
ok "snap opencode turns counts assistant messages (2)" '[ "$(jf "$W2" turns)" = "2" ]'
ok "snap opencode fresh input 100" '[ "$(jf "$W2" fresh_input)" = "100" ]'
ok "snap opencode cache write 10" '[ "$(jf "$W2" cache_write)" = "10" ]'
ok "snap opencode cache read 400" '[ "$(jf "$W2" cache_read)" = "400" ]'
ok "snap opencode output 20" '[ "$(jf "$W2" output)" = "20" ]'
ok "snap opencode peak context 360" '[ "$(jf "$W2" peak_context)" = "360" ]'
ok "snap opencode last context 360" '[ "$(jf "$W2" last_context)" = "360" ]'
ok "snap opencode cache hit share 400/510" '[ "$(jf "$W2" cache_hit_share)" = "0.7843" ]'
ok "snap opencode model from export" '[ "$(jf "$W2" model)" = "opencode-go/deepseek-v4.1-flash" ]'
ok "snap opencode called list and export with the dk session id" 'grep -q "session list --format json" "$FAKE_OPENCODE_LOG" && grep -q "session export ses_dk_tk_w2_1700000000" "$FAKE_OPENCODE_LOG"'

# --- table per worker, --json outcomes and wall ---
out=$("$usage" -t "$T" --json); rc=$?
ok "usage -t tk --json exits 0" '[ $rc -eq 0 ]'
ok "worker w1 outcome accepted, wall 120" '[ "$(printf %s "$out" | wfield w1 outcome)" = "accepted" ] && [ "$(printf %s "$out" | wfield w1 wall_seconds)" = "120" ]'
ok "worker w2 outcome unreviewed, wall 90" '[ "$(printf %s "$out" | wfield w2 outcome)" = "unreviewed" ] && [ "$(printf %s "$out" | wfield w2 wall_seconds)" = "90" ]'
ok "worker w3 outcome no handoff, wall 30, live claude turns 1" '[ "$(printf %s "$out" | wfield w3 outcome)" = "no handoff" ] && [ "$(printf %s "$out" | wfield w3 wall_seconds)" = "30" ] && [ "$(printf %s "$out" | wfield w3 turns)" = "1" ]'
ok "worker w3 tokens live from transcript (33 total pieces)" '[ "$(printf %s "$out" | wfield w3 fresh_input)" = "1" ] && [ "$(printf %s "$out" | wfield w3 cache_write)" = "10" ] && [ "$(printf %s "$out" | wfield w3 cache_read)" = "20" ] && [ "$(printf %s "$out" | wfield w3 output)" = "2" ]'
ok "worker w3 model falls back to transcript" '[ "$(printf %s "$out" | wfield w3 model)" = "claude-sonnet-5-6" ]'
ok "worker w4 outcome rejected, wall 10" '[ "$(printf %s "$out" | wfield w4 outcome)" = "rejected" ] && [ "$(printf %s "$out" | wfield w4 wall_seconds)" = "10" ]'
ok "worker w4 missing transcript is unknown, never 0" '[ "$(printf %s "$out" | wfield w4 turns)" = "unknown" ] && [ "$(printf %s "$out" | wfield w4 fresh_input)" = "unknown" ] && [ "$(printf %s "$out" | wfield w4 cache_hit_share)" = "unknown" ]'
ok "worker w5 outcome accepted, wall 5" '[ "$(printf %s "$out" | wfield w5 outcome)" = "accepted" ] && [ "$(printf %s "$out" | wfield w5 wall_seconds)" = "5" ]'
ok "worker w2 role scout and model from model file" '[ "$(printf %s "$out" | wfield w2 role)" = "scout" ] && [ "$(printf %s "$out" | wfield w2 model)" = "opencode-go/deepseek-v4.1-flash" ]'
out=$("$usage" -t "$T"); rc=$?
ok "usage -t tk prints a table with the required columns" '[ $rc -eq 0 ] && printf %s "$out" | grep -q "turns" && printf %s "$out" | grep -q "fresh_input" && printf %s "$out" | grep -q "cache_write" && printf %s "$out" | grep -q "cache_read" && printf %s "$out" | grep -q "peak_context" && printf %s "$out" | grep -q "last_context" && printf %s "$out" | grep -q "cache_hit" && printf %s "$out" | grep -q "wall_seconds" && printf %s "$out" | grep -q "outcome"'
ok "table row w1 shows 80.3%, 120, accepted" 'printf %s "$out" | grep "^w1 " | grep -q "80.3%" && printf %s "$out" | grep "^w1 " | grep -qE "120 +accepted"'
ok "table row w2 shows unreviewed" 'printf %s "$out" | grep "^w2 " | grep -q "unreviewed"'
ok "table row w3 shows no handoff" 'printf %s "$out" | grep "^w3 " | grep -q "no handoff"'
ok "table row w4 shows rejected and unknown" 'printf %s "$out" | grep "^w4 " | grep -q "rejected" && printf %s "$out" | grep "^w4 " | grep -q "unknown"'

# --- roles: summed per role/model, tokens per accepted handoff ---
out=$("$usage" roles -t "$T" --json); rc=$?
ok "usage roles --json exits 0" '[ $rc -eq 0 ]'
ok "ship/claude-sonnet group: workers 3, accepted 2, metrics unknown because w4 is unknown" '[ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 workers)" = "3" ] && [ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 accepted)" = "2" ] && [ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 turns)" = "unknown" ] && [ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 fresh_input)" = "unknown" ] && [ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 cache_write)" = "unknown" ] && [ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 cache_read)" = "unknown" ] && [ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 output)" = "unknown" ] && [ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 total_tokens)" = "unknown" ] && [ "$(printf %s "$out" | rfield ship claude-sonnet-5-6 tokens_per_accepted)" = "unknown" ]'
ok "scout/opencode group: accepted 0, tokens 530, per handoff unknown" '[ "$(printf %s "$out" | rfield scout opencode-go/deepseek-v4.1-flash accepted)" = "0" ] && [ "$(printf %s "$out" | rfield scout opencode-go/deepseek-v4.1-flash total_tokens)" = "530" ] && [ "$(printf %s "$out" | rfield scout opencode-go/deepseek-v4.1-flash tokens_per_accepted)" = "unknown" ]'
ok "scout/claude group: tokens 33, per handoff unknown" '[ "$(printf %s "$out" | rfield scout claude-sonnet-5-6 total_tokens)" = "33" ] && [ "$(printf %s "$out" | rfield scout claude-sonnet-5-6 tokens_per_accepted)" = "unknown" ]'
out=$("$usage" roles -t "$T"); rc=$?
ok "roles table names tokens_per_accepted and shows unknown for a group with an unknown worker" '[ $rc -eq 0 ] && printf %s "$out" | grep -q "tokens_per_accepted" && printf %s "$out" | grep "^ship " | grep -q "unknown" && ! printf %s "$out" | grep "^ship " | grep -q "445.5"'

# --- session command by path, id, and opencode id ---
out=$("$usage" session "$P/$S1.jsonl" --json); rc=$?
ok "session by jsonl path exits 0 and matches w1 totals" '[ $rc -eq 0 ] && [ "$(printf %s "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d[\"turns\"], d[\"fresh_input\"], d[\"cache_write\"], d[\"cache_read\"], d[\"output\"], d[\"peak_context\"], d[\"last_context\"], d[\"skipped\"])")" = "4 17 130 600 24 322 322 1" ]'
out=$("$usage" session "$S1" --json); rc=$?
ok "session by claude id resolves under projects and includes subagents" '[ $rc -eq 0 ] && [ "$(printf %s "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d[\"turns\"], d[\"fresh_input\"])")" = "4 17" ]'
out=$("$usage" session "$S1"); rc=$?
ok "session table prints header and the session id" '[ $rc -eq 0 ] && printf %s "$out" | grep -q "turns" && printf %s "$out" | grep -q "$S1"'
out=$("$usage" session ses_dk_tk_w2_1700000000 --json); rc=$?
ok "session by opencode id exports tokens" '[ $rc -eq 0 ] && [ "$(printf %s "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d[\"cli\"], d[\"turns\"], d[\"fresh_input\"], d[\"cache_write\"], d[\"cache_read\"], d[\"output\"], d[\"peak_context\"])")" = "opencode 2 100 10 400 20 360" ]'
# batch session: one process for many targets, one line each; a missing target is unknown, not a fatal error
out=$(printf '%s\n%s\n%s\n%s\n' "$P/$S1.jsonl" "$S1" "ses_dk_tk_w2_1700000000" "no-such-session" | "$usage" session --batch); rc=$?
ok "batch session prints label, cli and last_context per target and unknown for a missing one" '[ $rc -eq 0 ] && [ "$(printf "%s\n" "$out" | python3 -c "import sys; r=[l.split(chr(9)) for l in sys.stdin.read().splitlines()]; print(len(r), r[0][0], r[0][1], r[0][2], r[1][2], r[2][1], r[2][2], r[3][1], r[3][2])")" = "4 $S1 claude 322 322 opencode 360 unknown unknown" ]'
out=$(printf '%s\n' "$S1" | "$usage" session --batch --json); rc=$?
ok "batch session --json prints a JSON array in input order" '[ $rc -eq 0 ] && [ "$(printf %s "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d), d[0][\"session\"], d[0][\"last_context\"])")" = "1 $S1 322" ]'

# --- codex: unknown unless files carry counts; broken files skipped and counted ---
C="$DEVKIT_DIR/tasks/tc"; mkdir -p "$C/run"
printf 'time\tphase\tdecision\treason\tevidence\tresult\n2027-01-01T00:00:00Z\tspawn\tc1 running\tcli=codex shape=ship parent=main\t.devkit/tasks/tc/briefs/c1.prompt\trunning\nnot a ledger row\n' > "$C/ledger.tsv"
out=$("$usage" snap tc c1 codex 2>&1); rc=$?
ok "snap codex without files exits 0 and writes record" '[ $rc -eq 0 ] && [ -s "$C/run/c1.usage" ]'
ok "codex missing counts are unknown, not 0" '[ "$(jf "$C/run/c1.usage" turns)" = "unknown" ] && [ "$(jf "$C/run/c1.usage" fresh_input)" = "unknown" ] && [ "$(jf "$C/run/c1.usage" peak_context)" = "unknown" ] && [ "$(jf "$C/run/c1.usage" wall_seconds)" = "unknown" ] && [ "$(jf "$C/run/c1.usage" outcome)" = "no handoff" ]'
CS=22222222-2222-2222-2222-222222222222
mkdir -p "$HOME/.codex/sessions/2027/01/01"
cat > "$HOME/.codex/sessions/2027/01/01/rollout-2027-01-01T00-00-00-$CS.jsonl" <<'EOF'
{"timestamp":"2027-01-01T00:00:00Z","type":"session_meta","payload":{"id":"22222222-2222-2222-2222-222222222222"}}
{"timestamp":"2027-01-01T00:00:00Z","type":"token_usage_record","payload":{"response_id":"r1","usage":{"input_tokens":100,"cached_input_tokens":60,"cache_write_input_tokens":0,"output_tokens":20,"reasoning_output_tokens":5,"total_tokens":120}}}
{"timestamp":"2027-01-01T00:00:01Z","type":"token_usage_record","payload":{"response_id":"r1","usage":{"input_tokens":100,"cached_input_tokens":60,"cache_write_input_tokens":0,"output_tokens":20,"reasoning_output_tokens":5,"total_tokens":120}}}
EOF
out=$("$usage" snap tc c2 codex "$CS" 2>&1); rc=$?
ok "snap codex leaves counts unknown (no codex parser)" '[ $rc -eq 0 ] && [ "$(jf "$C/run/c2.usage" turns)" = "unknown" ] && [ "$(jf "$C/run/c2.usage" fresh_input)" = "unknown" ] && [ "$(jf "$C/run/c2.usage" cache_read)" = "unknown" ] && [ "$(jf "$C/run/c2.usage" output)" = "unknown" ]'
printf '{broken snapshot\n' > "$C/run/c3.usage"
out=$("$usage" -t tc --json 2>"$t/tc.err"); rc=$?
ok "broken usage snapshot and ledger row are skipped, counted, no crash" '[ $rc -eq 0 ] && [ "$(printf %s "$out" | wfield c1 skipped)" = "0" ] && [ "$(printf %s "$out" | wfield c2 skipped)" = "0" ] && [ "$(printf %s "$out" | wfield c3 skipped)" = "1" ] && [ "$(printf %s "$out" | wfield c3 turns)" = "unknown" ]'
TS="$DEVKIT_DIR/tasks/ts"; mkdir -p "$TS/run"; printf 'time\tphase\tdecision\treason\tevidence\tresult\n' > "$TS/ledger.tsv"
printf '{"cli":"claude","model":"m","role":"ship","turns":1,"fresh_input":5,"cache_write":0,"cache_read":0,"output":2,"skipped":"bad"}\n' > "$TS/run/s1.usage"
out=$("$usage" -t ts --json 2>"$t/ts.err"); rc=$?
ok "a bad skipped value in a snapshot is counted once, not a traceback" '[ $rc -eq 0 ] && [ "$(printf %s "$out" | wfield s1 skipped)" = "1" ] && [ "$(printf %s "$out" | wfield s1 turns)" = "1" ] && ! grep -q Traceback "$t/ts.err"'
out=$("$usage" -t tc 2>&1); rc=$?
ok "table on a task with broken rows exits 0 and counts the ledger skip once" '[ $rc -eq 0 ] && printf %s "$out" | grep -qx "skipped: 2 broken line(s)/file(s)"'
TV="$DEVKIT_DIR/tasks/tv"; mkdir -p "$TV/run"
printf 'time\tphase\tdecision\treason\tevidence\tresult\n2027-01-01T00:00:00Z\tspawn\tv1 running\tshape=scout\tbrief\trunning\n' > "$TV/ledger.tsv"
printf 'claude\tmodel-x\n' > "$TV/run/v1.model"
printf '{"cli":"unknown","model":"m","role":"scout","turns":1,"fresh_input":5,"cache_write":0,"cache_read":0,"output":2,"skipped":0}\n' > "$TV/run/v1.usage"
out=$("$usage" -t tv --json 2>"$t/tv.err"); rc=$?
ok "a snapshot with cli unknown falls back to the file's cli" '[ $rc -eq 0 ] && [ "$(printf %s "$out" | wfield v1 cli)" = "claude" ]'
TC="$DEVKIT_DIR/tasks/tctl"; mkdir -p "$TC/run"; printf 'time\tphase\tdecision\treason\tevidence\tresult\n' > "$TC/ledger.tsv"
printf '%s\n' '{"cli":"claude","model":"evil\u001b[31mred\u001b[0m\u009b2J\nINJECT","role":"sh\u001b[32mip","turns":1,"fresh_input":5,"cache_write":0,"cache_read":0,"output":2,"skipped":0}' > "$TC/run/x1.usage"
"$usage" -t tctl > "$t/ctl.out" 2>"$t/ctl.err"; rc=$?
ok "worker table output strips control characters from cells" '[ $rc -eq 0 ] && python3 -c "import sys; s=open(sys.argv[1],encoding=\"utf-8\").read(); raise SystemExit(1 if [ord(c) for c in s if (ord(c)<32 and c!=\"\\n\") or 127<=ord(c)<=159] else 0)" "$t/ctl.out" && grep -q "evil" "$t/ctl.out" && ! grep -q "^INJECT" "$t/ctl.out"'
"$usage" roles -t tctl > "$t/ctlroles.out" 2>"$t/ctlroles.err"; rc=$?
ok "roles table output strips control characters from cells" '[ $rc -eq 0 ] && python3 -c "import sys; s=open(sys.argv[1],encoding=\"utf-8\").read(); raise SystemExit(1 if [ord(c) for c in s if (ord(c)<32 and c!=\"\\n\") or 127<=ord(c)<=159] else 0)" "$t/ctlroles.out" && grep -q "sh" "$t/ctlroles.out"'
out=$("$usage" -t nosuchtask 2>"$t/no.err"); rc=$?
ok "unknown task exits 2" '[ $rc -eq 2 ]'

# --- fake claude/rex/herdr must never be called; real HOME untouched ---
ok "no claude, rex or herdr call was made" '[ ! -e "$t/calls.log" ]'
ok "nothing written outside the scratch dirs" '[ -z "$(find "$DEVKIT_DIR" -maxdepth 1 -name "*.jsonl" 2>/dev/null)" ]'

echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
