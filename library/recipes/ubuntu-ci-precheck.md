ubuntu-ci-precheck: before pushing, or when CI fails on ubuntu-latest and passes on macOS
# ubuntu-ci-precheck

## When to Load
- Before any push that changes tests, bin/ or skills.
- ubuntu-latest CI fails and you cannot reproduce it on macOS.

## Steps
1. Machine: `orbctl list`; if none, `orb create ubuntu ci-ubuntu` then `orb -m ci-ubuntu sudo apt-get install -y git jq curl python3 procps make`.
2. Clone, never run on the mounted repo: `orb -m ci-ubuntu bash -c 'rm -rf ~/ci && git clone -q <repo path> ~/ci && cd ~/ci && git checkout -q <branch>'`.
3. Match CI: `git config --global user.name "dev-kit CI"` and `user.email ci@example.com` inside the VM.
4. Run `tests/run-all.sh` in the clone; log to a file, read only the failing lines.
5. Uncommitted fix: copy the changed files into the clone, re-run, expect every suite `0 failed`.

## Gotchas
- A missing package (make, procps) fails a test that passes in CI; install it before blaming the code.

## Verified
2026-11-29: OrbStack ubuntu (resolute, arm64), git 2.53, run-all 55 suites 0 failed.

Source: PR 53 CI failure (quoted descriptions broke tests/playbook-shape.test.sh)
