This page explains how the editor turns raw text into colored, tokenized code — and how you, as a developer, choose a language, swap themes, and understand what happens under the hood. By the end you will know how a `Mode` becomes colored spans, why there are **two** highlighting engines, and the one performance rule that keeps large files usable.

## The Big Picture: Two Engines, One Grammar

The editor ships with a deliberate architectural split. The default renderer (`re_editor`) highlights code **itself** using a converted grammar, while the alternative `TextField` renderer relies on the package's **own** parse to build colored spans. Both read from the same source: a highlight.js-style grammar called a `Mode`, imported from `package:highlight`.

```mermaid
flowchart TD
    A["Your Mode<br/>(package:highlight/languages/*)"] --> B["CodeController.language"]
    B --> C{"Which renderer?"}
    C -->|"re_editor (default)"| D["ReHighlightModeConverter<br/>Mode → re.Mode"]
    D --> E["re_editor highlights natively"]
    C -->|"TextField / RTL"| F["highlight.parse()<br/>package's own parse"]
    F --> G["Node tree (Result)"]
    G --> H["SpanBuilder → TextSpan"]
    H --> I["Colored code on screen"]
```

The crucial takeaway for beginners: **you never talk to either engine directly.** You hand a `Mode` to the controller and the correct path is chosen for you. The two engines share the highlight.js grammar shape, so one grammar serves both.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L66-L84), [re_highlight_mode_converter.dart](lib/src/highlight/re_highlight_mode_converter.dart#L6-L16)

## Choosing a Language

A language is just a `Mode` value. You import the one you want from `package:highlight` and pass it to the controller's `language` property. The controller registers that mode under a **synthetic key** derived from the mode's hash code, then parses with that key — so *any* mode works, including custom ones the package does not ship.

```dart
import 'package:highlight/languages/java.dart';

final controller = CodeController(
  text: javaFactorialSnippet,
  language: java,
);
```

A critical rule follows from the synthetic key: **do not call `highlight.registerLanguage` yourself.** The name you pick is not the key the controller parses with, so your registration is either ignored or — if you happen to collide with the synthetic key — actively harmful. Hand the mode straight to `language` and it is used.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L69-L84), [code_controller.dart](lib/src/code_field/code_controller.dart#L485-L501), [main.dart](example/lib/02.code_field/main.dart#L8-L16)

### A Note on HTML

Beginners often look for an `html` language and cannot find one. The `highlight` package defines **no `html` mode** — HTML is one of the aliases of its `xml` mode (alongside `xhtml`, `svg`, `xsd`, and others). The example app therefore maps both `'html'` and `'xml'` to the same `xml` `Mode` instance. This is expected behavior, not a bug.

Sources: [constants.dart](example/lib/03.change_language_theme/constants.dart#L10-L27)

## The Performance Rule You Must Know

The package's own parse is **quadratic** in the document's length. For this reason `highlightEnabled` is **off by default**, and the default is what makes a large document usable — a fifty-thousand-line file would otherwise take the better part of a minute to open, and every keystroke would pay that cost again.

You do not need to turn it on. The `re_editor` renderer highlights the code itself, and folding and service comments are found in the raw text when there is no highlight tree. The `TextField` renderer is the one exception: because it draws code with highlighted spans, it **turns the flag on automatically** while it is mounted, and turns it off again on dispose.

| Renderer | Needs `highlightEnabled`? | Who enables it |
|---|---|---|
| `re_editor` (default) | No | Nobody — stays off |
| `TextField` / RTL layout | Yes | The field, automatically, while mounted |

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L86-L127), [code_field.dart](lib/src/code_field/code_field.dart#L422-L450), [code_field.dart](lib/src/code_field/code_field.dart#L458-L467)

## How a Mode Becomes Colored Text

When the package's own parse runs, it produces a tree of `Node` objects (a `Result`). The `SpanBuilder` walks that tree and emits Flutter `TextSpan`s, looking up each node's `className` in the theme's style map. A node with no matching style simply inherits its ancestor's style, so styling cascades naturally through nested nodes.

```mermaid
flowchart LR
    A["Result (Node tree)"] --> B["SpanBuilder.build()"]
    B --> C{"node.className in theme?"}
    C -->|"yes"| D["Apply theme.styles[className]"]
    C -->|"no"| E["Inherit ancestor style"]
    D --> F["TextSpan"]
    E --> F
```

The style lookup is a single line — `theme?.styles[node.className] ?? ancestorStyle` — which is why themes are keyed by the same scope names the grammars emit.

Sources: [span_builder.dart](lib/src/code_field/span_builder.dart#L53-L84), [span_builder.dart](lib/src/code_field/span_builder.dart#L149-L171), [node.dart](lib/src/highlight/node.dart#L7-L20)

## Themes and Scope Names

A `CodeThemeData` is a map of `TextStyle`s keyed by **scope name**. The constructor offers named helpers (`classStyle`, `commentStyle`, `keywordStyle`, and so on) that populate this map for you. The shipped grammars name their scopes the way highlight.js v9 did — `class`, `function`, `title`, `params`, `string` — and the shipped themes use the same keys, so a grammar's emitted scopes and a theme's keys line up **without any translation layer**.

| Constructor argument | Scope key it fills |
|---|---|
| `classStyle` | `class` |
| `commentStyle` | `comment` |
| `functionStyle` | `function` |
| `keywordStyle` | `keyword` |
| `paramsStyle` | `params` |
| `quoteStyle` | `quote` |
| `titleStyle` | `title` |
| `variableStyle` | `variable` |

Sources: [code_theme_data.dart](lib/src/code_theme/code_theme_data.dart#L4-L49), [re_highlight_theme.dart](lib/src/code_theme/re_highlight_theme.dart#L38-L57)

## Under the Hood: The Conversion and Fix-Up Layer

Two behind-the-scenes mechanisms keep highlighting correct. First, the `ReHighlightModeConverter` translates a `package:highlight` `Mode` into the equivalent `re_highlight` `Mode` — mostly a field rename (`className` becomes `scope`) plus a few type reconciliations. Each mode is converted **once** and cached, because a grammar shares one mode object across many places and conversion is not free.

Second, `mode_patches.dart` fixes known grammar defects before parsing. The shipped Java mode, for example, declares `illegal: "<\/|#"`, which makes a single stray `#` erase every other class in the file; it also lacks a triple-quoted string mode, so `"""` breaks the parse. The patch supplies a corrected copy. These patches apply to **both** engines, because the converter runs the patch before converting.

```mermaid
flowchart TD
    A["Caller's Mode"] --> B["modeToRegister()<br/>apply defect patches"]
    B --> C{"Engine"}
    C -->|"re_highlight"| D["ReHighlightModeConverter<br/>(cached per Mode)"]
    C -->|"highlight"| E["registerLanguage<br/>under synthetic key"]
```

Sources: [re_highlight_mode_converter.dart](lib/src/highlight/re_highlight_mode_converter.dart#L17-L81), [mode_patches.dart](lib/src/highlight/mode_patches.dart#L4-L44)

### Embedded Sub-Languages

Some languages embed others — markdown embeds HTML, Dart doc comments embed markdown, Dockerfile `RUN` bodies embed shell. The highlighter resolves an embedded language **by name** in a registry, and the controller registers only the names a given mode's graph actually reaches (following `contains`, `variants`, `starts`, and `refs`, with cycle protection). Without this, embedded fragments would silently fall back to plain text. The set of registered names is intentionally small — only what the bundled modes reference — so consumers are not forced to carry the entire ~190-mode registry.

Sources: [sub_languages.dart](lib/src/highlight/sub_languages.dart#L1-L45), [code_controller.dart](lib/src/code_field/code_controller.dart#L503-L581)

## Where Highlighting Meets Folding

The highlight tree does double duty: the `HighlightFoldableBlockParser` reads comment, keyword, and string nodes to decide where foldable blocks begin and end (for example, a multi-line comment node becomes a fold region). When no highlight is available, a text-based parser reads the raw characters instead. This is why folding still works with `highlightEnabled` off — but note that parsers needing a full node tree only run when the highlight is present.

Sources: [highlight.dart](lib/src/folding/parsers/highlight.dart#L44-L108), [code.dart](lib/src/code/code.dart#L80-L100)

## Your Next Steps

- To style the editor beyond scope colors, continue to [Applying & Customizing Themes](7-applying-and-customizing-themes).
- To understand why there are two renderers and which to pick, read [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield).
- To see how the node tree is cached and sliced for the visible region, read [Span Building & Render Caching](11-span-building-and-render-caching).
- To register a brand-new custom language, the relevant spec lives at [register-custom-language](.specify/specs/register-custom-language).