This page shows beginners how to apply a syntax theme to Zuraffa Code Editor, switch themes at runtime, and create a small custom theme. A theme controls the colors and text styles used for highlighted code; it is separate from the editor’s gutter configuration and from the base `TextStyle` you pass to `CodeField`.

## Theme model at a glance
Zuraffa Code Editor uses two public classes for themes: `CodeTheme` is an inherited widget that makes theme data available below it in the widget tree, and `CodeThemeData` holds a map of highlight class names to Flutter text styles. The map key is important because the highlighter emits scopes such as `keyword`, `comment`, `function`, `string`, and `root`; the editor looks up the matching key and applies that style to the highlighted text.

```mermaid
flowchart TD
    A[CodeTheme widget] --> B[CodeThemeData]
    B --> C[styles map]
    C --> D[keyword]
    C --> E[comment]
    C --> F[function]
    C --> G[root]
    D --> H[Highlighted code rendering]
    E --> H
    F --> H
    G --> H
```

`CodeTheme` notifies dependents only when the supplied `CodeThemeData` changes, so rebuilding with the same theme data does not trigger a theme update. `CodeThemeData` can be built from a full `styles` map, or from convenience parameters such as `keywordStyle`, `commentStyle`, `functionStyle`, `paramsStyle`, `quoteStyle`, `titleStyle`, and `variableStyle`.

Sources: [code_theme.dart](lib/src/code_theme/code_theme.dart#L1-L19), [code_theme_data.dart](lib/src/code_theme/code_theme_data.dart#L1-L59)

## Applying a pre-defined theme
The package supports pre-defined theme maps from `flutter_highlight`. To apply one, import the theme file, wrap the editor in `CodeTheme`, and pass the theme map as `CodeThemeData.styles`. The minimal example uses `monokaiSublimeTheme` around a `TextField` driven by `CodeController`; the `CodeField` example uses the same wrapper and gets the gutter, folding, and basic autocompletion automatically.

| Step | What to do | Beginner example |
|---|---|---|
| 1 | Import a theme map | `import 'package:flutter_highlight/themes/monokai-sublime.dart';` |
| 2 | Wrap the editor | `CodeTheme(data: ..., child: ...)` |
| 3 | Convert the map | `CodeThemeData(styles: monokaiSublimeTheme)` |
| 4 | Add the editor | `CodeField(controller: controller)` or `TextField(controller: controller)` |

```dart
import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/monokai-sublime.dart';
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';

final controller = CodeController(
  text: 'void main() { print("hello"); }',
  language: java,
);

CodeTheme(
  data: CodeThemeData(styles: monokaiSublimeTheme),
  child: CodeField(controller: controller),
)
```

The same pattern appears in the minimal, `CodeField`, and performance examples, which use `monokaiSublimeTheme` and `vs2015Theme` respectively. This consistency means you can change the visual theme without changing the controller or editing behavior.

Sources: [01.minimal/main.dart](example/lib/01.minimal/main.dart#L1-L34), [02.code_field/main.dart](example/lib/02.code_field/main.dart#L1-L36), [04.performance/main.dart](example/lib/04.performance/main.dart#L90-L103)

## Switching themes at runtime
To switch themes while the app is running, keep the selected theme in state and rebuild `CodeTheme` with a new `CodeThemeData`. The change-language-and-theme example stores `_theme` in a `StatefulWidget`, presents a dropdown, and rebuilds with `CodeThemeData(styles: themes[_theme])`. It also reads the selected theme’s `root` background color for the surrounding scaffold, which is a useful way to keep the page background aligned with the editor theme.

```mermaid
flowchart LR
    A[User selects theme] --> B[setState updates _theme]
    B --> C[CodeTheme rebuilds]
    C --> D[CodeThemeData changes]
    D --> E[CodeField re-renders with new styles]
```

| Runtime theme task | Where it lives | What to remember |
|---|---|---|
| Store current theme | `String _theme` | Keep a stable default such as `monokai-sublime` |
| Trigger rebuild | `setState` | Assign the new key before rebuilding |
| Apply theme | `CodeTheme` | Use the selected map from your theme registry |
| Match page background | `themes[_theme]?['root']?.backgroundColor` | Optional, but visually consistent |

Sources: [home_screen.dart](example/lib/03.change_language_theme/home_screen.dart#L27-L47), [home_screen.dart](example/lib/03.change_language_theme/home_screen.dart#L94-L120), [home_screen.dart](example/lib/03.change_language_theme/home_screen.dart#L159-L164)

## Creating a custom theme
A custom theme is a map keyed by the highlight class names used by the grammar. The README points to the structure of a `flutter_highlight` theme file, and `CodeThemeData` accepts that map directly. If you prefer not to build the whole map, you can use the named constructor parameters for the most common scopes.

| Constructor style | Best for | Example |
|---|---|---|
| Full map | Copying or adapting an existing theme | `CodeThemeData(styles: myThemeMap)` |
| Named styles | Small local overrides | `CodeThemeData(keywordStyle: TextStyle(color: Colors.orange))` |
| Root style | Base editor colors | Include a `root` entry in the map |

```dart
final customTheme = {
  'root': const TextStyle(color: Colors.white, backgroundColor: Colors.black),
  'keyword': const TextStyle(color: Colors.cyan, fontWeight: FontWeight.bold),
  'comment': const TextStyle(color: Colors.grey),
  'string': const TextStyle(color: Colors.green),
};

CodeTheme(
  data: CodeThemeData(styles: customTheme),
  child: CodeField(controller: controller),
)
```

The `root` key has a special role in `CodeField`: it supplies the fallback background color and the base text color before `CodeField.textStyle` is merged. The `re_editor` path passes the same style map to its highlighting theme, so the class-name keys align without translation.

Sources: [README.md](README.md#L275-L303), [code_theme_data.dart](lib/src/code_theme/code_theme_data.dart#L7-L49), [code_field.dart](lib/src/code_field/code_field.dart#L822-L850), [re_highlight_theme.dart](lib/src/code_theme/re_highlight_theme.dart#L38-L56)

## Theme behavior across renderers
You do not need to write a different theme for each renderer. `CodeField` resolves `CodeTheme.of(context)` and passes the resulting `CodeThemeData` to the `re_editor` path, while the text-field path uses the same theme data when it builds highlighted spans. The span builder looks up `theme.styles[node.className]` and falls back to the ancestor style when a key is missing.

| Renderer path | How theme data is used | Beginner takeaway |
|---|---|---|
| `re_editor` default | Converted into `CodeHighlightTheme` | Use the same `CodeTheme` wrapper |
| `TextField` path | Applied while building `TextSpan` styles | Missing keys inherit the parent style |
| RTL fallback | Uses the text-field path | Theme still applies |

For the full renderer decision process, continue with [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield).

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L349-L354), [code_field.dart](lib/src/code_field/code_field.dart#L1012-L1037), [span_builder.dart](lib/src/code_field/span_builder.dart#L149-L170)

## Troubleshooting and style boundaries
If syntax colors do not appear, first confirm that a language is set on the controller and that the theme map contains the expected class-name keys. If the editor background or base text color looks wrong, check the `root` entry and remember that `CodeField.textStyle` can override theme-derived values. If line numbers, error icons, or folding handles need styling, use `GutterStyle` instead of the syntax theme.

| Symptom | Likely cause | Fix |
|---|---|---|
| No syntax colors | Missing language or missing style keys | Set `CodeController.language` and add the keys |
| Wrong editor background | Missing `root.backgroundColor` | Add a `root` style or set `CodeField.background` |
| Base font looks wrong | `textStyle` overrides theme-derived metrics | Adjust `CodeField.textStyle` |
| Gutter styling is wrong | Theme does not control gutter chrome | Use `GutterStyle` |

For gutter-specific settings, read [Configuring the Gutter & Line Numbers](8-configuring-the-gutter-and-line-numbers). For the broader editing feature set, return to [Overview](1-overview) or continue to [Syntax Highlighting & Language Support](3-syntax-highlighting-and-language-support).