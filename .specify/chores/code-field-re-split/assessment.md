# Chore Assessment: Split code_field_re.dart into cohesive <=600-LOC part files

- **Slug**: code-field-re-split
- **Created**: 2026-12-25
- **Source**: pasted text — GitHub issue arrrrny/zuraffa_code_editor#181
  ("refactor: split code_field_re.dart (656 LOC) into cohesive <=600-LOC part files")
- **Verdict**: in scope
- **Size**: medium

## Report

Issue #181 asks for a 1-PR split that brings
`lib/src/code_field/code_field_re.dart` (656 LOC) under the ecosystem's strict
600-LOC ceiling on hand-written `.dart` files, by extracting cohesive sibling
`part`/`part of` files under `lib/src/code_field/code_field_re/` (target
200–500 LOC per resulting file; hard cap 600), while keeping
`code_field_re.dart` as the single library root so zero public import paths,
exported symbols, or API signatures change. It also requires registering every
new `.dart` file in `mutation-scope.xml` and `mutation-weights.txt`, keeping line
coverage >= 100.00% (`coverage-floor.txt`), and green
`flutter format` / `flutter analyze --fatal-infos` / `dart run api_summary
--check` / `flutter test --concurrency=2`.

Verified symbols in the current file: `CodeFieldRe` (line 36),
`_CodeFieldReState` (line 122), `_ControllerAction` (line 646).

## Summary

A pure refactor chore: split one oversized library into a root plus cohesive
part files, moving no logic and changing no public API. It is a chore (not a
bug, not a feature) because it changes no behavior — only file organization.

## Constitution Check

1. **Users first** — no user-facing change; the split reduces a 656-LOC file to
   cohesive parts for maintainability. Honored.
2. **TDD non-negotiable** — no new behavior is added, so no new unit test applies;
   the failing acceptance gate pre-split is the LOC ceiling (`wc -l` = 656 > 600),
   which goes green post-split (all files <= 600 + full suite). Red is recorded
   pre-split, green post-split. Honored (red/green on the criterion the issue
   names; no behavior added, so no new test per the issue's own scope).
3. **No silent behavior changes** — pure `part` extraction; the public API
   (`CodeFieldRe`) and all private symbols are unchanged; imports stay in the
   root (shared by the whole library, as Dart requires). Honored.
4. **Small, reviewable PRs** — one chore, one concern (the split), with the
   assessment, the split, and the mutation-manifest registration. Honored.

## Affected Paths

- `lib/src/code_field/code_field_re.dart` — becomes the library root (all imports
  + the two font-default constants + the public `CodeFieldRe` class + `part`
  directives); 656 → ~130 LOC.
- `lib/src/code_field/code_field_re/state.dart` (new) — `part of
  '../code_field_re.dart';` + the `_CodeFieldReState` class (~519 LOC). A single
  Dart class cannot span part files, so it stays one part; ~519 is within the 600
  hard cap and the issue title's "<=600-LOC part files", though above the 200–500
  soft target (named reason, not a TODO).
- `lib/src/code_field/code_field_re/controller_action.dart` (new) — `part of
  '../code_field_re.dart';` + the `_ControllerAction` class (~15 LOC).
- `mutation-scope.xml` — register the two new part files under `<files>` and add
  the `code_field_re` test command to the `<commands>` ladder so the new files
  are covered by a real command.
- `mutation-weights.txt` — register the two new part files with measured mutant
  counts (`zmutation_gate --measure-weights` dry census).
- `.specify/chores/code-field-re-split/assessment.md` — this record.

## Proposed Approach

**Preferred**: pure `part`/`part of` extraction. The root keeps every import
(Dart requires imports at the library level, shared by all parts), the two
font-default constants, and the public `CodeFieldRe` class, and adds `part`
directives. The two new parts under `lib/src/code_field/code_field_re/` hold the
private `_CodeFieldReState` and `_ControllerAction` classes, each starting with
`part of '../code_field_re.dart';`. No logic is moved, changed, or renamed; no
public API changes; no lints suppressed.

**Alternatives** (rejected):
- Mixin-extract `_CodeFieldReState` to force every file into 200–500 — rejected:
  it restructures the class (adds a mixin), which the issue's "do not refactor
  logic" forbids, and the governing constraint is the <=600 hard cap (issue title
  + acceptance criterion), which the single state part satisfies.
- Leave the file as one 656-LOC unit — rejected: violates the issue.

**Paths likely to change**: the three Dart files above, plus the two mutation
manifests.

**Verification to run**:
- `wc -l` on the root and every part — all <= 600 (target 200–500 where the code
  distribution allows).
- `flutter format --output=none --set-exit-if-changed .`
- `flutter analyze --fatal-infos`
- `dart run api_summary --check`
- `flutter test --concurrency=2 --coverage` then
  `python3 tool/coverage_gate.py --min 100` (coverage-floor.txt = 100.00)
- mutation registration: new files in `mutation-scope.xml` + `mutation-weights.txt`.

## Risks & Considerations

- The state is one Dart class (~519 LOC) and cannot be split across part files;
  it stays within the 600 hard cap / issue title but above the 200–500 soft
  target — a named structural reason, not a TODO.
- Coverage: the part files hold the same fully-covered code; the aggregate gate
  must stay >= 100.00 — measured, not assumed. Part-directive lines are checked
  in the measured run.
- Mutation registration: new files added to the scope and weights with real
  counts (dry census); the mutation sweep itself is not run in this task (not an
  acceptance criterion; the brief says run the slice, and the merge gate owns the
  whole suite).
- Zero public API change is verified by `dart run api_summary --check` and by the
  full suite staying green.

## Open Questions

- None blocking. The 200–500 soft target is not uniformly achievable without
  padding or refactoring (the state is one atomic class; `_ControllerAction` is
  ~15 LOC); the <=600 hard cap is met by every file, which is the issue title's
  and the acceptance criterion's governing constraint.
