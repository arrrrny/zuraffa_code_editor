# Chore Implementation: Held dependency upgrades after 8.0.0-dev.47

- **Slug**: held-dependency-upgrades
- **Implemented**: 2026-12-17
- **Assessment**: ./assessment.md
- **Status**: applied

## Summary

Aligned the one declared constraint this checkout owns among the issue's 11
entries (`http: ^1.1.0` → `^1.7.0`, the version every fresh resolve already
picks) and recorded a measured decision for the rest: six are already taken by
resolution, four are held by the Flutter SDK or a third-party package, and
`xml` stays at the fleet policy pin.

## Changes

| File | Change | Notes |
|------|--------|-------|
| `pubspec.yaml` | modified | `http: ^1.1.0` → `^1.7.0` |

## Verification

Toolchain: Flutter 3.50.1 / Dart 3.14.0.

- `flutter pub get` → `Got dependencies!`
- `flutter pub outdated` → `direct dependencies: all up-to-date.` (remaining
  held entries are transitive/SDK/policy pins, see the assessment table)
- `dart analyze --fatal-infos lib/src/analyzer test/src/analyzer` →
  `No issues found!`
- `flutter test --concurrency=2 test/src/analyzer/dartpad_analyzer_test.dart`
  → `00:00 +8: All tests passed!`
- no red phase: a dependency-floor alignment adds no behaviour, so there is
  no failing behaviour test to record first; the slice above is the
  regression contract.
- sliced: ran the analyzer slice (the only `package:http` consumer) and its
  analyze gate; the full suite is deferred to the merge gate.
