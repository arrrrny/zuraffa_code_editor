#!/usr/bin/env bash
# local_ci.sh — run THIS repo's CI gate locally, the same steps GitHub Actions runs.
#
# Standardized on zuraffa_ci ^1.5.7 (issue #184): zci_engine_guard activates
# the pinned engine and fails before the gate runs on a stranger, then the
# engine reproduces this repository's pull_request workflows — including
# SHA-pinned reusable workflow calls — locally.
#
# Usage:
#   ./scripts/local_ci.sh                  run the gate (every job, in order)
#   ./scripts/local_ci.sh --dry-run        print the plan, run nothing
#   ./scripts/local_ci.sh --plan           print the plan, run nothing
#   ./scripts/local_ci.sh --list           list workflows, triggers and jobs
#   ./scripts/local_ci.sh --job <id>       run one job (by job id)
#   ./scripts/local_ci.sh --workflow <path> run one workflow
#   ./scripts/local_ci.sh --event push     simulate the push-triggered workflow
#   ./scripts/local_ci.sh --keep-going     do not stop at the first failure
#   ./scripts/local_ci.sh -v               echo each command before running it
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/zci_engine.sh"
zci_engine_guard || exit 2
exec dart run zuraffa_ci:local_ci "$@"