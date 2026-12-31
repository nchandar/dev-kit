---
name: dev-review
description: Use when a diff, branch or PR needs review before merge, on correctness, standards and the spec.
disable-model-invocation: true
---
# dev-review

Paths: the `bin/` tools and the `library/` folder live in `~/.agents/dev-kit/`; run tools by that path.

Task: no `DEVKIT_TASK` set? Run `~/.agents/dev-kit/bin/ledger start <slug>` first (it prints your id) and prefix dev-kit commands with `DEVKIT_TASK=<id>`. `<task>` below is `.devkit/tasks/<id>` at the repo root; never write run files anywhere else. Also read `.devkit/memory.md` if it exists.

Open the host todo list (todowrite, TodoWrite or TaskCreate, whichever exists; else a checklist in <task>/state.md) with this checklist verbatim, and tick items as steps finish. A skipped step stays listed with a reason. Run `bin/ledger` after every step (phase=review).

## When to Use
- Before merging or committing a non-trivial diff, after a ship worker returns, or when reviewing a branch or PR.
- Tiny diff: self-review with the same axes and ledger that you did.

**You own:** findings on two axes (Standards and Spec) with a recorded disposition for each.

**Reads:** always library/principles (step 0), library/simplify, library/doubt, library/state, library/deep/blast-radius. If the diff touches security: library/security. If it touches performance: library/performance. If it touches a runtime path: library/observability.

## Checklist
- [ ] 0. Skim library/principles (about 700 tokens); open a deep file only when its trigger matches.
- [ ] 1. Pin the base: `B=$(git merge-base HEAD <base>)`. The diff is `git diff $B` (tracked changes, staged or not) plus untracked files from `git status -s`. Confirm it is non-empty before spawning.
- [ ] 2. Find the spec (issue, `<task>/spec.md`, docs) and the standards (CONTRIBUTING, lint config, AGENTS.md).
- [ ] 3. Brief two scouts, each with the diff command and only its own sources:
  - Standards: repo conventions, then smells (duplication, mystery names, speculative generality, feature envy, shotgun changes). Repo rules override smells. Skip what tooling enforces. Also library/simplify, and library/security or library/performance when the diff touches those.
  - Spec: per requirement, met / partly / missing / extra, with file:line.
- [ ] 4. Run Spec as `@review1` and Standards as `@review2` via dev-spawn (scout shape) in parallel and wait for both reports. Every scout gets `--reviews <author id or cli[:model]>`: spawn refuses the author's own model. One reviewer or hunter on it is fine when another reviewer differs: add `--same-model-ok "<other id> differs"`. None differs: use another job.
- [ ] 4a. Code change? Add bug hunters `@hunt1` to `@hunt3`, same `--reviews`, each with one lens (edge input, signals and concurrency, data loss, callers). They report blocks of `finding:`, `where:`, `cmd:`, `shows:` lines; `bin/prove <reports>` reruns each one. Read only its merged output.
- [ ] 5. Blast radius: follow library/deep/blast-radius for each changed contract.
- [ ] 6. Merge: dedupe, order by severity (bug, regression, standards, nit), drop anything without file:line. Only a shown failure (`bin/prove`, a failing test) or a missed spec requirement blocks; the rest is a nit. At most 2 fix rounds, then decide and ledger why.
- [ ] 6a. Runtime path touched? a changed or added signal has a test asserting it (library/observability).
- [ ] 7. Risky change? library/doubt on your merged conclusion.
- [ ] 8. Each blocker is fixed or accepted with a recorded reason. Re-check the diff after fixes. Closeout: follow library/state. Then close the ledger: `bin/ledger done "<summary>"`, or a `next` row with the first runnable step if work remains.

**Hand off to:** the calling route if any, else the user, to fix blockers; there is no next playbook.

**Reply:** findings ordered by severity, each with file:line; the one safe-because fact with its level; each disposition.

## Rationalizations
| Excuse | Rebuttal |
|---|---|
| "One reviewer is cheaper" | Mixed axes hide spec gaps behind style notes. |
| "Tests passed" | Tests do not catch scope creep or missing requirements. |
| "Nits are noise" | Label them nit and do not block on them. |

## Red Flags
- Findings with no file:line; style opinions presented as bugs.
- Reviewer saw the author's reasoning and agrees with it.
- Reviewing an empty or wrong diff; reviewing only the changed lines, not callers.

## Verification
- Both scout reports exist and cite file:line; every finding has a disposition in the ledger.
- Close the ledger: `bin/ledger done "<summary>"`, or a `next` row with the first runnable step if work remains.
