This page takes you from an empty `pubspec.yaml` to a working, themed, syntax-highlighted code editor in one file, then shows the four rungs of the bundled example ladder so you can pick the level of capability you actually need. Everything here is verified against the source in this repository — no external assumptions. Scope is deliberately narrow: installation, the three objects every editor is built from, and the pitfalls that break a first run. Feature depth lives on the pages linked at the end.

## Prerequisites

The package is a pure Dart/Flutter widget with no platform channels and nothing in its dependency graph that reaches `dart:io`, which is why all six platforms are declared rather than merely tolerated. Your toolchain must meet the SDK constraints declared in the package manifest.

| Requirement | Constraint | Notes |
|---|---|---|
| Dart SDK | `>=3.11.0 <4.0.0` | Declared in the package environment block |
| Flutter | `>=3.41.0` | Same block |
| Platforms | Android, iOS, Linux, macOS, Windows, web | All six listed explicitly in `pubspec.yaml` |
| Package version | `7.6.1` | Current manifest version |

Sources: [pubspec.yaml](pubspec.yaml#L5-L30)

## Step 1 — Install

One command adds the package. The editor's own dependencies (`highlight`, `flutter_highlight`, `re_editor`) are transitive, so you do not add them yourself unless you also want to import language or theme constants directly — which the next steps do.

```sh
flutter pub add zuraffa_code_editor
```

Sources: [README.md](README.md#L16-L20), [pubspec.yaml](pubspec.yaml#L32-L48)

## Step 2 — Understand the three objects

Every editor built with this package is the same three objects wired together, and reading them as a unit is what makes the rest of the documentation legible. The **controller** owns the document text, the language mode, the analyzer and the editing modifiers. The **theme** is an `InheritedWidget` that publishes highlight styles down the tree. The **field** is the widget that draws the code and owns the gutter. The controller is the only mandatory argument; the theme is optional and falls back to a built-in default when absent.

```mermaid
flowchart TD
    A["highlight Mode<br/>language: java, python, dart"] --> C
    B["flutter_highlight ThemeMap<br/>monokaiSublimeTheme"] --> T
    C["CodeController<br/>text + language + analyzer + modifiers"] --> F
    T["CodeTheme<br/>CodeThemeData(styles:)"] --> F
    F["CodeField<br/>controller: required"] --> G["Gutter<br/>line numbers · errors · fold handles"]
    F --> R["Renderer<br/>reEditor (default) | textField"]
```

The `CodeController` extends `TextEditingController`, which is the reason it can be dropped into a plain Flutter `TextField` and still highlight — that is exactly what the minimal example does. `CodeField` is stricter: its `controller` parameter is typed `CodeController`, so a `TextEditingController` cannot be handed to it. `CodeTheme.of(context)` returns a nullable value, and the field resolves `CodeTheme.of(context) ?? CodeThemeData()`, so omitting the theme is legal and simply yields unstyled-but-functional text.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L66-L66), [code_field.dart](lib/src/code_field/code_field.dart#L189-L232), [code_theme.dart](lib/src/code_theme/code_theme.dart#L5-L13), [code_controller.dart](lib/src/code_field/code_controller.dart#L1634-L1634)

## Step 3 — Write the editor

This is the complete runnable file: a controller with initial text and a language, a theme wrapper, and a `CodeField` inside a scroll view. The snippet and theme come from `flutter_highlight` and `highlight`, both already in your transitive graph.

```dart
import 'package:flutter/material.dart';
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';
import 'package:flutter_highlight/themes/monokai-sublime.dart';
import 'package:highlight/languages/java.dart';

void main() {
  runApp(const CodeEditor());
}

final controller = CodeController(
  text: 'void main() {\n  print("hello");\n}\n',
  language: java,
);

class CodeEditor extends StatelessWidget {
  const CodeEditor({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: CodeTheme(
          data: CodeThemeData(styles: monokaiSublimeTheme),
          child: SingleChildScrollView(
            child: CodeField(controller: controller),
          ),
        ),
      ),
    );
  }
}
```

Three details in that file are load-bearing rather than stylistic. The `SingleChildScrollView` gives the field an unbounded-height parent, which is how both bundled examples mount it. The `CodeTheme` publishes `monokaiSublimeTheme` to every field below it. And `CodeField` is constructed with no `renderer` argument, so it takes `CodeFieldRenderer.reEditor`, the default that lays out only the visible lines.

Sources: [02.code_field/main.dart](example/lib/02.code_field/main.dart#L1-L36), [code_field.dart](lib/src/code_field/code_field.dart#L216-L216), [code_field_renderer.dart](lib/src/code_field/code_field_renderer.dart#L2-L15)

## What you get without configuring anything

The single `CodeField` above is not a bare text box. The constructor defaults switch on a substantial feature set, and knowing the defaults prevents the common mistake of hunting for a setting that is already active.

| Capability | Default state | Where it comes from |
|---|---|---|
| Line numbers, error icons, fold chevrons | All three shown | `GutterStyle` defaults, all `true` |
| Code folding | Enabled, chevron in gutter | Gutter fold handles |
| Autocompletion | Enabled | Wired inside `CodeField` |
| Auto-indent, close-block, tab, outdent, quote/brace insertion | All enabled | `CodeController.defaultCodeModifiers` |
| Bracket-mismatch analysis | Enabled, local | `DefaultLocalAnalyzer`, the default analyzer |
| Whole-document highlight parse | **Off** | `highlightEnabled` defaults to `false` |
| Text direction | Ambient `Directionality` | `CodeField.textDirection` is null by default |

The one entry that surprises people is the last-but-one: `highlightEnabled` is `false` because the re_editor renderer highlights the code itself, and running the controller's quadratic whole-document parse on top would cost a great deal for nothing. The modifier list is worth reading once, because it explains behaviour you would otherwise attribute to the platform keyboard: `IndentModifier`, `CloseBlockModifier`, `TabModifier`, `OutdentModifier`, plus insertion modifiers for backticks, braces, brackets, double quotes, parentheses and single quotes.

Sources: [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L109-L156), [code_controller.dart](lib/src/code_field/code_controller.dart#L372-L397), [README.md](README.md#L124-L127), [code_field.dart](lib/src/code_field/code_field.dart#L91-L102)

## Step 4 — Run the bundled examples instead of writing your own

The repository ships one example project with four entry points, each a `main.dart` you select as the Flutter target. The example project depends on the package by path, so it always exercises the working tree rather than the published version. Start at `01.minimal` and climb; each rung adds exactly one concept.

```mermaid
flowchart LR
    A["01.minimal<br/>CodeController + TextField"] --> B["02.code_field<br/>CodeField: gutter, folding, autocomplete"]
    B --> C["03.change_language_theme<br/>dynamic language, theme, analyzer, gutter toggles"]
    C --> D["04.performance<br/>web-only load harness"]
```

| Example | Adds | Key file |
|---|---|---|
| `01.minimal` | `CodeController` inside an ordinary `TextField`, `maxLines: null` | [main.dart](example/lib/01.minimal/main.dart#L1-L34) |
| `02.code_field` | `CodeField` instead of `TextField` — gutter, folding, basic autocompletion arrive together | [main.dart](example/lib/02.code_field/main.dart#L1-L36) |
| `03.change_language_theme` | Runtime language and theme switching, analyzer swapping, live gutter toggles | [home_screen.dart](example/lib/03.change_language_theme/home_screen.dart#L37-L120) |
| `04.performance` | Web-only timing harness comparing controllers and renderers | [main.dart](example/lib/04.performance/main.dart#L1-L56) |

Run any rung by naming its file as the target:

```sh
flutter run -t example/lib/02.code_field/main.dart
```

Two things the third example demonstrates are worth copying into your own app early. Language selection is a map from display name to a `highlight` `Mode`, and the map deliberately maps both `html` and `xml` onto the single `xml` mode because `highlight` defines no `html` mode of its own. Theme selection is a plain `const` map of theme name to a `Map<String, TextStyle>` — `const themes = { 'a11y-dark': a11yDarkTheme, … }` in `example/lib/common/themes.dart` — and the app imports it as `import '../common/themes.dart';`, then reads `themes[_theme]?['root']?.backgroundColor` to tint the surrounding `Scaffold` so the chrome matches the editor.

Sources: [example/README.md](example/README.md#L1-L34), [example/pubspec.yaml](example/pubspec.yaml#L10-L15), [constants.dart](example/lib/03.change_language_theme/constants.dart#L11-L27), [themes.dart](example/lib/common/themes.dart#L92-L183), [home_screen.dart](example/lib/03.change_language_theme/home_screen.dart#L43-L47)

## First-run pitfalls

Each row below is a failure mode that costs a beginner real time, with the resolution taken from the source rather than from guesswork.

| Symptom | Cause | Fix |
|---|---|---|
| `CodeField` cannot be given your controller | Its `controller` is typed `CodeController`, not `TextEditingController` | Construct a `CodeController`; use a plain `TextField` if you only need highlighting |
| Layout crash or zero-height field | The field was given a bounded height with no scroll parent | Wrap in `SingleChildScrollView`, or set `expands: true` |
| HTML file shows no highlighting | There is no `html` mode in `highlight` | Import `package:highlight/languages/xml.dart` and pass `xml` |
| Arabic or Hebrew snippet renders left-to-right | re_editor 0.10.0 hardcodes `TextDirection.ltr` | Leave it — the field auto-switches to the text field renderer when the resolved direction is RTL |
| No ` …` marker at the end of a folded block | The re_editor renderer cannot inject the marker without shifting offsets | Read the gutter chevron as the affordance, or select `CodeFieldRenderer.textField` |
| Line numbers drift out of alignment | `GutterStyle.textStyle` had `fontSize`, `fontFamily` or `height` set | Leave those three to `CodeField.textStyle`; they are forced from it to keep the gutter on the code's line grid |
| Want no gutter at all | Individual `show…` flags were set to `false` one by one | Pass `gutterStyle: GutterStyle.none` |

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L189-L228), [README.md](README.md#L143-L161), [README.md](README.md#L189-L204), [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L20-L41), [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L152-L156)

## Where to go next

You now have a running editor and a mental model of the three objects behind it. The natural progression from here follows the catalog: pick the capability you want to shape first, then read the architecture page that explains why it behaves as it does.

If you want to change how the code looks and parses, go to [Syntax Highlighting & Language Support](3-syntax-highlighting-and-language-support), then [Applying & Customizing Themes](7-applying-and-customizing-themes). If you want the gutter and folding to look right, read [Configuring the Gutter & Line Numbers](8-configuring-the-gutter-and-line-numbers) and then [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers). If you want the keyboard to behave like an IDE, [Keyboard Shortcuts & Code Modifiers](4-keyboard-shortcuts-and-code-modifiers) is the page. When something feels inexplicably slow or misaligned, the explanation is almost always in [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield) and [Span Building & Render Caching](11-span-building-and-render-caching). And if you are arriving from `flutter_code_editor`, [Migration Guides & Upstream Divergence](21-migration-guides-and-upstream-divergence) covers the import swap and the behavioural changes that came with it.