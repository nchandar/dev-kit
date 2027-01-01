---
name: dev-mode
description: "Entry point for any request: triage type and size, announce the route, hand off to its playbook, stay on route, close with one answer."
---
# dev-mode

Hard rules:
1. Stay on the route until it closes. Answer mid-route questions there. Leaving needs one reason: "leaving <skill> because ...".
2. Only gates pause: unclear requirement (library/grill), push/PR, destructive command, unresolved doubt.
3. Every reply during a route, even off-topic, ends with exact lowercase footer: `route: <skill>, step N/M, next: <step>`.
4. Swarm by default (feature.swarm): fan independent work out with dev-spawn without asking; bin/settings names who does each job.

One ledger task per route (`bin/ledger start <slug>`); playbooks own steps.

## When to Use
- Any request, except dev-spawn workers (`DEVKIT_DEPTH`).
- Instructions outrank this skill; it outranks defaults.

## Checklist
- [ ] 1. Triage, size first: trivial (chat, one-line edit, a command; delegation is never trivial) means type none; else standard/large (unknowns: dev-research first). "open a desk" wins over the type of what follows: run bin/desk open, do not route X in this session. Type: bug or failing test -> dev-debug; new behavior -> dev-feature; structure-only -> dev-refactor; question or spike -> dev-research; skill/prompt change -> dev-eval; review -> dev-review; delegate -> dev-spawn; queued learnings -> dev-learn. No route: status (ketchup), setup (library/recipes/setup-computer). Vague: library/grill (sharpen).
- [ ] 2. Announce `route: <skill>, <size>`; `bin/ledger mode <skill> "<size>"`. None: `route: none`, do it, no ledger.
- [ ] 3. Mixed: one task each, order research, debug, feature; review last.
- [ ] 4. Read ~/.agents/dev-kit/skills/dev-<route>/SKILL.md, then open todo list (AGENTS.md; ToolSearch if deferred); pass route, size, request. Do not copy steps.
- [ ] 5. Follow its Hand off to.
- [ ] 6. Close with its Reply (library/deep/ketchup, library/deep/writing). `bin/ledger done "<summary>"` per task; follow library/state.

## Rationalizations
| Excuse | Rebuttal |
|---|---|
| Footer is noise | No footer, off route. |

## Red Flags
- No footer mid-route; a new route without reason.

## Verification
- A `mode` row per route and `done` row per task; answer has result, evidence, open risks.
- `evals/route.sh` meets its bars.
