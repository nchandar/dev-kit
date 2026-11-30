# dev-kit

Lean, agent-agnostic. Installed at `~/.agents/dev-kit/`; the `bin/` tools and `library/` folder live there. Pick the route below, read ONLY that skill. First action of any route: read its playbook, then open the host todo list with its checklist verbatim. Claude Code: TaskCreate (deferred, load it with ToolSearch first) or TodoWrite. Codex: update_plan. OpenCode: todowrite. None available: `<task>/state.md`. Tick items as steps finish (skipped steps stay, with a reason). Skills name the `library/<x>.md` files to read at the step that needs them.

## Routes
Route skills are explicit-only playbooks (You own, Reads, Checklist, Hand off to, Reply). dev-mode classifies and reads the playbook by path; a user may also type one directly.
- dev-mode: entry point for any request: triage by type and size, announce the route, hand off to its playbook, close with one answer.
- dev-feature: build a feature: clarify, spec, slices, test-first, review, verify, ship.
- dev-refactor: structure-only change: pin behavior, small green steps, prove output unchanged, keep only what lowers reader load.
- dev-debug: bug or failing test: repro, root cause, doubt, regression test, fix.
- dev-research: question or spike; report as .md/.html; changes no code.
- dev-review: Standards + Spec scouts in parallel, blast radius.
- dev-spawn: delegate to sub-agents (parallel and nestable, within the limits in ARCHITECTURE.md).
- dev-eval: test whether a skill or prompt change helps: blind candidates, blind judge, recommendation.
- dev-learn: queued learnings into library edits, merged only with the user's approval.
If a route matches, you MUST use it; never implement directly. Unclear request: library/grill first. Explicit-only support skills, not routes: dev-formal-verification-skill triages ordering, concurrency or lease logic to dev-create-formal-verification-skill or dev-maintain-formal-verification-skill.

## Session start (every new terminal; workers skip it, DEVKIT_TASK is already set)
1. `bin/reconcile` lists this repo's open tasks, one line each. Never share a task with another live session.
2. Resume one (read its `next` row via `bin/reconcile <id>`, write a `start` row) or begin new work: `bin/ledger start <slug>` prints your task id.
3. Keep the id. Prefix every dev-kit command with `DEVKIT_TASK=<id>` (or pass `-t <id>`). `<task>` below means `.devkit/tasks/<id>`; all run files (spec, plan, briefs, handoffs, reports) live there, so parallel sessions and repos never collide.

## Always
- Ledger: `bin/ledger <phase> <decision> <reason> [evidence] [result]` after every step. One append-only TSV file per task at `<task>/ledger.tsv` (columns: time phase decision reason evidence result), never edited or deleted; a wrong call gets a new row that supersedes it. `DEVKIT_LEDGER_MIRROR` also reports to a supervisor. Before stopping write a `next` row with the first runnable step; when finished `bin/ledger done "<summary>"`.
- State: `<task>/state.md` is the current picture (pointers, never copies; `bin/state check`). Durable project facts go in `.devkit/memory.md`. Both stay local, git-ignored. Closeout: `library/state`.
- Context guard: bulk output stays out of your context. Commands: `bin/run <cmd>` (log + short summary, no agent). Reading, review, independent work: a dev-spawn worker on any CLI ("open a codex instance and run X"). Take back summaries and paths only.
- Done means `library/verify` evidence, never "it builds".
- Before any push, run `tests/run-all.sh` on Ubuntu (OrbStack `ci-ubuntu`, recipe `ubuntu-ci-precheck`); CI runs ubuntu and macOS.
- State assumptions; stop and ask on conflicting requirements; push back on bad ideas; keep it simple; touch only what was asked.
- The main agent spawns; a worker may spawn too until the depth limit (`DEVKIT_MAX_DEPTH`). Workers report up via handoff files.
- Workers run interactive in a view (`DEVKIT_MODE=auto`): a Rex window or herdr tab per `DEVKIT_VIEW` (`herdr` default, `rex`, or `auto` picking Rex inside a Rex pane); headless is only the fallback when herdr is down and no Rex session is set, or when you chose `DEVKIT_VIEW=off`. Never pick -p/exec/run by hand.

## Library (read on demand)
grill spec plan tdd debug-method doubt verify quality-bar architecture docs-grounding simplify security performance observability git-ship ui-browser

## Maintaining this file
Anything needing more than a line goes in a skill or library file, never here. `bin/lint-budget` enforces the caps; if it fails, shrink or move content, do not raise the caps.
