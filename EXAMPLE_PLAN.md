---
schema_version: 1
repo: arrrrny/zuraffa_code_editor
layout: single-flutter
primary_package: zuraffa_code_editor@8.0.0-dev.66
generated_from_commit: c40c8a0
existing_example_status: partial
packages:
  - name: zuraffa_code_editor
    path: .
    kind: flutter
    example_dir: example
    entrypoint: example/lib/main.dart
total_requirements: 12
---

# Example Plan — zuraffa_code_editor

## 1. Package Mission, Ecosystem Role & Repo Rules

- **Mission**: `zuraffa_code_editor` is a multi-platform Flutter code editor fork of `flutter_code_editor` 0.3.5 powered by `re_editor` (virtualized viewport rendering) with syntax highlighting (100+ languages), code folding that keeps closing lines visible, pluggable analyzers, named/read-only/hidden sections, custom-trigger autocompletion, themes, and gutter styling.
- **Ecosystem role**: UI widget package depending on `zuraffa_ui` (`^8.0.0-dev.66`), `re_editor` (`^0.10.0`), `re_highlight` (`^0.0.3`), `highlight` (`^0.7.0`), `flutter_highlight` (`^0.7.0`), `material_ui` (`^1.14.0`), `cupertino_ui` (`^1.1.7`), `http` (`^1.7.0`), and `equatable` (`^3.0.0`). Consumed by `zuraffa_commerce` (`ui.dart` barrel).
- **Package & barrel inventory**:
  - Single Flutter package: `zuraffa_code_editor` (`8.0.0-dev.66`), supporting Android, iOS, Linux, macOS, Web, and Windows (zero `dart:io` reachability).
  - Public barrel: `lib/zuraffa_code_editor.dart` — 45 primary symbols across **10 feature modules** (`analyzer`, `autocomplete`, `code`, `code_field`, `code_modifiers`, `code_theme`, `folding`, `gutter`, `line_numbers`, `named_sections`), 0 Zorphy companions, 0 CLI entrypoints.
- **Mandatory repo rules** (from `AGENTS.md` and `~/.agents/AGENTS.md`):
  - **No `dart:io` regression**: keep the package web-compatible across all 6 declared platforms.
  - **Test concurrency cap**: always run `flutter test --concurrency=2`.
  - **Misfire rule**: stop on any real misfire, file an issue via `/oracle-create-issue` (against `arrrrny/zuraffa_code_editor` or `arrrrny/zuraffa`), and record minimal isolated workarounds.
  - **Note on overrides**: root and `example/pubspec.yaml` currently contain `dependency_overrides: xml: 7.2.0` (strip on publish).
  - Spelling rule: GitHub owner is `arrrrny` (exactly four `r`s).

## 2. Current Example Audit & Pub.dev Compliance Gap

| Check | Current State | Required Target | Gap? |
| ----- | ------------- | --------------- | ---- |
| Example directory location | `example/` present at repo root | Pub.dev-discoverable `example/` at repo root | No |
| `example/pubspec.yaml` | Present with `publish_to: 'none'` and flow-syntax `zuraffa_code_editor: { path: ../ }` (note: scanner reported `pubspec_uses_local_path: false` due to inline YAML map syntax; also carries `dependency_overrides: xml: 7.2.0`) | Block-style `path: ../` (for scanner/tooling clarity) + `publish_to: none` | **Yes** |
| `example/README.md` | Present (33 lines), still links to upstream `akvelon/flutter-code-editor` URLs and lists only 3 of 4 sub-apps | Feature × surface × assertion table with `arrrrny/zuraffa_code_editor` links and offline run/test commands | **Yes** |
| Entrypoint (`example/lib/main.dart`) | **0 standard entrypoints** — has 4 separate sub-app `main.dart` files (`01.minimal`, `02.code_field`, `03.change_language_theme`, `04.performance`) across 10 Dart files (802 lines) | Canonical `example/lib/main.dart` launching/linking all demos (while keeping existing `01..04` demos intact) | **Yes** |
| Headless verification test | Missing (`example/test/` does not exist) | `example/test/example_verification_test.dart` passing offline under `flutter test --concurrency=2` | **Yes** |
| Primary API coverage | **14 / 45 primary symbols covered** (31 uncovered) | 45 / 45 primary symbols across all 10 feature modules | **Yes** |

### Existing `example/` Coverage Summary

- **Already covered (14 symbols across 10 Dart files)**: `AbstractAnalyzer`, `DartPadAnalyzer`, `DefaultLocalAnalyzer`, `Issue`, `IssueType`, `issueFromJson`, `mapIssueType`, `Code`, `CodeController`, `CodeField`, `CodeTheme`, `CodeThemeData`, `GutterStyle`, `BracketsStartEndNamedSectionParser`.
- **Uncovered (31 symbols)**: `AnalysisResult`, `CustomAutocompleteTrigger`, `CodeLine`, `StringExtension`, `NormalizedTextRange`, `MyTextRange`, `Tokens`, `scrollOffsetOrZero`, `CodeFieldRe`, `CodeFieldRenderer`, `EditorParams`, `disableBuiltInSearchIfWeb`, `TextEditingValueExtension`, `wordSplitPatternForScan`, `CloseBlockModifier`, `CodeModifier`, `IndentModifier`, `OutdentModifier`, `TabModifier`, `FoldableBlock`, `FoldableBlockList`, `FoldableBlockType`, `InvalidFoldableBlock`, `InvalidFoldableBlockList`, `HighlightFoldableBlockParser`, `CodeGutter`, `CodeGutterRenderObject`, `LineNumberStyle`, `defaultIssueIcon`, `NamedSection`, `AbstractNamedSectionParser`.

## 3. Execution & Verification Harness

```bash
cd example
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test --concurrency=2 test/example_verification_test.dart
```

- **Exit-code & output contract**: Prints `[PASS] REQ-XX: <title>` for each requirement, `[WORKAROUND arrrrny/<repo>#N]` or `[BLOCKED arrrrny/<repo>#N]` if an issue was filed, and ends with `ALL CHECKS PASSED` (exit 0). Any unexpected assertion failure exits non-zero.
- **Offline determinism strategy**: Runs headlessly via `flutter test --concurrency=2`. `DartPadAnalyzer` is tested with `package:http/testing.dart` `MockClient` (zero live calls to `dartpad.dev`); `DefaultLocalAnalyzer`, folding, modifiers, autocomplete triggers, named sections, gutter rendering, RTL fallback, and large-document edits run completely in memory.

## 4. Exhaustive Requirements Matrix

| ID | Package / Barrel | Feature Area | Public Surface | Core Assertions | Status |
| -- | ---------------- | ------------ | -------------- | --------------- | ------ |
| REQ-01 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `analyzer` | `AbstractAnalyzer`, `DartPadAnalyzer`, `DefaultLocalAnalyzer`, `AnalysisResult`, `Issue`, `IssueType`, `issueFromJson`, `mapIssueType` | Local unmatched-pair diagnostics & mocked DartPad JSON analysis produce typed `AnalysisResult`/`Issue` | PASS |
| REQ-02 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `autocomplete` | `CustomAutocompleteTrigger` | Sync & async custom triggers fire after punctuation/space prefixes and replace only trailing fragment | WORKAROUND(#198) |
| REQ-03 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `code` | `Code`, `CodeLine`, `StringExtension`, `NormalizedTextRange`, `MyTextRange`, `Tokens` | Full vs visible text, line indexing, range normalization, and `Tokens` metadata stay consistent | PASS |
| REQ-04 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `code_field` (core) | `CodeController`, `CodeField`, `CodeFieldRe`, `CodeFieldRenderer`, `EditorParams` | Both `reEditor` and `textField` renderers mount, edit, sync `EditorParams`, and switch language dynamically | PASS |
| REQ-05 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `code_field` (helpers) | `scrollOffsetOrZero`, `disableBuiltInSearchIfWeb`, `TextEditingValueExtension`, `wordSplitPatternForScan` | Scroll offset guard, web search guard, editing-value helpers, and word-scan pattern handle edge inputs | PASS |
| REQ-06 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `code_modifiers` | `CodeModifier`, `CloseBlockModifier`, `IndentModifier`, `OutdentModifier`, `TabModifier` | Typing Enter/Tab/Shift-Tab/brace applies modifier edits deterministically across lines | WORKAROUND(#198) |
| REQ-07 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `code_theme` | `CodeTheme`, `CodeThemeData` | Switching pre-defined and custom `CodeThemeData` updates descendant `CodeField` styling | PASS |
| REQ-08 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `folding` | `FoldableBlock`, `FoldableBlockList`, `FoldableBlockType`, `InvalidFoldableBlock`, `InvalidFoldableBlockList`, `HighlightFoldableBlockParser` | Detects foldable blocks (Dart/Java/Python/Go/Scala), keeps closing line visible, handles invalid blocks | PASS |
| REQ-09 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `gutter` | `CodeGutter`, `CodeGutterRenderObject` | Custom/default gutter mounts, paints line numbers & fold handles aligned to editor line metrics | PASS |
| REQ-10 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `line_numbers` | `GutterStyle`, `LineNumberStyle`, `defaultIssueIcon` | `GutterStyle.none`, selective visibility flags, metric-locked `textStyle`, `LineNumberStyle`, and `defaultIssueIcon` | PASS |
| REQ-11 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | `named_sections` | `NamedSection`, `AbstractNamedSectionParser`, `BracketsStartEndNamedSectionParser` | Parses `[START]`/`[END]` tags, hides marker comments, enforces `readOnlySectionNames` and `visibleSectionNames` | PASS |
| REQ-12 | `zuraffa_code_editor` / `zuraffa_code_editor.dart` | Pub.dev Entrypoint & Fork Behavior | `example/lib/main.dart`, RTL fallback, Java mode fix, HTML (`xml` mode), large-doc edit | Unified `lib/main.dart` demo shell, RTL falls back to `textField`, Java `#` & triple quotes keep highlighting, block-style `path: ../` | PASS |

### REQ-01: Analyzer Module

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`, `example/lib/03.change_language_theme/analyzer_implementation/json_converter.dart`
- **Public Surface Covered**: `AbstractAnalyzer`, `DartPadAnalyzer`, `DefaultLocalAnalyzer`, `AnalysisResult`, `Issue`, `IssueType`, `issueFromJson`, `mapIssueType`
- **Scenario to Implement**: Run `DefaultLocalAnalyzer` on balanced and unmatched-bracket Dart snippets; parse sample JSON payloads through `issueFromJson`/`mapIssueType`; implement a custom `AbstractAnalyzer` subclass returning `AnalysisResult`; verify `DartPadAnalyzer` offline via a mocked HTTP client or custom subclass contract.
- **Assertions Required**:
  - `DefaultLocalAnalyzer` reports an `Issue` on unmatched braces and empty `AnalysisResult` on valid code.
  - `mapIssueType` maps `error`, `warning`, and `info` to the expected `IssueType` enum values.
  - `issueFromJson` deserializes line, message, and type accurately.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check whether `DartPadAnalyzer` leaks raw HTTP exceptions or allows injecting a mock client offline.
  - Verify `mapIssueType` behavior on unknown severity strings.

### REQ-02: Autocomplete Module

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`, `example/lib/main.dart`
- **Public Surface Covered**: `CustomAutocompleteTrigger`
- **Scenario to Implement**: Configure `CodeController.customAutocompleteTriggers` with both sync (`' >> '`) and async (`'@'`, `'::'`) `CustomAutocompleteTrigger` rules, type prefixes in the editor, assert matching suggestions appear, and commit a suggestion verifying only the text after the trigger is replaced without re-arming.
- **Assertions Required**:
  - First matching trigger wins when multiple triggers are registered.
  - Empty suggestion list hides the popup.
  - Custom words via `autocompleter.setCustomWords` still work when no trigger matches.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify punctuation/space triggers like `' >> '` fire correctly on `re_editor` renderer (not only `textField`).
  - Verify committing a suggestion does not immediately re-open the trigger popup.

### REQ-03: Code Model & Range Utilities

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `Code`, `CodeLine`, `StringExtension`, `NormalizedTextRange`, `MyTextRange`, `Tokens`
- **Scenario to Implement**: Construct a `Code` instance with multi-line text, comments, and language mode; inspect `CodeLine` metadata, exercise `StringExtension` helpers, normalize forward/reversed ranges with `NormalizedTextRange` and `MyTextRange`, and inspect `Tokens`.
- **Assertions Required**:
  - `Code.text` reflects folded/hidden lines while `Code.fullText` preserves the complete source.
  - `NormalizedTextRange` ensures `start <= end` on reversed input offsets.
  - `CodeLine` indices match line splits accurately.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify empty string and single-line (no trailing newline) inputs do not cause off-by-one line counts.

### REQ-04: CodeField Core & Dual Renderers

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`, `example/lib/02.code_field/main.dart`, `example/lib/03.change_language_theme/main.dart`
- **Public Surface Covered**: `CodeController`, `CodeField`, `CodeFieldRe`, `CodeFieldRenderer`, `EditorParams`
- **Scenario to Implement**: Mount `CodeField` explicitly with `CodeFieldRenderer.reEditor` (verifying `CodeFieldRe` path) and `CodeFieldRenderer.textField`, customize `EditorParams` (tab spaces, line/word options), dynamically swap languages via `controller.setLanguage(...)`, and test `highlightEnabled` toggle.
- **Assertions Required**:
  - Both `CodeFieldRenderer.reEditor` and `CodeFieldRenderer.textField` accept text input and keep `controller.fullText` synced.
  - `CodeController.highlightEnabled` defaults to `false` on `re_editor` path.
  - Disposing `CodeController` cleans up without assertion errors.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify parity of `onChanged` and cursor selection between `reEditor` and `textField` renderers.
  - Check whether `CodeFieldRe` exposes fold marker limitations cleanly without shifting offsets.

### REQ-05: CodeField Helpers, Extensions & Web Search Guard

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `scrollOffsetOrZero`, `disableBuiltInSearchIfWeb`, `TextEditingValueExtension`, `wordSplitPatternForScan`
- **Scenario to Implement**: Exercise `scrollOffsetOrZero` against unattached and attached `ScrollController` instances, verify `disableBuiltInSearchIfWeb` returns expected value for target platform flags, test `TextEditingValueExtension` selection/text helpers, and split sample code tokens using `wordSplitPatternForScan`.
- **Assertions Required**:
  - `scrollOffsetOrZero` returns `0` when controller has no clients instead of throwing.
  - `wordSplitPatternForScan` splits identifiers cleanly across punctuation and whitespace.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify `scrollOffsetOrZero` handles multi-client controllers safely.

### REQ-06: Code Modifiers

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `CodeModifier`, `CloseBlockModifier`, `IndentModifier`, `OutdentModifier`, `TabModifier`
- **Scenario to Implement**: Invoke each built-in `CodeModifier` (`CloseBlockModifier`, `IndentModifier`, `OutdentModifier`, `TabModifier`) directly on `CodeController` text/selection states (single-line and multi-line selections) plus a custom `CodeModifier` subclass.
- **Assertions Required**:
  - `TabModifier` inserts configured tab spaces (`EditorParams.tabSpaces`).
  - `IndentModifier` preserves leading indent on newline; `OutdentModifier` removes one indent level.
  - `CloseBlockModifier` inserts matching closing delimiter when appropriate.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check `OutdentModifier` on lines with fewer spaces than `tabSpaces` (no negative range crash).

### REQ-07: Code Theme

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`, `example/lib/03.change_language_theme/home_screen.dart`
- **Public Surface Covered**: `CodeTheme`, `CodeThemeData`
- **Scenario to Implement**: Wrap `CodeField` in `CodeTheme` with a pre-defined `flutter_highlight` theme (`monokaiSublimeTheme`) and dynamically swap to a custom `CodeThemeData(styles: ...)` map, reading `CodeTheme.of(context)`.
- **Assertions Required**:
  - `CodeTheme.of(context)` returns the active `CodeThemeData`.
  - Dynamic theme swap updates rendered styles without resetting cursor or text.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify behavior when `CodeField` is rendered with no `CodeTheme` ancestor (graceful default).

### REQ-08: Folding Module

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `FoldableBlock`, `FoldableBlockList`, `FoldableBlockType`, `InvalidFoldableBlock`, `InvalidFoldableBlockList`, `HighlightFoldableBlockParser`
- **Scenario to Implement**: Parse Dart/Java/Python snippets with `HighlightFoldableBlockParser`, exercise `FoldableBlockList`, `FoldableBlock`, `FoldableBlockType` (imports, comment at line 0, braces/blocks), fold/unfold via `controller.foldCommentAtLineZero()`, `foldImports()`, `foldOutsideSections()`, `foldAt()`, `unfoldAt()`, and construct `InvalidFoldableBlock` / `InvalidFoldableBlockList`.
- **Assertions Required**:
  - Folding a block keeps the closing line visible (core fork guarantee: `parsers: [  ],`).
  - `controller.code.foldedBlocks` updates accurately after `foldAt`/`unfoldAt`.
  - `InvalidFoldableBlockList` isolates malformed blocks without dropping valid ones.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify `foldAt` on a non-foldable line is a safe no-op.
  - Verify editing inside/near a folded block preserves `fullText` integrity.

### REQ-09: Gutter Module

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `CodeGutter`, `CodeGutterRenderObject`
- **Scenario to Implement**: Pump `CodeField` (using `textField` renderer where `CodeGutter` mounts directly) and inspect the mounted `CodeGutter` and `CodeGutterRenderObject` metrics, line numbers, error icons, and fold handles.
- **Assertions Required**:
  - `CodeGutter` creates a `CodeGutterRenderObject` that lays out non-zero width when enabled.
  - Fold toggle and issue marker indicators reflect `controller` state.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify `CodeGutterRenderObject` handles zero-issue / zero-fold documents without layout errors.

### REQ-10: Line Numbers & Gutter Styling

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`
- **Public Surface Covered**: `GutterStyle`, `LineNumberStyle`, `defaultIssueIcon`
- **Scenario to Implement**: Render `CodeField` with `GutterStyle.none`, selective visibility flags (`showErrors: false`, `showFoldingHandles: false`, `showLineNumbers: false`), custom `LineNumberStyle`, `defaultIssueIcon`, and a `GutterStyle.textStyle` carrying conflicting `fontSize`/`fontFamily`/`height` alongside allowed `color`/`fontWeight`/`letterSpacing`.
- **Assertions Required**:
  - `GutterStyle.none` collapses the gutter completely.
  - `GutterStyle.textStyle` metric overrides (`fontSize`, `fontFamily`, `height`) remain locked to `CodeField.textStyle` while visual properties apply.
  - `defaultIssueIcon` renders cleanly for each `IssueType`.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Check line-number vertical alignment under custom `height: 1.6` on both renderers.

### REQ-11: Named Sections Module

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/test/example_verification_test.dart`, `example/lib/common/snippets.dart`
- **Public Surface Covered**: `NamedSection`, `AbstractNamedSectionParser`, `BracketsStartEndNamedSectionParser`
- **Scenario to Implement**: Parse code containing `// [START section1]` ... `// [END section1]` via `BracketsStartEndNamedSectionParser`, inspect extracted `NamedSection` objects, implement a custom `AbstractNamedSectionParser`, test `readOnlySectionNames = {'section1'}` (edits blocked on `text`/`value`, allowed via `fullText`), and test `visibleSectionNames = {'section1'}` (preserves line numbering & `fullText`).
- **Assertions Required**:
  - Marker comment lines are hidden in visible `text` and preserved in `fullText`.
  - Editing a read-only section via `controller.text` is rejected while `controller.fullText` succeeds.
  - Non-existent section names in `readOnlySectionNames` are ignored safely.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify behavior when `visibleSectionNames` hides lines above the visible section (line number offset stays accurate).

### REQ-12: Pub.dev Entrypoint & Fork Behavior Verification

- **Package & Barrel(s)**: `zuraffa_code_editor` — `package:zuraffa_code_editor/zuraffa_code_editor.dart`
- **Target Example File(s)**: `example/lib/main.dart`, `example/pubspec.yaml`, `example/README.md`, `example/test/example_verification_test.dart`
- **Public Surface Covered**: Unified `example/lib/main.dart` hub linking existing `01.minimal`, `02.code_field`, `03.change_language_theme`, `04.performance` demos; fork-specific RTL fallback, Java mode repair, HTML via `xml` mode, and large-document performance smoke.
- **Scenario to Implement**: Add a canonical `example/lib/main.dart` launcher (keeping `01..04` intact), convert `zuraffa_code_editor: { path: ../ }` to block YAML style, rewrite `example/README.md` with `arrrrny/zuraffa_code_editor` links, and verify in tests: RTL `Directionality` falls back to `textField` renderer; Java `#` and triple-quoted strings preserve highlighting; HTML highlights via `xml` mode; a 5,000-line document initializes and edits swiftly.
- **Assertions Required**:
  - `example/lib/main.dart` pumps cleanly in widget tests and navigates to all 4 sub-demos.
  - RTL subtree renders without crashing `re_editor`.
  - Java snippet with `#` and `"""..."""` does not collapse to a single plain highlight node.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Flag `dependency_overrides: xml: 7.2.0` in `example/pubspec.yaml` and update stale `akvelon/flutter-code-editor` links in `example/README.md`.

## 5. Public API Coverage Accounting

| Package | Barrel | Total Symbols | Primary Symbols | Zorphy Companions (Parents) | Covered by REQs | Unaccounted |
| ------- | ------ | ------------- | --------------- | --------------------------- | --------------- | ----------- |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`analyzer`) | 8 | 8 | 0 (0) | `REQ-01` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`autocomplete`) | 1 | 1 | 0 (0) | `REQ-02` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`code`) | 6 | 6 | 0 (0) | `REQ-03` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`code_field`) | 9 | 9 | 0 (0) | `REQ-04..REQ-05` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`code_modifiers`) | 5 | 5 | 0 (0) | `REQ-06` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`code_theme`) | 2 | 2 | 0 (0) | `REQ-07` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`folding`) | 6 | 6 | 0 (0) | `REQ-08` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`gutter`) | 2 | 2 | 0 (0) | `REQ-09` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`line_numbers`) | 3 | 3 | 0 (0) | `REQ-10` | `0` |
| `zuraffa_code_editor` | `zuraffa_code_editor.dart` (`named_sections`) | 3 | 3 | 0 (0) | `REQ-11` | `0` |
| `zuraffa_code_editor` | **Total (`zuraffa_code_editor.dart`)** | **45** | **45** | **0 (0)** | **`REQ-01..REQ-12`** | **`0`** |

## 6. Gap & Workaround Log

| Req ID | Owning Repo | Misfire Summary | Issue (`/oracle-create-issue`) | Workaround / Status |
| ------ | ----------- | --------------- | ------------------------------ | ------------------- |
| REQ-02 | arrrrny/zuraffa_code_editor | Default `reEditor` `CodeController.value` full-text replacement with a shorter result truncates to the old text prefix; the async `@` trigger never arms because the new text was lost. | [#198](https://github.com/arrrrny/zuraffa_code_editor/issues/198) | Test drives every edit one character at a time (WORKAROUND tag in `example/test/example_verification_test.dart`); passes. Proper fix: correct full-text replacement/diff in `CodeController.value` and the reEditor sync. |
| REQ-06 | arrrrny/zuraffa_code_editor | `CodeController.value` applies `CloseBlockModifier` with the new selection against the old text and drops the closing brace (`'  {\n    x;\n  '` + `'}'` becomes a trailing space instead of `}`); the direct modifier API is correct. | [#198](https://github.com/arrrrny/zuraffa_code_editor/issues/198) (same value-setter defect) | REQ-06 calls `CloseBlockModifier.updateString` directly (WORKAROUND tag); passes. Proper fix: dispatch modifiers with the pre-edit text and selection. |
