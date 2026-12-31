# Goals

## Priorities
1. Correctness (measure: every finding fixed has a failing test first, tests/run-all.sh green)
2. Claude tokens (measure: bulk work runs on the cheap `@build` job, tokens per merged slice)
3. Speed (measure: tests/run-all.sh wall time against bin/verify.budget)
4. Features (measure: slices merged)

## Subsystems
- Gates (`verify`, `ledger`): no task closes without a passing run (measure: waived closes)
- Workers (`spawn`, `land`): nothing lost or left behind (measure: leftover processes, lost edits)
- Swarm checks (`mutate`, `prove`, `pick`): real problems, few false alarms (measure: share of reports that hold up)
- Skill text: every line earns its place (measure: blind test against the text without it)

## Not goals
- Windows
- committing straight to main
- new dependencies
