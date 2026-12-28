#!/usr/bin/env bash
# check_api.sh — the public-API golden gate (`api.txt`, package:api_summary).
#
# api.txt pins this package's public API footprint plus the pubspec fields
# that are part of its external contract (the SDK and Flutter constraints).
# It is generated, never hand-written:
#
#   bash scripts/check_api.sh --write   # regenerate api.txt
#   bash scripts/check_api.sh           # CI: fail when the tree drifts from it
#
# --allow-non-public-types: public signatures mention lib/src types the
# barrel does not export (HiddenRanges, CodeLines, …). Exporting every one of
# them would make the whole internals public, so the gate pins the summarized
# surface and tolerates those references, per api_summary's documented
# opt-out for packages with a curated barrel.
#
# The bare `dart run api_summary --check` (no --allow-non-public-types) is NOT
# the contract: it fails on master by design — public signatures mention 14
# lib/src types the curated barrel does not export, and exporting them would
# make the internals public (contradicting the zero-public-API-change split of
# #188). The accepted definition is this gate with the documented opt-out;
# CI runs this script (.github/workflows/ci.yml). Clearing the bare strict form
# is a separate chore, not this gate.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MODE=--check
case "${1:-}" in
    --write) MODE=--write ;;
    "") ;;
    *) echo "check_api: unknown argument: $1" >&2; exit 2 ;;
esac

# --allow-non-public-types is a --check-only flag (api_summary rejects it with
# --write), so the regeneration path passes it nothing.
if [ "$MODE" = --check ]; then
    exec dart run api_summary --check --allow-non-public-types
fi
exec dart run api_summary --write
