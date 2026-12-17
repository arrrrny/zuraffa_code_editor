# Chore Assessment: Held dependency upgrades after 8.0.0-dev.47

- **Slug**: held-dependency-upgrades
- **Created**: 2026-12-17
- **Source**: https://github.com/arrrrny/zuraffa_code_editor/issues/172
- **Verdict**: in scope
- **Size**: small

## Report (verbatim or summarized)

> ## Held upgrades after the 8.0.0-dev.47 fleet release
>
> The pre-release survey (`dart pub outdated` in this checkout, fleet publish
> task c78b2c06) found 11 package(s) whose declared constraint (or a
> transitive pin) refuses an available upgrade. … this issue tracks the
> upgrades it did not take.
>
> - `http` 1.6.0 → 1.7.0 (Resolvable)
> - `http_parser` 4.1.2 → 4.1.3 (Resolvable)
> - `isolate_contactor` 4.1.0 → 4.2.0 (Latest-only)
> - `isolate_manager` 4.1.5+1 → 6.3.2 (Latest-only)
> - `material_color_utilities` 0.13.0 → 0.13.1 (Latest-only)
> - `native_toolchain_c` 0.19.6 → 0.19.7 (Resolvable)
> - `petitparser` 7.1.0 → 7.3.0 (Resolvable)
> - `test_api` 0.7.14 → 0.7.16 (Latest-only)
> - `url_launcher_android` 6.3.33 → 6.3.35 (Resolvable)
> - `url_launcher_windows` 3.1.6 → 3.1.7 (Resolvable)
> - `xml` 7.1.0 → 7.2.0 (Latest-only)
>
> **Resolvable** = a constraint edit away. **Latest-only** = a real migration
> (major) or held by a transitive pin - decide per package.
>
> Note: `xml` is intentionally overridden fleet-wide to the pinned version, so
> its `Latest` entry is policy, not drift.

## Summary

Decide, per package, what happens to each of the 11 upgrades the 8.0.0-dev.47
release survey left behind, and take the ones this checkout can actually take.
This is maintenance (dependency hygiene), not a bug and not a feature.

Measured in a fresh clone of `master` (Flutter 3.50.1 / Dart 3.14.0,
`flutter pub outdated`):

| Package | Current | Latest | Decision | Measured holder |
|---|---|---|---|---|
| `http` | 1.7.0 | 1.7.0 | **taken** — already resolved latest; declared floor aligned `^1.1.0` → `^1.7.0` | direct dep, `pubspec.yaml` |
| `http_parser` | 4.1.3 | 4.1.3 | taken by resolution | transitive via `http 1.7.0` |
| `native_toolchain_c` | 0.19.7 | 0.19.7 | taken by resolution | transitive via `sqlite3` (dev of `zuraffa_mutation_gate`) |
| `petitparser` | 7.3.0 | 7.3.0 | taken by resolution | transitive via `xml` |
| `url_launcher_android` | 6.3.35 | 6.3.35 | taken by resolution | transitive via `url_launcher` |
| `url_launcher_windows` | 3.1.7 | 3.1.7 | taken by resolution | transitive via `url_launcher` |
| `isolate_manager` | 4.1.5+1 | 6.3.2 | **left** — 4 → 6 major migration owned by `re_editor` | `re_editor 0.10.0` (latest) declares `isolate_manager: ^4.1.5+1` |
| `isolate_contactor` | 4.1.0 | 4.2.0 | **left** — 4.2.0 cannot resolve against the graph's `web 1.1.1` | `isolate_contactor 4.2.0` needs `web: ^0.5.1`; `isolate_manager 4.1.5+1` holds `isolate_contactor ^4.0.0`; the package is discontinued in favour of `isolate_manager` |
| `material_color_utilities` | 0.13.0 | 0.13.1 | **left** — pinned exactly by the Flutter SDK | `flutter 3.50.1` declares `material_color_utilities: 0.13.0`; `material_ui 1.14.0` allows `^0.13.0` |
| `test_api` | 0.7.14 | 0.7.16 | **left** — pinned exactly by the Flutter SDK | `flutter_test` declares `test_api: 0.7.14` |
| `xml` | 7.1.0 | 7.2.0 | **left** — fleet policy override, not drift | `dependency_overrides: xml: 7.1.0`; additionally `vector_graphics_compiler 1.3.9` caps `xml: ">=6.3.0 <=7.0.1"` |

The reason six of the eleven need no action is structural: `pubspec.lock` is
gitignored in this repo (`.gitignore:52`), so every checkout resolves the
latest version each declared constraint allows. The survey's `Current` column
came from one machine's stale lock; a fresh resolve already takes those six.

`isolate_contactor` is additionally marked discontinued by pub.dev
("replaced by isolate_manager"), so the `isolate_manager` migration is the
real path and it belongs to `re_editor`.

Not one of the tracked entries: `zuraffa_mutation_gate` 0.11.1 → 0.12.0 is a
resolvable dev-dependency upgrade held by our own `^0.11.1`. It is outside
this issue's 11-package list and is left alone (a mutation-gate bump has its
own verification needs).

## Constitution Check

- **Users first** (principle 1): aligning `http`'s floor to the version every
  checkout already resolves keeps the package on a tested graph; the other
  decisions avoid forcing consumers onto untested majors.
- **TDD non-negotiable** (principle 2): a dependency-floor alignment adds no
  behaviour, so there is no failing behaviour test to write first. The
  regression contract is the existing `http` consumer's test
  (`test/src/analyzer/dartpad_analyzer_test.dart`), run before/after.
- **No silent behavior changes** (principle 3): no public API changes.
- **Small, reviewable PRs** (principle 4): the PR touches `pubspec.yaml` plus
  this assessment/implementation record.

## Affected Paths

- `pubspec.yaml` — `http: ^1.1.0` → `^1.7.0`.
- `.specify/chores/held-dependency-upgrades/assessment.md` — this decision record.
- `.specify/chores/held-dependency-upgrades/implement.md` — implementation record.

## Proposed Approach

**Preferred**: align the one declared constraint the issue lists as
Resolvable and that this checkout owns (`http`), then record the measured
holder for every remaining Latest-only entry in this assessment so the
decision is reviewable and the issue can close. Do not add
`dependency_overrides` for the held entries: overriding a Flutter SDK pin or
a major version of `isolate_manager` would ship an untested graph and
overrides are stripped on publish anyway.

**Alternatives** (rejected):
- Override `isolate_manager` to 6.3.2 to drop `isolate_contactor` — an
  untested major override on a package `re_editor` drives; breaks the moment
  `re_editor` changes its isolate usage.
- Bump the `xml` override to 7.2.0 — contradicts the fleet policy stated in
  the issue and in `pubspec.yaml`.

**Paths likely to change**:
- `pubspec.yaml`

**Verification to run**:
- `flutter pub get` (resolves cleanly)
- `dart analyze --fatal-infos lib/src/analyzer test/src/analyzer`
- `flutter test --concurrency=2 test/src/analyzer/dartpad_analyzer_test.dart`
  (the slice touching the only `package:http` consumer)

## Risks & Considerations

- Raising `http`'s floor narrows the resolution space for consumers still on
  `http < 1.7.0`; it is a patch-level ecosystem package and the fleet rule
  ("align declared constraints to what resolved") asks for it.
- The held entries will reappear in the next release survey until their
  owners (`re_editor`, the Flutter SDK) move; that is expected and not drift.
- `xml` staying at 7.1.0 keeps a known cap violation with
  `vector_graphics_compiler` alive; it is fleet policy and the override is
  stripped on publish, so the published package resolves the compiler's cap.

## Open Questions

None.
