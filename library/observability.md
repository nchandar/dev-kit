# observability
Record what signals were added and how to read them with bin/ledger (phase=observe).

## When to Use
- A change adds or touches a runtime path (request, job, pipeline), or a bug needed a deep dig to explain.

## Steps
1. Define "working" first (the user-visible outcome), then ask the failure questions: what would I need to see at 3am to know this broke, where, and for whom?
2. Logs: structured (key=value or JSON), one event per decision point, with a stable event name plus named fields and ids to correlate (request, job, user). Callers sharing a sink add an entry-point field. Levels mean something. Never log secrets or personal data.
3. Metrics: rate, errors, duration (RED) plus saturation per operation; durations as histograms; low-cardinality labels only. Worker and desk numbers: `bin/usage` (opt-in via `feature.usage`, off by default; guide: docs/desks.md).
4. Traces or correlation ids across process boundaries.
5. Alerts on symptoms users feel (errors, latency), not on causes; each alert names the first thing to check, and its threshold comes from an SLO or history, not a guess.
6. If a deciding fact took a deep dig to find, add the cheap always-on signal that would have shown it at first look.
7. Assert the signal in a test: use an in-memory capture (reset per test), check the event name and fields, never call counts.
8. Prove it: trigger the failure path once and read the signal you added (library/deep/observe-and-test).

## Red Flags
- Print debugging left in; logging in hot loops; high-cardinality labels.
- Alerts nobody can act on; signals never exercised.

## Verification
- You triggered the failure path and the log, metric or trace showed it; a test fails when the signal is removed; no sensitive data appears in output.
