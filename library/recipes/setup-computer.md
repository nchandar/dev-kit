# setup-computer

## When to Load
- `/dev-setup`, `/dev-mode setup`, or "set up dev-kit on this computer", new or already installed.
- A model or CLI was added or removed here, or a job failed because its model is not available.
- One small change ("use X for reviews")? Skip this: `bin/settings set --computer role.<job> <cli>[:<model>]`.

## Steps
`bin/` means `~/.agents/dev-kit/bin/`; run it from the user's project or home folder.
1. `bin/setup --check`: tools and links. Missing ones: the user runs `bin/setup --apply` in their own terminal (it asks before each write).
2. `bin/settings detect`: the CLIs installed here, the models each one lists. `bin/settings`: the choices in force now and where each was set. Never offer a CLI or model it did not find, unless the user names one.
3. Show one table: job, what it does (`bin/settings explain role.<job>`), the choice now, your proposal, why. Propose by these rules: cheapest good model for build; reviewers and hunters of different families; one of review1 and review2 not on build's model; judge on another CLI or model than build; the strongest model for research-deep only.
4. Ask once: take the proposal, keep what is there, or change named lines. Rerun on a set-up computer: keep is the default, never reset a choice silently.
5. Ask where worker tabs open (`view`). Features stay off here; each project turns on its own.
6. Test before saving: `bin/settings test <cli>[:<model>]` for each distinct choice (one tiny call each). A failure: show it, propose another, ask again.
7. Save with `bin/settings set --computer <key> <value>`. This writes `~/.config/dev-kit/settings.conf` only: never the shared `settings.conf`, never git.
8. `bin/settings check`, then show `bin/settings` as the closing table.

## Gotchas
- Some CLIs cannot list their models; ask the user for the name and let the test decide.
- Only one CLI installed: every job uses it. Say that reviews then need a second model of that CLI.

## Verified
2026-12-30, macOS: detect found 3 CLIs, test passed 5 real models in 16 s and refused a made-up one, set, check and show worked. The talk with the user (steps 3 to 5) was done by hand, not through the command.

Source: user request 2026-12-30, different computers have different models
