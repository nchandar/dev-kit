# Settings guide
All switches and models live in `settings.conf`. Playbooks name a job, such as `@build`; the settings say which CLI and model does it.

| File | Applies to | In git |
|---|---|---|
| `<project>/.devkit/settings.conf` | one project | no |
| `~/.config/dev-kit/settings.conf` | this computer | no |
| `settings.conf` in dev-kit | everyone, the default | yes |

For each line, the first file in this table that has it wins. A flag (`--model`) or an environment variable (`DEVKIT_VIEW`) beats all three. A `#` starts a comment only after a space or tab: `view = off # no tabs` means `off`, while `off#no` is malformed. `set` keeps an inline comment when it changes a line.

| To | Run |
|---|---|
| see everything in force and where it was set | `bin/settings` |
| read what one line does | `bin/settings explain feature.always-on` |
| change it for this project | `bin/settings set feature.speed-gate on` |
| change it for this computer | `bin/settings set --computer role.review1 claude` |
| find mistakes | `bin/settings check` |
| see which CLIs are installed here, their versions and listed models | `bin/settings detect` |
| test one CLI or CLI:model with one tiny call | `bin/settings test claude:sonnet` |
| test every distinct choice in force once | `bin/settings test` |

## New computer
Run `/dev-setup` on a new computer or on one already installed. It uses `bin/settings detect` and `bin/settings test`, proposes one choice per job, and saves only `~/.config/dev-kit/settings.conf`.
- `bin/settings detect` is read-only and prints one line per CLI (`claude`, `codex`, `opencode`): installed or not, version, then the models each lists one per indented line when it can list them, else "cannot list models; name one and test it". Each CLI probe is limited to 20 s and a hung or failing CLI is reported without stopping the rest. Control and escape characters from CLI output are stripped. It ends with the computer file's path and whether it exists; with `HOME` empty it says there is no computer file.
- `bin/settings test <cli>[:<model>]` makes one tiny headless call ("Reply with the single word ok") from an empty temp folder with stdin closed. It passes only when a line of the answer, without surrounding punctuation and spaces, is exactly `ok` in any case; ANSI colours around it are fine. It prints `ok` or `FAIL` plus the first error line with control and escape characters stripped; exit 0 pass, 1 fail, 2 usage or CLI not installed. A call is limited to 90 s and its process group is killed at the limit. With no argument it tests each distinct choice in force once.
- `bin/settings check` also warns, with exit still 0, when a job in force names a CLI not installed here, naming the job, the file that set it and `/dev-setup`.
- `bin/setup --check` shows `settings`: ok when the computer file exists and passes `bin/settings check`, else missing with `run /dev-setup`. `bin/setup --apply` does not write settings; it prints the same hint. `--check` also reports the slash command links `install.sh` makes: `~/.claude/commands/dev-setup.md`, and `~/.config/opencode/commands/dev-mode.md` and `dev-setup.md` when opencode is installed. `--apply` offers `install.sh` when one is missing; a real file at one of those paths is left alone and not reported as missing.

## Safety
- A settings file that exists but cannot be read, or is a folder, is an error naming the file. `check` exits 1; `set`, `role`, `is` and other loading commands exit 2; `spawn @job` stops; `bin/setup --check` reports `settings` missing.
- With `HOME` empty or unset there is no computer file. No command looks in the current folder, and `set --computer` exits 2.
- `set` locks the file it writes. Concurrent writes wait and both land; a dead owner's lock is taken over; after 10 s a waiter exits 2 naming the lock. A signal while waiting or writing leaves no lock or temp file.
- Writing the project file adds `.devkit/` to the repo's local git exclude (`.git/info/exclude`), the same way `ledger start` does. Writing the computer or kit file does not.
- `set --computer` and `set --kit` refuse `feature.always-on on` with exit 2: it is switched on per project because it needs that project's `GOALS.md`. An `always-on = on` line in the computer or kit file counts as off with a warning.

## Jobs
| Job | Does | Called by |
|---|---|---|
| `main` | runs a whole build as a lead; last check of an eval winner | dev-spawn, dev-eval |
| `build` | code, tests, bulk work | dev-feature, dev-spawn, dev-eval |
| `research` | reads sources, normal questions | dev-research |
| `research-deep` | reads sources; large, risky or unclear questions | dev-research |
| `review1` | reviews against the spec; doubts a conclusion | dev-review, library/doubt |
| `review2` | reviews against the repo's rules and style | dev-review |
| `hunt1`, `hunt2`, `hunt3` | look for bugs, one angle each | dev-review |
| `judge` | scores blind outputs | dev-eval |

A reviewer on the author's own model misses its own mistakes, so at least one of `review1` and `review2` must differ from `build`. A second one on the same model is allowed and logged.
The chat you type in is whatever you opened. No file can change it.

## always-on
Builds the slices of an approved plan one after another without asking between them.
- **Use it when** the plan is approved and you will be away. Example: 12 small slices overnight, limit 20.
- **It will** run one worker per slice, test the merged result, keep only what passes, and write a ledger row each time.
- **It never** pushes, opens a PR or works on main.
- **It stops** when the plan is done, the run limit is reached, the same slice or two in a row fail, nothing is ready, or you run `bin/always-on stop`.
- **Needs** `GOALS.md` and a limit from 1 to 500: set `feature.always-on.limit` first, then `feature.always-on on`.
- **Code** `bin/always-on`; playbook `library/deep/overnight.md`.

## speed-gate
Compares speed before and after a change.
- **Use it when** speed is a promise of the project. Example: a command that must stay under a second.
- **It will** make agents run `bin/abba --base <base> -- <cmd>` before calling speed work done. Old and new code run in turns, 6 pairs by default, so a busy machine slows both sides alike.
- **It fails** when the new code is more than 10 percent slower and the difference is larger than the noise.
- **Costs** no model tokens; the command runs at least 12 times.
- **Code** `bin/abba`; playbook `library/performance.md`, step 6.

## lean
Reserved for Lean 4, a language for mathematical proofs about code.
- **Today** no playbook uses it, so turning it on changes nothing.
- **Now used instead** TLA+ models, through `dev-formal-verification-skill`.
- **Needs** the `lean` program; installing it needs the user's approval.

## swarm
Fans independent work out to workers without asking first.
- **Use it when** work splits into independent slices, scouts by question, or a risky slice wants a second blind builder. Example: three researchers, two builders, two reviewers.
- **It will** run scouts by question, builders by independent slice (`@build`), two blind builders for risky slices, and reviewers and hunters on the diff, started a few seconds apart. `bin/settings` names who does each job.
- **Off** means one worker at a time.
- **Costs** more tokens at once while workers run in parallel.

## usage
Saves token and time numbers per worker and shows each desk's context length.
- **Use it when** you want `bin/usage` reports and the context column in `bin/desk list`. Example: compare cost per accepted task.
- **It will** make `bin/spawn` save `<task>/run/<id>.usage` when a worker ends, before an opencode session is deleted, and `bin/desk list` show `context=<n>` plus the `context` and `context_length` JSON fields.
- **Off** means `bin/spawn` runs no usage snapshot and `bin/desk list` has no context column or fields and never calls `bin/usage`. `bin/usage` run by hand still works.
- **Needs** python3.

## view
Where worker tabs open: `herdr`, `rex`, `auto` (Rex inside a Rex pane, else herdr) or `off` (no tab, so you cannot watch).
