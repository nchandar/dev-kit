#!/usr/bin/env bash
# Tests for bin/diagram: usage, validation errors, atomic output, offline page, sample renders.
# Usage: tests/diagram.test.sh
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
d="$here/bin/diagram"
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1   [$2]"; fi; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT

"$d" > "$t/u.out" 2>&1; rc=$?
ok "no args: usage exits 2" '[ $rc -eq 2 ] && grep -q "usage: bin/diagram" "$t/u.out"'
"$d" "$t/absent.json" "$t/o.html" > /dev/null 2>&1
ok "missing spec: exits 1" '[ $? -eq 1 ]'

"$d" --example > "$t/s.json"
ok "--example prints valid-looking JSON" 'grep -q "\"nodes\"" "$t/s.json"'
"$d" "$t/s.json" "$t/o.html" > "$t/ok.out" 2>&1; rc=$?
ok "sample renders" '[ $rc -eq 0 ] && [ -s "$t/o.html" ]'
ok "page embeds the spec and title" 'grep -q "id=\"spec\"" "$t/o.html" && grep -q "<title>Order checkout (sample)</title>" "$t/o.html"'
ok "page is offline: no external url" '! grep -E "src=\"https?:|href=\"https?:|@import|url\(http" "$t/o.html"'
ok "page honors reduced motion" 'grep -q "prefers-reduced-motion" "$t/o.html"'

bad() { # name json expected-message
  printf '%s' "$2" > "$t/b.json"; rm -f "$t/b.html"
  "$d" "$t/b.json" "$t/b.html" > "$t/b.out" 2>&1; rc=$?
  want=$3
  ok "$1: exits 1, names the problem, writes no file" '[ $rc -eq 1 ] && grep -q "$want" "$t/b.out" && [ ! -e "$t/b.html" ]'
}
n='{"id":"a","type":"service","label":"A","col":0,"lane":0}'
m='{"id":"b","type":"database","label":"B","col":1,"lane":0}'
bad "invalid json" '{nope' "invalid JSON"
bad "no nodes" '{"title":"x","nodes":[],"edges":[],"steps":[]}' "nodes must be"
bad "unknown type" "{\"title\":\"x\",\"nodes\":[{\"id\":\"a\",\"type\":\"foo\",\"label\":\"A\",\"col\":0,\"lane\":0}],\"edges\":[{\"from\":\"a\",\"to\":\"a\",\"step\":1}],\"steps\":[{\"caption\":\"c\"}]}" "unknown type foo"
bad "long label" "{\"title\":\"x\",\"nodes\":[{\"id\":\"a\",\"type\":\"service\",\"label\":\"aaaaaaaaaaaaaaaa\",\"col\":0,\"lane\":0},$m],\"edges\":[{\"from\":\"a\",\"to\":\"b\",\"step\":1}],\"steps\":[{\"caption\":\"c\"}]}" "max 14"
bad "unknown edge node" "{\"title\":\"x\",\"nodes\":[$n],\"edges\":[{\"from\":\"a\",\"to\":\"zz\",\"step\":1}],\"steps\":[{\"caption\":\"c\"}]}" "unknown node"
bad "same cell" "{\"title\":\"x\",\"nodes\":[$n,{\"id\":\"b\",\"type\":\"cache\",\"label\":\"B\",\"col\":0,\"lane\":0}],\"edges\":[{\"from\":\"a\",\"to\":\"b\",\"step\":1}],\"steps\":[{\"caption\":\"c\"}]}" "already used"
bad "step with no edge" "{\"title\":\"x\",\"nodes\":[$n,$m],\"edges\":[{\"from\":\"a\",\"to\":\"b\",\"step\":1}],\"steps\":[{\"caption\":\"c\"},{\"caption\":\"d\"}]}" "no edge for step 2"
bad "edge step past steps" "{\"title\":\"x\",\"nodes\":[$n,$m],\"edges\":[{\"from\":\"a\",\"to\":\"b\",\"step\":3}],\"steps\":[{\"caption\":\"c\"}]}" "no edge for step 1"
printf '{"title":"</script>x","nodes":[%s,%s],"edges":[{"from":"a","to":"b","step":1}],"steps":[{"caption":"</script>"}]}' "$n" "$m" > "$t/x.json"
"$d" "$t/x.json" "$t/x.html" > /dev/null 2>&1
ok "script-closing text cannot break out of the page" '[ "$(grep -o "</script>" "$t/x.html" | wc -l | tr -d " ")" -eq 2 ]'
"$d" --gsap "$t/s.json" "$t/g.html" > /dev/null 2>&1
ok "--gsap adds one pinned cdnjs script with integrity" '[ "$(grep -c "cdnjs.cloudflare.com/ajax/libs/gsap/3.12.5/gsap.min.js" "$t/g.html")" -eq 1 ] && grep -q "integrity=\"sha384-" "$t/g.html"'
ok "default page has no gsap script tag" '! grep -q "<script src=" "$t/o.html" && ! grep -q "<!--GSAP-->" "$t/o.html"'
ok "page falls back when gsap is absent" 'grep -q "window.gsap" "$t/o.html" && grep -q "requestAnimationFrame" "$t/o.html"'
"$d" --gsap > /dev/null 2>&1
ok "--gsap alone: usage exits 2" '[ $? -eq 2 ]'
echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
