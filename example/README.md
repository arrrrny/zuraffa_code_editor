# zuraffa_code_editor — example

Runnable Flutter example for the `zuraffa_code_editor` package, consuming the
working copy through a local `path: ../` dependency. The canonical entrypoint is
`example/lib/main.dart`, a hub with cards for the four demos; each demo also
keeps its own entrypoint under `example/lib/01.minimal` … `example/lib/04.performance`.

## Setup and run

- Toolchain used for the verification run: Flutter 3.50.1 / Dart 3.14.0.
- No network access is needed for the test suite. The `DartPadAnalyzer` is
  exercised with a `package:http/testing.dart` `MockClient`, so no request
  reaches dartpad.dev.

```bash
cd example
flutter pub get

# Hub: links all four demos.
flutter run -d chrome

# A single demo (each keeps its own entrypoint):
flutter run -d chrome -t lib/01.minimal/main.dart
flutter run -d chrome -t lib/02.code_field/main.dart
flutter run -d chrome -t lib/03.change_language_theme/main.dart
flutter run -d chrome -t lib/04.performance/main.dart
```

`04.performance` is the web-only large-document benchmark (it imports
`dart:js_interop`). The hub substitutes a non-web placeholder when it is not
running on web; run 04 itself with Chrome.

## Verify

```bash
cd example
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test --concurrency=2 test/example_verification_test.dart
```

The suite prints `[PASS] REQ-XX: <title>` for every requirement and ends with
`ALL CHECKS PASSED` (exit 0). Test concurrency is capped at 2 per the fleet
rule. The current run: 12/12 requirements processed, 10 `PASS` and 2
`WORKAROUND(#198)`, plus the summary test.

## Requirements coverage

| REQ | Feature area | Public surface | Core assertions | Status |
| --- | ------------ | -------------- | --------------- | ----- |
| REQ-01 | `analyzer` | `AbstractAnalyzer`, `DartPadAnalyzer`, `DefaultLocalAnalyzer`, `AnalysisResult`, `Issue`, `IssueType`, `issueFromJson`, `mapIssueType` | Local unmatched-pair diagnostics; mocked DartPad JSON; typed `Issue`/`AnalysisResult`; offline HTTP failure | PASS |
| REQ-02 | `autocomplete` | `CustomAutocompleteTrigger` | Sync/async triggers fire after prefixes; first matching trigger wins; empty list hides; commit replaces only the trailing fragment; custom words still work. Driven one character at a time (see #198). | WORKAROUND(#198) |
| REQ-03 | `code` | `Code`, `CodeLine`, `StringExtension`, `NormalizedTextRange`, `MyTextRange`, `Tokens` | Full vs visible text, line indexing/character offsets, normalized/reversed ranges, `CodeLine` metadata and `Tokens` consistency | PASS |
| REQ-04 | `code_field` (core) | `CodeController`, `CodeField`, `CodeFieldRe`, `CodeFieldRenderer`, `EditorParams` | Both renderers mount/edit and sync `EditorParams`; language swap; `highlightEnabled` default; dispose without errors | PASS |
| REQ-05 | `code_field` (helpers) | `scrollOffsetOrZero`, `disableBuiltInSearchIfWeb`, `TextEditingValueExtension`, `wordSplitPatternForScan` | Scroll offset guard for unattached/attached controllers; web search guard; selection/text helpers; word splits split identifiers/punctuation | PASS |
| REQ-06 | `code_modifiers` | `CodeModifier`, `CloseBlockModifier`, `IndentModifier`, `OutdentModifier`, `TabModifier` | Enter/Tab/Shift-Tab/brace edits; outdent short lines; custom modifier; `CloseBlockModifier` via its modifier API (see #198) | WORKAROUND(#198) |
| REQ-07 | `code_theme` | `CodeTheme`, `CodeThemeData` | Predefined and custom theme swap updates descendant `CodeField` styling, preserves selection, works without an ancestor theme | PASS |
| REQ-08 | `folding` | `FoldableBlock`, `FoldableBlockList`, `FoldableBlockType`, `InvalidFoldableBlock`, `InvalidFoldableBlockList`, `HighlightFoldableBlockParser` | Dart/Java/Python/Go/Scala blocks; closing line kept; invalid blocks isolated; fold/unfold and list operations | PASS |
| REQ-09 | `gutter` | `CodeGutter`, `CodeGutterRenderObject` | Mount, 90px width, visible line numbers, fold toggles, issue marker pixel diff; fold changes painted output; empty document safe | PASS |
| REQ-10 | `line_numbers` | `GutterStyle`, `LineNumberStyle`, `defaultIssueIcon` | `GutterStyle.none` collapses; selective flags; metric-locked `textStyle`; `LineNumberStyle`; default issue icons per type | PASS |
| REQ-11 | `named_sections` | `NamedSection`, `AbstractNamedSectionParser`, `BracketsStartEndNamedSectionParser` | Parse `[START]`/`[END]`; hide markers in `text` while keeping `fullText`; read-only via `text`/`value` vs `fullText`; visible-section numbering (`[2, 5]` with trailing newline) | PASS |
| REQ-12 | Pub.dev entrypoint & fork behavior | `example/lib/main.dart`, RTL fallback, Java mode, HTML `xml` mode, large-document edit | Hub pumps and navigates/close all four demos without exceptions; RTL falls back to `textField`; Java `#` and `"""..."""` highlight; HTML highlights via `xml`; large-doc edit smoke | PASS |

12/12 requirements are processed: 10 PASS and 2 WORKAROUND(#198).

## Known gaps and workarounds

- **#198 — reEditor `CodeController.value` full-text replacement and
  `CloseBlockModifier` dispatch** ([issue](https://github.com/arrrrny/zuraffa_code_editor/issues/198)):
  on the default `reEditor` renderer, assigning a shorter non-prefix full text
  leaves the old text truncated to the new length instead of the new text, and
  the controller path applies `CloseBlockModifier` with the new selection
  against the old text, dropping `}`. The direct modifier API and incremental
  writes are correct. Example-only workarounds: REQ-02 types one character at a
  time; REQ-06 calls `CloseBlockModifier.updateString` directly. Both are
  tagged `WORKAROUND(arrrrny/zuraffa_code_editor#198)` in the test and logged
  in `EXAMPLE_PLAN.md` §6. Proper fix belongs in the package's value-setter /
  reEditor sync path.
- **`dependency_overrides: xml: 7.2.0`** is retained in `example/pubspec.yaml`.
  Removing it is tracked by open issue [#195](https://github.com/arrrrny/zuraffa_code_editor/issues/195)
  (along with the bare catch in `code_controller.dart`); strip it on publish
  only after root/package resolution is verified.
- **`04.performance` is web-only.** The hub uses a non-web placeholder so the
  hub runs in VM/device tests; run the real benchmark with Chrome.
- **Bounded height for the default reEditor renderer.** `02`, `03`, and the
  real `04` give `CodeField` a bounded height (body/`Expanded`/`SizedBox`)
  because an unbounded `SingleChildScrollView`/`ListView` reaches the gutter's
  "explicit height" assertion. The 03 demo also moved its three toggle buttons
  into a body toolbar and shortened its AppBar title so the AppBar fits an
  800 px test window. These are example layout fixes; no package `lib/`
  source was changed.

## Links

- Package: <https://github.com/arrrrny/zuraffa_code_editor>
- Plan: [`EXAMPLE_PLAN.md`](../EXAMPLE_PLAN.md)
- Verification harness: [`example/test/example_verification_test.dart`](test/example_verification_test.dart)
