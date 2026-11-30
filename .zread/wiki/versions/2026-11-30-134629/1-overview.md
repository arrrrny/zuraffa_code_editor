This page is the entry point to the Zuraffa Code Editor wiki. Its scope is deliberately narrow: what the package is, what it gives you out of the box, the three objects every integration is built from, and the order in which to read the rest of the documentation. Anything about *how* the renderer, folding engine, or search strategies work internally lives in the Deep Dive pages linked at the end.

## What This Package Is

Zuraffa Code Editor is a **customizable Flutter code field** — a document editor widget for source code, not a syntax-highlighting text label. It is a maintained fork of `flutter_code_editor` 0.3.5, published on pub.dev as a versioned Dart/Flutter package that you add as a dependency rather than copy into your app. The published package targets Dart `>=3.11.0` and Flutter `>=3.41.0`, and it declares all six platforms (Android, iOS, Linux, macOS, Windows, web) explicitly so the web claim cannot silently regress when a dependency changes.

Two characteristics define the fork's identity and are worth internalizing before anything else. First, **the code is drawn by `re_editor`, not by a Flutter `TextField`** — a change introduced in 0.4.0 that makes a 50,000-line document cost the same to draw as a one-screen document. Second, **a folded block keeps its closing line visible**, so folding `parsers: [ ... ]` leaves `parsers: [  ],` on screen rather than a dangling opener. Everything else in the feature list is inherited and extended from upstream.

Sources: [pubspec.yaml](pubspec.yaml#L1-L30), [README.md](README.md#L14-L62), [CHANGELOG.md](CHANGELOG.md#L44-L60)

## Capability Summary

The feature set is broad, but for a beginner it collapses into five groups. Each group maps to a subsystem in `lib/src`, and each subsystem has a dedicated page later in this wiki.

| Capability | What you get | Default state | Learn more |
|---|---|---|---|
| Syntax highlighting | 100+ languages via the `highlight` package's `Mode` objects | Language must be supplied; whole-document parse is **off** | [Syntax Highlighting & Language Support](3-syntax-highlighting-and-language-support) |
| Code folding | Foldable blocks with the closing line kept visible | On, with gutter chevrons | [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers) |
| Autocompletion | Popup over language keywords, existing words, and custom words | On; disable via `controller.popupController.enabled` | [Autocompletion Engine & Custom Triggers](15-autocompletion-engine-and-custom-triggers) |
| Gutter & line numbers | Line numbers, fold handles, and analyzer error icons in one column | All three shown | [Configuring the Gutter & Line Numbers](8-configuring-the-gutter-and-line-numbers) |
| Analysis | Pluggable analyzers producing gutter diagnostics | `DefaultLocalAnalyzer` (unmatched pairs) | [Pluggable Code Analysis & Gutter Diagnostics](16-pluggable-code-analysis-and-gutter-diagnostics) |

The one default that surprises people is highlighting. `CodeController.highlightEnabled` is **false** by default because the whole-document parse is quadratic in length; the `re_editor` renderer highlights the code itself, so nothing needs the flag. Only the legacy text field renderer turns it on, and it does so while mounted.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L86-L127), [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L109-L156), [abstract.dart](lib/src/analyzer/abstract.dart#L11-L18)

## The Three Objects

Every integration, from the minimal example to the performance demo, is built from the same three objects. Understanding this trio is sufficient to read any example in the repository.

**`CodeController`** is the document and the brain. It extends `TextEditingController`, owns the full text, the language `Mode`, the analyzer, the code modifiers, the fold state, the history, and the search controller. Because it is a `TextEditingController`, it can also be handed to a plain Flutter `TextField` — that is exactly what the minimal example does.

**`CodeTheme`** is an `InheritedWidget` that carries a `CodeThemeData` down the tree. `CodeThemeData` wraps a map of style names to `TextStyle`s, keyed by the class names the highlighter emits (`keyword`, `comment`, `class`, `function`, and so on), which is why any `flutter_highlight` theme file drops straight in.

**`CodeField`** is the widget. It takes the controller, reads the theme from context, and draws the gutter plus the editable code with the renderer you select.

```mermaid
graph TD
    A["flutter_highlight theme map"] --> B["CodeThemeData"]
    B --> C["CodeTheme (InheritedWidget)"]
    C --> D["CodeField"]
    E["CodeController\nTextEditingController"] --> D
    E --> F["Code document + language Mode"]
    E --> G["Analyzer → gutter issues"]
    E --> H["Modifiers, history, search"]
    D --> I["CodeFieldRenderer.reEditor (default)\nvisible lines only"]
    D --> J["CodeFieldRenderer.textField\nwhole document"]
    D --> K["Gutter: numbers, fold handles, errors"]
```

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L41-L61), [code_theme.dart](lib/src/code_theme/code_theme.dart#L1-L19), [code_theme_data.dart](lib/src/code_theme/code_theme_data.dart#L4-L44), [code_controller.dart](lib/src/code_field/code_controller.dart#L66-L84)

## Installation and a Minimal Editor

Add the package, then build the three objects. This is the shape of every example in the repository — the minimal example simply swaps `CodeField` for a `TextField` to prove the controller is renderer-agnostic.

```dart
import 'package:flutter/material.dart';
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';
import 'package:flutter_highlight/themes/monokai-sublime.dart';
import 'package:highlight/languages/java.dart';

final controller = CodeController(text: '...', language: java);

@override
Widget build(BuildContext context) {
  return CodeTheme(
    data: CodeThemeData(styles: monokaiSublimeTheme),
    child: CodeField(controller: controller),
  );
}
```

Sources: [README.md](README.md#L67-L105), [main.dart](example/lib/01.minimal/main.dart#L14-L30), [main.dart](example/lib/02.code_field/main.dart#L16-L35)

## Choosing a Renderer

`CodeField` draws with one of two renderers, and this is the single most consequential choice you make. The default is `reEditor`.

| | `CodeFieldRenderer.reEditor` | `CodeFieldRenderer.textField` |
|---|---|---|
| Layout cost | Only on-screen lines | Whole document, every change |
| Large documents | The intended path | Degrades with length |
| Fold marker (` …`) | Not drawn; gutter chevron is the affordance | Drawn |
| Per-line `lineBackgroundBuilder` | Not available | Available |
| Right-to-left text | Not used — RTL falls back automatically | Used for RTL |
| `autofocus` | Honoured | Never focuses itself |

The RTL fallback is automatic: a field whose resolved text direction is right to left is drawn with the text field renderer because `re_editor` 0.10.0 hardcodes `TextDirection.ltr`. You do not configure this.

Sources: [code_field_renderer.dart](lib/src/code_field/code_field_renderer.dart#L1-L15), [README.md](README.md#L130-L161), [code_field.dart](lib/src/code_field/code_field.dart#L175-L188)

## Repository Layout

The package is a single library with a flat feature-module structure under `lib/src` — 138 Dart files, 14,467 physical lines (12,438 non-blank; a code-only count that strips comments is lower, around 9.8k). The public surface is the barrel file `lib/zuraffa_code_editor.dart`, which re-exports selected files only; anything not exported there is internal and may change.

```
lib/
├── zuraffa_code_editor.dart     # public barrel — the only import you need
└── src/
    ├── code/                    # document model: Code, CodeLine, tokens, ranges
    ├── code_field/              # CodeField, CodeController, renderers, shortcuts
    ├── code_theme/              # CodeTheme, CodeThemeData
    ├── highlight/               # highlight → re_highlight conversion
    ├── folding/                 # foldable blocks and parsers
    ├── hidden_ranges/           # hidden lines, numbering breakpoints
    ├── named_sections/          # named + read-only regions
    ├── single_line_comments/    # single-line comment parsing
    ├── service_comment_filter/  # ServiceCommentFilter — read-only/named-section comments
    ├── gutter/ · line_numbers/  # gutter column and its style
    ├── analyzer/                # AbstractAnalyzer + shipped analyzers
    ├── autocomplete/            # completer and custom triggers
    ├── search/                  # search controller, strategies, widgets
    ├── history/                 # undo/redo records and limit stack
    ├── code_modifiers/          # indent, outdent, tab, bracket insertion
    └── wip/ · util/ · sizes.dart
example/lib/                     # 01.minimal → 04.performance, runnable
test/src/                        # mirrors lib/src loosely — see note below
specs/ · .specify/               # spec-driven workflow artifacts
```

The `test/src/` tree is not a one-to-one mirror of `lib/src`: both hold 18 directories, but `test/src/gutter/` covers both `lib/src/gutter/` and `lib/src/line_numbers/`, `lib/src/service_comment_filter/` is exercised through `test/src/code_field/` and `test/src/folding/`, and `test/src/common/` (test fixtures) plus `test/src/single_line_comment/` (a subset of `lib/src/single_line_comments/`) have no same-named sibling.

Sources: [zuraffa_code_editor.dart](lib/zuraffa_code_editor.dart#L1-L46), [code.dart](lib/src/code/code.dart#L33-L33), [code_history_controller.dart](lib/src/history/code_history_controller.dart#L28-L28)

## Where to Go Next

Read in this order; each page assumes only what precedes it.

1. **[Quick Start](2-quick-start)** — a complete runnable editor with theme, language, and gutter configuration.
2. **[Syntax Highlighting & Language Support](3-syntax-highlighting-and-language-support)** — languages, custom `Mode`s, and the `highlightEnabled` trade-off.
3. **[Keyboard Shortcuts & Code Modifiers](4-keyboard-shortcuts-and-code-modifiers)** — Tab/Shift-Tab, comment toggling, and the modifier pipeline.
4. **[Applying & Customizing Themes](7-applying-and-customizing-themes)** and **[Configuring the Gutter & Line Numbers](8-configuring-the-gutter-and-line-numbers)** — the styling surface.
5. Then the Deep Dive, starting with **[Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield)** and **[Document State & Offset Mapping](10-document-state-and-offset-mapping)**, which together explain why the rest of the internals are shaped the way they are.

If you are arriving from `flutter_code_editor`, also read **[Migration Guides & Upstream Divergence](21-migration-guides-and-upstream-divergence)** — the import swap is one line, but the rendering behaviour changed.