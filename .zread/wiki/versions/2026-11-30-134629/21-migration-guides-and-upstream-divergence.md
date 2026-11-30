`zuraffa_code_editor` began as a fork of Flutter's code editing packages and evolved through two major architectural shifts: first preserving **visible closing lines** during code folding, and second replacing Flutter's single-paragraph `TextField` layout engine with **`re_editor`**'s line-virtualized renderer. This guide walks beginner developers through every version migration path—from the earliest `code_text_field` days through `0.1`, `0.2`, `0.3`, and the `0.4.0` `re_editor` transition—and explains how upstream issues from `akvelon/flutter-code-editor` are triaged, patched, or diverged from in this repository.

Sources: [README.md](README.md#L22-L46), [doc/migrating/re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L1-L23)

## Project Lineage & Why the Fork Diverges from Upstream

Before migrating an existing codebase, it helps to understand the three generations of the editor's ancestry. The package was originally forked from `BertrandBev/code_field` (`0.0.9`), which itself wrapped Flutter's `TextField` with line numbers, syntax highlighting, and read-only regions. It was then maintained upstream by Akvelon as `code_text_field` and later `flutter_code_editor` (up to `0.3.5`). Finally, `zuraffa_code_editor` forked `flutter_code_editor` `0.3.5` at version `0.1.0` to address two fundamental architectural limitations in the upstream design.

The diagram below illustrates the lineage of the codebase and the decision flow inside `CodeField` as it dispatches between the modern `re_editor` renderer and the legacy `TextField` renderer.

```mermaid
flowchart TD
    A[BertrandBev/code_field 0.0.9] --> B[Akvelon/code_text_field -> flutter_code_editor 0.3.5]
    B --> C{Zuraffa Fork 0.1.0 - 0.3.6}
    C -->|Divergence 1: Visible Closing Lines| D[Fold keeps closing bracket visible: parsers: &#91;  &#93;,]
    C -->|Divergence 2: Web & Autocomplete| E[In-house Trie replaces autotrie / dart:io]
    C -->|Divergence 3: Quadratic Highlight Bottleneck| F[0.4.0 re_editor Migration]
    F --> G{CodeField Renderer Selection}
    G -->|Default: LTR or LTR snippet| H[CodeFieldRenderer.reEditor]
    G -->|Explicit textField or RTL locale| I[CodeFieldRenderer.textField]
    H -->|Toggles via setHighlightEnabledSilently| J[highlightEnabled = false]
    I -->|Toggles via setHighlightEnabledSilently| K[highlightEnabled = true]
```

### Divergence 1: Visible Closing Lines When Folding Code

In upstream `flutter_code_editor`, collapsing a foldable block hid the entire block through the end of its final line. If you folded a Dart or Java widget or array declaration such as `parsers: [ ... ]`, the opening line `parsers: [` remained on screen while its matching closing line `],` disappeared—leaving broken-looking syntax. From `0.1.0` onward, `zuraffa_code_editor` anchors the hidden range at the *start* of the closing line rather than past its end, so folded blocks always display their closing token (`parsers: [  ],`, `void method() {  }`, or `ScraperConfig();`).

Sources: [README.md](README.md#L26-L32), [CHANGELOG.md](CHANGELOG.md#L831-L855)

### Divergence 2: Web Compatibility & In-House Autocompletion

Upstream `flutter_code_editor` could not compile for Flutter Web because its autocompletion dependency (`autotrie`) imported `dart:io` at its root entry point solely to support unused file-persistence helpers (`AutoComplete.fromFile` and `AutoComplete.persist`). In `zuraffa_code_editor`, `autotrie` was replaced with an in-house pure-Dart trie engine in `lib/src/autocomplete/auto_complete.dart`, removing `dart:io` from the dependency graph and enabling genuine support across Android, iOS, Linux, macOS, Windows, and Web.

Sources: [.specify/chores/list-web-as-supported-platform/assessment.md](.specify/chores/list-web-as-supported-platform/assessment.md#L30-L73), [pubspec.yaml](pubspec.yaml#L20-L30)

### Divergence 3: Eliminating Quadratic Whole-Document Parsing (`0.4.0`)

Profiling large files (50,000+ lines) revealed two bottlenecks in the legacy `TextField` architecture: laying out the entire document as a single Flutter paragraph on every keystroke, and running a quadratic $O(n^2)$ syntax parse via `package:highlight` on every text change. Version `0.4.0` resolved both by integrating `re_editor` for line-by-line virtualized rendering and turning off `CodeController`'s internal highlighter by default.

| Metric (50,000-Line Document) | Legacy `TextField` + `highlight` (`< 0.4.0`) | `re_editor` + `re_highlight` (`>= 0.4.0`) | Improvement |
|---|---|---|---|
| `CodeController` Construction | 47,000 ms | 743 ms | **~63× faster** |
| Single-Character Keystroke Edit | 58,725 ms | 1,223 ms | **~48× faster** |

Sources: [doc/migrating/re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L25-L53), [README.md](README.md#L108-L128)

## Step-by-Step Historical Migration Guides

If you are upgrading an application from an older release or from upstream `flutter_code_editor`, follow the step-by-step checklist corresponding to your starting version below.

### 1. Migrating from `code_text_field` to `0.1`

When moving from the early `code_text_field` package to `0.1`, three adjustments are required in your widget tree and controller setup:

1. **Update the package import**: Replace `package:code_text_field/code_text_field.dart` with `package:zuraffa_code_editor/zuraffa_code_editor.dart`.
2. **Replace `CodeField.expands` with `Expanded`**: Do not pass `expands: true` directly to `CodeField`, because doing so causes the code text to scroll while line numbers in the gutter remain frozen. Instead, wrap the entire `CodeField` widget in an `Expanded` widget inside a `Column` or `Row`.
3. **Move the theme to the `CodeTheme` ancestor widget**: Instead of passing a theme directly to `CodeController`, wrap your `CodeField` with the `CodeTheme` widget and pass a `CodeThemeData` instance.

```dart
// 0.1+ Pattern: Wrap CodeField in Expanded and CodeTheme
CodeTheme(
  data: CodeThemeData(styles: monokaiSublimeTheme),
  child: Expanded(
    child: CodeField(
      controller: controller,
    ),
  ),
)
```

Sources: [doc/migrating/0.1.md](doc/migrating/0.1.md#L1-L12)

### 2. Migrating from `0.1` to `0.2`

Upgrading from `0.1.x` to `0.2.0` introduced three small API renames and removals to align with Flutter's evolving text input APIs:

1. **Use `text` instead of `rawText`**: The controller property `rawText` was renamed to `text` (while `fullText` accesses the untruncated document across folds).
2. **Remove `webSpaceFix` from `CodeController`**: The `webSpaceFix` constructor parameter was removed from `CodeController`.
3. **Fix `IntendModifier` to `IndentModifier`**: If you referenced the typo `IntendModifier` in a custom modifier list, update the class name to `IndentModifier`. (Note: in `0.2.0` and `0.3.0`, upstream also removed `CodeController.stringMap` and deprecated `lineNumbers` / `lineNumberStyle` in favor of `GutterStyle`).

Sources: [doc/migrating/0.2.md](doc/migrating/0.2.md#L1-L6), [CHANGELOG.md](CHANGELOG.md#L880-L884), [CHANGELOG.md](CHANGELOG.md#L992-L998)

### 3. Migrating from `flutter_code_editor` (`0.3.5`) to `zuraffa_code_editor`

Migrating from upstream `flutter_code_editor` is a **drop-in import swap** at the API level:

```dart
// Before (upstream flutter_code_editor)
import 'package:flutter_code_editor/flutter_code_editor.dart';

// After (zuraffa_code_editor)
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';
```

Because all public class names (`CodeField`, `CodeController`, `CodeTheme`, `CodeThemeData`, `GutterStyle`, etc.) are preserved, your existing Dart code compiles without modification, and folded blocks now keep their closing lines visible automatically.

Sources: [README.md](README.md#L34-L46)

## The `0.4.0` `re_editor` Migration: Breaking Changes & Checklist

The transition to `0.4.0` marked the most significant breaking change in the package's history. Backward compatibility at the behavior level was superseded by the need for fast, virtualized rendering on large files. The table below summarizes every API addition, default change, and behavioral shift introduced in `0.4.0`, followed by a detailed explanation of each item.

| Area | Pre-`0.4.0` Behavior | `0.4.0+` Behavior & Migration Action |
|---|---|---|
| **Rendering Engine** | Always rendered by Flutter `TextField` / `EditableText` | Defaults to `renderer: CodeFieldRenderer.reEditor`. Pass `renderer: CodeFieldRenderer.textField` to `CodeField` to use the legacy engine. |
| **Internal Highlighting** | `CodeController` parsed the whole document on every keystroke | `CodeController.highlightEnabled` defaults to `false`. `CodeField` automatically toggles it via `setHighlightEnabledSilently`. |
| **Right-to-Left (RTL) Text** | Rendered directly by `TextField` in RTL mode | Automatically falls back to `CodeFieldRenderer.textField` whenever resolved `textDirection` is `TextDirection.rtl`. |
| **Full Document Text** | `controller.text` / `controller.fullText` | `controller.text` returns **visible** text (excluding folded/hidden lines); `controller.fullText` returns the **entire** source document. |
| **Clipboard with Folds** | Standard `TextField` copy/cut | Use `controller.copySelection()` and `controller.cutSelection()` (wired automatically to shortcuts) to include folded lines. |
| **Lifecycle & Focus** | No explicit disposal flag; no autofocus | Added `controller.isDisposed` for post-frame safety and `CodeField.autofocus` (defaults to `false`, honored only by `reEditor`). |

Sources: [doc/migrating/re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L151-L159), [CHANGELOG.md](CHANGELOG.md#L44-L105), [lib/src/code_field/code_field.dart](lib/src/code_field/code_field.dart#L175-L228)

### Understanding `CodeFieldRenderer` and Automatic Highlight Toggling

In `lib/src/code_field/code_field_renderer.dart`, `CodeFieldRenderer` is a two-value enum: `reEditor` (the default) and `textField`. When `CodeField` mounts or updates its dependencies, `_syncEffectiveRenderer()` checks both the requested `widget.renderer` and the ambient `Directionality` (or `widget.textDirection`). If the effective direction is RTL (`TextDirection.rtl`), it automatically switches `_textFieldRenderer` to `true` regardless of the default, because `re_editor` `0.10.0` hardcodes left-to-right (`TextDirection.ltr`) paragraph layout.

Whenever the effective renderer changes, `CodeField` calls `controller.setHighlightEnabledSilently(useTextField)`. This method updates `CodeController._highlightEnabled` without calling `notifyListeners()`, preventing `setState() or markNeedsBuild() called during build` errors while ensuring the `TextField` renderer receives highlighted spans and the `re_editor` renderer avoids the $O(n^2)$ `package:highlight` parse.

Sources: [lib/src/code_field/code_field_renderer.dart](lib/src/code_field/code_field_renderer.dart#L1-L15), [lib/src/code_field/code_field.dart](lib/src/code_field/code_field.dart#L422-L456), [lib/src/code_field/code_controller.dart](lib/src/code_field/code_controller.dart#L86-L127)

### Distinguishing Visible Text (`text`) from Full Source (`fullText`)

A critical concept when migrating to `0.4.0` is the distinction between **visible text** and **full text** on `CodeController`. Because `CodeController` still extends Flutter's `TextEditingController`, its `text` and `value` getters operate on the **visible** document—the source code with folded blocks and hidden named sections or service comments removed. Meanwhile, `controller.fullText` gets and sets the **complete, unfolded source string**.

Internally, `CodeFieldRe` bridges `CodeController` and `re_editor` by pushing `widget.controller.text` (the visible text) into `ReEditorCodeController` and mapping edits back through `LinePositionMapper` so hidden lines outside the viewport are preserved in `fullText`. Similarly, because `re_editor` normally copies only what is visible on screen when its built-in copy/cut shortcuts fire, `CodeFieldRe` overrides those actions to call `controller.copySelection()` and `controller.cutSelection()`, ensuring folded lines are included when you copy or cut.

Sources: [README.md](README.md#L373-L383), [lib/src/code_field/code_controller.dart](lib/src/code_field/code_controller.dart#L801-L809), [lib/src/code_field/code_field_re.dart](lib/src/code_field/code_field_re.dart#L26-L35), [lib/src/code_field/code_field_re.dart](lib/src/code_field/code_field_re.dart#L182-L193)

## Behavioral Divergences Between the Two Renderers

While `CodeField` preserves a unified widget API across both rendering backends, `re_editor` `0.10.0` has four specific limitations compared to Flutter's `TextField`. Understanding these differences helps you choose the right `CodeFieldRenderer` for your platform and use case.

| Feature / Behavior | `CodeFieldRenderer.reEditor` (Default) | `CodeFieldRenderer.textField` (Legacy Fallback) |
|---|---|---|
| **Large Files (>5k lines)** | Virtualized line-by-line layout; smooth 60fps scrolling | Lays out the whole document as one `RenderParagraph`; slow on large files |
| **RTL Layouts (`textDirection: rtl`)** | Not supported (`TextDirection.ltr` hardcoded in `re_editor`) | Fully supported; `CodeField` switches to `textField` automatically for RTL |
| **Fold Ellipsis (` …`)** | Not drawn (uses gutter fold chevron `v` / `>` instead) | Draws ` …` at the end of the kept line via `SpanBuilder` |
| **Current-Line Highlight (`currentLineColor`)** | Supported via `CodeEditorStyle.cursorLineColor` | Supported via `LineBackgroundLayer` |
| **Per-Line Background (`lineBackgroundBuilder`)** | Not supported (no per-line background hook in `re_editor`) | Supported via `LineBackgroundLayer` behind `TextField` |
| **Mobile Enter Key (Android / iOS)** | Breaks the line (handled by `re_editor`'s mobile focus node before `Shortcuts`) | Commits autocomplete suggestions / navigates search matches |
| **Desktop Enter, Tab, Undo, Comment Keys** | Package semantics preserved via `shortcutOverrideActions` | Package semantics preserved via `FocusableActionDetector` |

Sources: [doc/migrating/re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L110-L137), [README.md](README.md#L130-L161), [lib/src/code_field/code_field_re.dart](lib/src/code_field/code_field_re.dart#L151-L193)

### Why the Fold Ellipsis and Per-Line Backgrounds Differ on `re_editor`

In the `textField` renderer, a folded block's first line is rendered with a trailing ` …` ellipsis spliced directly into the `TextSpan` tree. In the `reEditor` renderer, injecting ` …` into the visible string would shift character offsets by two positions on every folded line, breaking the `LinePositionMapper` translation between visible offsets and full-document offsets. Instead, the `CodeGutter` indicator builder paints a fold chevron next to the collapsed line. For the same architectural reason (avoiding unmeasured layout layers in a virtualized viewport), `lineBackgroundBuilder` is only evaluated by the `textField` renderer, whereas `currentLineColor` maps directly to `re_editor`'s native `cursorLineColor` property.

Sources: [README.md](README.md#L150-L160), [lib/src/code_field/code_field_re.dart](lib/src/code_field/code_field_re.dart#L609-L621)

## Upstream Divergence Log: Issue Triage & Dependency Decisions

The fork maintains a systematic record of upstream `akvelon/flutter-code-editor` issues in `.specify/` and `CHANGELOG.md`. Rather than blindly merging upstream patches that assume a `TextField` architecture or older dependency constraints, each upstream issue is evaluated against the fork's architecture.

### Upstream Bug Fixes & Features Ported to the Fork

Where upstream bugs affect the controller logic, folding engine, gutter, or autocomplete popup, their fixes have been ported and adapted to both renderers:

| Upstream Issue | Fork Issue | Resolution in `zuraffa_code_editor` |
|---|---|---|
| `akvelon/flutter-code-editor#83` | `#108` | Deleting a folded block no longer folds its surviving identical twin block. |
| `akvelon/flutter-code-editor#78` | `#117` | Multi-line Scala selective imports (`import users.{ User, ... }`) fold cleanly as a single block. |
| `akvelon/flutter-code-editor#106` | `#116` | Added `CodeController.foldBlocks(Iterable<FoldableBlock>)` to fold multiple blocks in a single notification pass. |
| `akvelon/flutter-code-editor#205` | `#84` | Single-tap commit on mobile autocomplete popups and window-bounded popup clamping. |
| `akvelon/flutter-code-editor#215`, `#312` | `#107` | Gutter icon row heights clamp to the code line box height so the gutter never drifts on small font sizes. |
| `akvelon/flutter-code-editor#259` | `#158` | Gutter is constrained by `ConstrainedBox(maxWidth:)` so narrow fields never overflow with `RenderFlex` errors. |
| `akvelon/flutter-code-editor#230` | `#37` | **Declined / Scoped Out**: Switching to `akvelon/highlighting` is blocked by its `equatable: ^2.0.5` pin and 2023 dormancy. |

Sources: [CHANGELOG.md](CHANGELOG.md#L133-L243), [CHANGELOG.md](CHANGELOG.md#L300-L345), [CHANGELOG.md](CHANGELOG.md#L383-L405), [CHANGELOG.md](CHANGELOG.md#L425-L438), [CHANGELOG.md](CHANGELOG.md#L597-L600)

### Dependency Divergence: `highlight` vs. `highlighting` vs. `re_highlight`

When upstream issue `akvelon/flutter-code-editor#230` requested switching from `package:highlight` to Akvelon's `package:highlighting` fork, an architectural assessment (`switch-to-akvelon-highlighting`) determined that switching was neither possible nor desirable because every release of `highlighting` (`0.9.0+11.8.0`) pins `equatable: ^2.0.5` (conflicting with this repo's `equatable: ^3.0.0`) and has been dormant since November 2023.

Instead, `zuraffa_code_editor` solved highlighting defects in two targeted ways:
1. **Grammar Patching (`mode_patches.dart`)**: In `package:highlight` `0.7.0`, the built-in `java` grammar declares `illegal: "<\\/|#"`, which causes a single `#` outside a string to abort the entire file's syntax highlighting, and lacks triple-quoted string (`""" ... """`) support. `modeToRegister` supplies a patched copy of the `java` mode to the parser while keeping `controller.language` untouched for autocompletion and single-line comment detection.
2. **Grammar Conversion (`ReHighlightModeConverter`)**: To leverage `re_editor` without forcing users to rewrite 100+ language grammar definitions, `ReHighlightModeConverter` automatically converts any `package:highlight` `Mode` object into an equivalent `re_highlight` `Mode` object (mapping `className` to `scope` and recursively converting `contains`, `variants`, `starts`, and `refs`).

Sources: [.specify/chores/switch-to-akvelon-highlighting/assessment.md](.specify/chores/switch-to-akvelon-highlighting/assessment.md#L37-L83), [lib/src/highlight/mode_patches.dart](lib/src/highlight/mode_patches.dart#L1-L45), [lib/src/highlight/re_highlight_mode_converter.dart](lib/src/highlight/re_highlight_mode_converter.dart#L6-L81)

## Next Steps in the Wiki

Now that you understand the migration paths and how `zuraffa_code_editor` diverges from upstream, continue exploring the architecture and feature guides:

- **Understand the dual rendering engines and offset bridging**: [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield)
- **Explore visible vs. full text coordinate mapping**: [Document State & Offset Mapping](10-document-state-and-offset-mapping)
- **Learn how visible closing lines and block detection work**: [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers)
- **See how grammars and themes are applied across both renderers**: [Syntax Highlighting & Language Support](3-syntax-highlighting-and-language-support)
- **Check browser-specific workarounds and web constraints**: [Web Compatibility & JS Workarounds](19-web-compatibility-and-js-workarounds)