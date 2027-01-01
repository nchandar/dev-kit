# Desks, usage and swarms

Guide to what `feat/desks` added: what each part is for, when to use it, when not to. Commands live in `~/.agents/dev-kit/bin/`.

## 1. Desk vs spawn vs spawn --lead

| | `bin/desk` | `bin/spawn` | `bin/spawn --lead` |
|---|---|---|---|
| What it is | Long-lived Claude lead in its own workspace | One worker that finishes one brief | Long-lived worker lead inside one task |
| Where it runs | Own Rex session or herdr workspace | Rex window or herdr tab in your session, else headless | Tab in your session, else headless |
| Workspace | Own worktree `<repo>/.devkit/desks/<name>`, branch `desk/<name>` | Current tree; `--worktree` gives `devkit/<task>-<id>` | Own worktree, branch `devkit/<task>-<id>` |
| How it reports | `bin/desk list`; desktop notification when it needs you; you talk to it | Handoff file; parent accepts or rejects | Handoff file with commits and PR drafts; parent accepts or rejects |
| Ends when | You run `bin/desk close <name>` | Brief is done or it fails or times out | Brief is done or it fails or times out |
| Use it for | One deliverable you return to over time, in its own session | One question or slice you need back | One build that spawns its own helpers and returns branches |
| Example | "Open a desk for the billing refactor." | "Have a codex instance review this diff." | "Give this task a lead to build the slice." |

- Not for: desks are Claude only and not for a quick one-step task; an ordinary spawn is one brief, not a conversation across turns; `spawn --lead` is still a task worker you accept, not a separate workspace you steer.
- `spawn --lead` implies its own worktree, counts against `DEVKIT_MAX_LEADS` and `DEVKIT_TIMEOUT`, and its branch must contain the default branch tip before `bin/ledger accept`.
- "Open a desk for X" in dev-mode runs `bin/desk open`, not a route in the current session (`skills/dev-mode`).

## 2. Desk commands

| Command | Does | Refuses |
|---|---|---|
| `bin/desk open <name> [--repo PATH] [--mode MODE] [--quiet] [--brief FILE\|--prompt TEXT]` | Creates record, task in the repo's main `.devkit`, worktree and branch, own workspace and `claude -n <name>` at depth 0. `--repo` defaults to this repo; `--mode` defaults to `auto`. Backend selection follows `bin/view` (`view_pick`); `auto` needs a live Rex session for rex, else herdr. Prints worktree, branch, task, workspace. If a later step fails, the record is kept; `close <name> --force` cleans it. | Name not `[a-z][a-z0-9-]{0,30}`; record exists; live session with that name; no backend answered (forced rex without a live session, herdr down, or off); `--brief` and `--prompt` together; unreadable brief. Backend and `HOME`/`DEVKIT_DESK_HOME` failures happen before any record, task, worktree or branch is created. |
| `bin/desk list [--json]` | One row per desk, ordered needs-you, working, idle, gone. Shows status, goal, repo, age, question, helper states (`running`, `unreviewed`, `blocked`; blocked only when the helper's view state is blocked) and last ledger row. Joins `claude agents --json` by desk folder. A desk whose workspace exists and is its own but has no claude session listed in its folder (for example claude is at its folder-trust question) is `needs-you` with question `open the workspace: claude is not running or is asking something`; `desk` never answers it. `gone` means no workspace (closed, missing, or not this desk's). With `feature.usage = on` it also shows `context=<n>` through `bin/usage session` and JSON carries `context` and `context_length`; with `feature.usage = off` (kit default) it has no context column or JSON fields and never calls `bin/usage`. Text and JSON strip ESC and C1 controls from every printed field. | Unknown option. |
| `bin/desk close <name> [--discard] [--force]` | Closes the owned workspace, removes worktree and record; keeps branch `desk/<name>`. `--discard` waives only unmerged commits. `--force` waives all blockers and first saves uncommitted tracked, untracked and ignored non-build work; a second save parents on the previous snapshot so earlier snapshots stay reachable. If the record has no workspace id (an open killed during workspace creation), close finds the workspace by exact desk label. | Helper still running; helper not accepted or rejected in its ledger; uncommitted changes; dirty submodules (even with `--force`; commit or stash inside the submodule first); ignored files that are not build output (`node_modules`, `dist`, `build`, `target`, `.venv`, `__pycache__`, `.next`, `coverage`); commits not in the default branch. Never closes a workspace not labelled for this desk. Never deletes a folder that is not a registered worktree of this repo; it is left untouched. |
| `bin/desk reopen <name> [--fresh]` | Opens a new workspace with the stored mode and env, then `claude --continue`. `--fresh` starts a new session from the desk task's `state.md` plus the stored goal. | Unknown desk; a session is already live in the desk folder; worktree missing; stored backend is not rex or herdr; closing the old owned workspace fails. |

Inside a desk: `DEVKIT_DESK=<name>`, `DEVKIT_DIR` is the repo's main `.devkit`, `DEVKIT_VIEW` is the backend, `CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS=150000`; `DEVKIT_TASK`, `DEVKIT_DEPTH` and `DEVKIT_WORKER` are unset, never 0.

Recover work saved by `close --force` (the ref is the latest snapshot; each snapshot's parent is the previous snapshot for the same desk, so earlier saves stay reachable):
- See what the latest save holds: `git show --stat refs/devkit/desks/<name>`
- List earlier saves: `git log --oneline refs/devkit/desks/<name>`
- Restore those files into a checkout: `git restore --source=refs/devkit/desks/<name> -- .`
- Committed work is on `desk/<name>`, which close keeps. A clean desk writes no ref.

## 3. Automatic behaviour

| Automatic thing | When it runs | Trigger | Turn it off |
|---|---|---|---|
| Desktop notification | When a desk needs you, never on idle or done | Claude `Notification` hook in the desk's `settings.json` fires `bin/desk notify <name>` on `permission_prompt`, `elicitation_dialog` or `agent_needs_input` | Open the desk with `--quiet` (stored in the record). |
| Swarm default | Every dev-mode route and dev-spawn | `feature.swarm = on` in kit `settings.conf`; dev-mode rule 4 and the dev-spawn Swarm section fan independent work out without asking | `bin/settings set feature.swarm off` (project) or with `--computer`. |
| Usage snapshot (opt-in) | With `feature.usage = on`, end of a launched `bin/spawn` worker (done, failed, timeout, killed), before an opencode session is deleted | `bin/spawn` runs `bin/usage snap <task> <id> <cli> [session]` for claude, opencode and codex and writes `<task>/run/<id>.usage`; a failed snapshot keeps the opencode session | `bin/settings set feature.usage off` (kit default is off). Off runs no snapshot at all and deletes the opencode session as before the usage branch. Needs python3. Skipped with `DEVKIT_DRYRUN` and when `bin/usage` is not executable. |
| Worktree lock | Around `git worktree add` in `bin/spawn --worktree`, `spawn --lead` and `bin/desk open` | One `<git-common-dir>/devkit-worktree.lock` per repo; waits up to 10 s, steals a dead or reused owner, retries the add once | No switch; always on when a worktree is created. |
| Desk lock | Around `bin/desk open`, `close` and `reopen` for one desk | One `<desk home>/.<name>.lock` per desk via `wt_lock_acquire`; concurrent commands for the same desk serialize, different desks run in parallel | No switch; always on. |
| Helper placement | When spawn runs inside a desk (`DEVKIT_DESK` set) | Helpers open in the desk's workspace on Rex and herdr; herdr helper names get `<desk>_<id>` (desk names have no `_`, so the join is unambiguous; cut to at most 32 chars with a checksum); `<task>/run/<id>.desk` records the desk name for `desk list` and `close` | No switch; applies only to helpers spawned inside a desk. |

## 4. Measuring with bin/usage

| Question | Command | Reads |
|---|---|---|
| Per worker in a task | `bin/usage [-t <task>] [--json]` | Claude transcript plus subagents, opencode export, or saved `run/<id>.usage`; spawn and accept ledger rows |
| Per role and model | `bin/usage roles [-t <task>] [--json]` | Same sources, grouped by role and model; adds `workers`, `accepted`, `total_tokens`, `tokens_per_accepted` |
| A desk or other session | `bin/usage session <jsonl\|id> [--json]`; `bin/usage session --batch [--json]` reads one target per line on stdin | Claude transcript path or session id, or an opencode `ses_*` id; batch prints `<label>\t<cli>\t<last_context>` per line |
| Save a snapshot now | `bin/usage snap <task> <id> <cli> [session-id]` | Same sources; writes `<task>/run/<id>.usage` |

`bin/usage` run by hand works whether `feature.usage` is on or off. `bin/spawn` writes snapshots only when it is on; `bin/desk list` shows context only when it is on.

| What it measures | How |
|---|---|
| Token use | `fresh_input`, `cache_write`, `cache_read`, `output`; `cache_hit` is `cache_read / (fresh_input + cache_write + cache_read)` |
| Conversation length | `peak_context` (largest input plus cache on a turn) and `last_context` (latest turn); with `feature.usage = on`, `bin/desk list` shows current context as `context=45k` |
| Speed | `wall_seconds` from the task ledger's spawn `running` row to its terminal row |
| Quality | `outcome`: `accepted` or `rejected` from an accept row newer than the spawn row; `unreviewed` when done with no accept row; `no handoff` otherwise |

What it cannot tell:
- Quality beyond the parent's accept or reject row; no model scores the work.
- Codex token counts, which show `unknown`; outcome and wall time still come from the ledger.
- Wall time for a session, a desk's own session, or a run with no ledger rows: `unknown`.
- Tokens for a missing, deleted or broken transcript: `unknown`; broken lines and files are counted in `skipped`.
- It never guesses zero: a missing value is `unknown`.

## 5. Limits

| Limit | Detail |
|---|---|
| Claude desks only | `bin/desk` starts `claude` only. Codex and OpenCode desks are not supported. |
| OpenCode model runs | A model-pinned OpenCode worker runs as `opencode run --auto -m`; its tab attaches to that live session, so you can watch and type. The log shows only if the attach never finds the session. |
| No dashboard or daemon | No background watcher, auto-restart or port index. `bin/desk list` reads records and `claude agents --json` on demand. Records live in `~/.config/dev-kit/desks/<name>/` (`DEVKIT_DESK_HOME` overrides). |
| Close and the task | `bin/desk close` marks the desk's task done only when nothing was recorded in it. Otherwise it stays open and close names it. |
| Notifications | Rex uses macOS `osascript`; herdr uses `herdr notification show`; a missing notifier is a quiet no-op. |
| First desk in a repo | Claude asks whether you trust the folder. Open the workspace and answer; `desk` never answers for you. Until a claude session appears in the desk folder, `bin/desk list` shows `needs-you` with `open the workspace: claude is not running or is asking something`. `gone` means no workspace. |
