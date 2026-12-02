# animated-diagram

## When to Load
- The user wants an animated, ByteByteGo-style architecture, system design or data-flow diagram.
- explain-html needs a flow shown and it has more than a couple of arrows.

## Steps
0. Engine, asked once per project, never per diagram. Read `.devkit/memory.md` for `diagram-engine:`. Missing: ask the user at project start, with a recommendation: "Can diagrams load GSAP from a CDN (a network call)? I recommend no: the built-in offline engine looks the same." Save `diagram-engine: offline` or `gsap-cdn`. Only `gsap-cdn` allows `--gsap`.
1. Read the real code or docs first. Every node and arrow must exist; cite `file:line` in `ref`.
2. `bin/diagram --example > <task>/diagram.json`, then edit the data only. Never edit the renderer.
3. Place nodes on the grid: `col` 0-5 left to right, `lane` 0-5 top to bottom. Never x/y.
4. Types: client, gateway, service, queue, database, cache, external, worker. Each has a fixed icon and color.
5. Edges: `kind` req (solid), res (dashed), async (dotted). `step` numbers play in order; same step moves together.
6. Fit: max 8 nodes per view, label max 14 chars, sub max 22, edge label max 14. Split big systems into views.
7. Lay out so no edge crosses a node: keep linked nodes in adjacent cols, or the same lane.
8. Every step has a `caption` and a one-line `why`. Add `does`, `why`, `breaks` per node for the click panel.
9. `bin/diagram [--gsap] <task>/diagram.json <task>/report.html` (`--gsap` only if approved in step 0). A validation error lists every problem; fix them all.
10. Open it (`open` or `xdg-open`) and look. Play, scrub, click a node, check dark mode.

## Gotchas
- Default output is one offline file. `--gsap` adds one pinned cdnjs script with integrity; the page falls back to the built-in engine if it fails to load. No other libraries.
- Reduced motion shows the finished diagram and the numbered step list, with no animation.
- Optional spec keys: `summary`, `loop`, `decisions[{choice,why,rejected}]`, `open[]`.
- Two edges between the same pair are drawn side by side; use them for request and response.

## Verified
2026-12-01: Chrome, sample spec via bin/diagram: 8 nodes, 9 edges, autoplay and scrub work, dark mode ok.
