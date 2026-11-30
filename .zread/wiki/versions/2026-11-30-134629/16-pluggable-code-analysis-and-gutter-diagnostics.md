The editor treats diagnostics as a **pluggable service** rather than a hard-wired feature: any object that can turn a `Code` document into a list of `Issue`s becomes a source of gutter markers, and the gutter renders those issues through a fully overridable visual pipeline. This page documents that pipeline end to end — the analyzer contract, the built-in analyzers, the data model that flows between them, the debounced/race-safe wiring inside `CodeController`, and the two distinct gutter renderers that paint diagnostics. By the end you will be able to plug in your own analyzer and restyle or replace the diagnostic widgets without touching the package internals.

Sources: [abstract.dart](lib/src/analyzer/abstract.dart#L11-L18), [zuraffa_code_editor.dart](lib/zuraffa_code_editor.dart#L1-L6)

## The Analyzer Contract

Everything begins with a single abstract service. `AbstractAnalyzer` declares one meaningful method — `analyze(Code)` — that returns a `Future<AnalysisResult>`, plus a no-op `dispose()` that subclasses override only when they hold resources such as HTTP clients. Because the contract is one async method, an analyzer can be entirely local and synchronous, or it can perform a network round-trip; the controller does not care which. This is the seam that makes analysis "pluggable": the controller depends on the abstraction, never on a concrete analyzer.

```mermaid
classDiagram
    class AbstractAnalyzer {
        <<abstract>>
        +analyze(Code) Future~AnalysisResult~
        +dispose()
    }
    class DefaultLocalAnalyzer {
        +analyze(Code) Future~AnalysisResult~
    }
    class DartPadAnalyzer {
        -_url String
        +analyze(Code) Future~AnalysisResult~
    }
    class AnalysisResult {
        +List~Issue~ issues
    }
    class Issue {
        +int line
        +String message
        +IssueType type
        +String? suggestion
        +String? url
    }
    AbstractAnalyzer <|-- DefaultLocalAnalyzer
    AbstractAnalyzer <|-- DartPadAnalyzer
    AbstractAnalyzer ..> AnalysisResult : produces
    AnalysisResult o-- Issue
```

The base class is `const`-constructible and its `dispose()` is intentionally a no-op, a fact the test suite pins directly so that an analyzer holding no resources can inherit it safely. Sources: [abstract.dart](lib/src/analyzer/abstract.dart#L1-L18), [abstract_analyzer_test.dart](test/src/analyzer/abstract_analyzer_test.dart#L5-L20)

## Built-in Analyzers

The package ships two concrete analyzers that bracket the design space. `DefaultLocalAnalyzer` derives issues purely from the document's own structure — it maps `code.invalidBlocks` (blocks that failed to fold because a pairing character is missing) to their pre-built `Issue`, so an unbalanced bracket surfaces as an error without any external dependency. `DartPadAnalyzer` is the opposite extreme: it POSTs the source to the DartPad analysis API and decodes the JSON response into issues, demonstrating how a remote service plugs into the same contract.

| Analyzer | Source of issues | Async? | External dependency | Typical use |
|---|---|---|---|---|
| `DefaultLocalAnalyzer` | `Code.invalidBlocks` | No (async wrapper) | None | Default; structural/fold errors |
| `DartPadAnalyzer` | DartPad `/analyze` HTTP API | Yes (network) | `http` package + network | Real Dart diagnostics |

`DefaultLocalAnalyzer` is the default the controller installs, and it is also what `setLanguage` reverts to when the language changes. Sources: [default_analyzer.dart](lib/src/analyzer/default_analyzer.dart#L6-L16), [dartpad_analyzer.dart](lib/src/analyzer/dartpad_analyzer.dart#L13-L65), [code_controller.dart](lib/src/code_field/code_controller.dart#L83-L83)

## The Data Model

The pipeline has a deliberately small vocabulary. `IssueType` is a three-value enum (`error`, `warning`, `info`). `Issue` is an immutable value object carrying a **0-based** `line`, a human-readable `message`, a `type`, and two optional fields — `suggestion` (a correction shown in the popup) and `url` (a tappable reference). `AnalysisResult` is a thin wrapper around `List<Issue>`. A free `issueLineComparator` is provided for callers that need issues ordered by line.

| Field | Type | Meaning | Consumed by |
|---|---|---|---|
| `line` | `int` (0-based) | Document line the issue sits on | Gutter row placement |
| `message` | `String` | Primary diagnostic text | Error popup |
| `type` | `IssueType` | Severity category | Icon resolution |
| `suggestion` | `String?` | Suggested correction | Error popup (divider row) |
| `url` | `String?` | Reference link | Error popup (tappable) |

Because `line` is 0-based and shares the coordinate space of the document, the gutter can place an issue on a row without any offset translation. Sources: [issue_type.dart](lib/src/analyzer/models/issue_type.dart#L1-L1), [issue.dart](lib/src/analyzer/models/issue.dart#L5-L23), [analysis_result.dart](lib/src/analyzer/models/analysis_result.dart#L3-L7)

## Wiring: Debounce, Race Handling & Lifecycle

The controller is where analysis becomes reactive. Assigning `analyzer` immediately kicks off `analyzeCode()`, while every document edit schedules analysis through `_scheduleAnalysis`, which **debounces** the call by 500 ms and short-circuits when the text is unchanged since the last analysis. The core `analyzeCode()` method captures the `Code` snapshot it sends out, awaits the analyzer, and then **discards the result if the text changed mid-flight** — a guard against the request race condition where a slow analyzer returns a result for stale text. Only a fresh, non-disposed result is committed to `analysisResult`, followed by `notifyListeners()`, which is what ultimately repaints the gutter.

```mermaid
flowchart TD
    A[Edit document / set analyzer] --> B{_lastAnalyzedText == text?}
    B -- yes --> Z[Skip: nothing changed]
    B -- no --> C[Start 500ms debounce timer]
    C --> D[analyzeCode: capture Code snapshot]
    D --> E[await analyzer.analyze snapshot]
    E --> F{text changed while awaiting?}
    F -- yes --> G[Discard result: stale]
    F -- no --> H{controller disposed?}
    H -- yes --> G
    H -- no --> I[commit analysisResult + notifyListeners]
    I --> J[Gutter repaints diagnostics]
```

The constructor wires `_scheduleAnalysis` as a listener and runs one initial `analyzeCode()`, so the gutter is populated on first frame. `setLanguage` routes through the `analyzer` setter, meaning a language change also re-triggers analysis with the analyzer chosen for that language. Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L129-L146), [code_controller.dart](lib/src/code_field/code_controller.dart#L408-L436), [code_controller.dart](lib/src/code_field/code_controller.dart#L452-L501)

## Writing a Custom Analyzer

Implementing a new analyzer means extending `AbstractAnalyzer` and returning an `AnalysisResult`. The example app demonstrates both patterns side by side: a locally-constructed analyzer and the remote `DartPadAnalyzer`, swapped at runtime through a dropdown that assigns `controller.analyzer`. The `dispose()` hook is where a network analyzer releases its resources — the example iterates its analyzers and disposes each when the screen tears down.

```dart
// A minimal custom analyzer: flag every line that contains "TODO".
class TodoAnalyzer extends AbstractAnalyzer {
  const TodoAnalyzer();

  @override
  Future<AnalysisResult> analyze(Code code) async {
    final issues = <Issue>[];
    for (var i = 0; i < code.lines.length; i++) {
      if (code.lines[i].text.contains('TODO')) {
        issues.add(Issue(
          line: i,
          message: 'Unresolved TODO',
          type: IssueType.warning,
        ));
      }
    }
    return AnalysisResult(issues: issues);
  }
}

// Plug it in:
final controller = CodeController(text: source, analyzer: const TodoAnalyzer());
```

The JSON-decoding helper in the example (`issueFromJson` / `mapIssueType`) shows the other common task — mapping an external severity string to the `IssueType` enum, defaulting unknown kinds to `warning`. Sources: [home_screen.dart](example/lib/03.change_language_theme/home_screen.dart#L12-L18), [home_screen.dart](example/lib/03.change_language_theme/home_screen.dart#L152-L157), [json_converter.dart](example/lib/03.change_language_theme/analyzer_implementation/json_converter.dart#L6-L28)

## Gutter Diagnostics Rendering

Diagnostics reach the screen through one of **two gutter implementations**, selected by the `CodeFieldRenderer`. The `textField` renderer builds a `GutterWidget` — a `Table` of rows whose issue column is filled by `_fillIssues`, iterating `analysisResult.issues` and placing a `GutterErrorWidget` on the matching row. The `re_editor` renderer instead uses `CodeGutter`, a `LeafRenderObjectWidget` that paints issues directly onto the canvas in `paint()`, resolving them per line via `_issuesByLine()` and drawing glyphs with `_paintIcon`. Both read the same `codeController.analysisResult`, so the analyzer choice is renderer-agnostic.

```mermaid
flowchart LR
    AR[CodeController.analysisResult] --> GW[GutterWidget - Table rows]
    AR --> CG[CodeGutter - canvas paint]
    GW --> FI[_fillIssues per issue]
    CG --> IBL[_issuesByLine map]
    FI --> GEW[GutterErrorWidget in issue column]
    IBL --> PI[_paintIcon glyph]
    GW --> R1[textField renderer]
    CG --> R2[re_editor renderer]
```

In both paths the issue is placed by translating its 0-based `line` through the controller's hidden-line ranges, so a folded document still marks the correct visible row. Sources: [code_field.dart](lib/src/code_field/code_field.dart#L1041-L1079), [gutter.dart](lib/src/gutter/gutter.dart#L216-L251), [code_gutter.dart](lib/src/gutter/code_gutter.dart#L327-L444), [code_gutter.dart](lib/src/gutter/code_gutter.dart#L522-L529), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L599-L608)

## Customizing Diagnostics Appearance

`GutterStyle` is the single control surface for how diagnostics look, and every field is additive and opt-in — a style that sets nothing renders exactly as the package always has. Icons are resolved **per issue type** through `issueIcon(IssueType)`, which returns the matching field or falls back to `defaultIssueIcon`. The popup container can be re-skinned with `errorPopupDecoration`, and the entire diagnostic widget can be replaced with `errorPopupBuilder`.

| `GutterStyle` field | Purpose | Default behavior |
|---|---|---|
| `errorIcon` / `warningIcon` / `infoIcon` | Glyph per `IssueType` | `defaultIssueIcon` (`Icons.cancel`) |
| `errorPopupDecoration` | Popup container `BoxDecoration` | Derived from popup text style |
| `errorPopupTextStyle` | Popup text style | Theme `root` or code style |
| `errorPopupBuilder` | Replace the whole diagnostic widget | `GutterErrorWidget` |
| `showErrors` | Toggle the issue column | `true` |

`errorPopupBuilder` receives the **already-resolved** triple — the `Issue`, the resolved popup `TextStyle`, and the resolved `BoxDecoration?` — so a host can forward them straight into a `GutterErrorWidget` it constructs, or ignore them for a fully custom widget. Returning `null` from the builder is treated as "no builder", falling back to the default widget for that issue, which lets a host replace only some issues. The builder is invoked once per issue. Sources: [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L46-L128), [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L130-L188), [gutter.dart](lib/src/gutter/gutter.dart#L229-L247), [gutter_error_widget_builder_test.dart](test/src/gutter/gutter_error_widget_builder_test.dart#L98-L173)

## The Error Popup

When no builder overrides it, `GutterErrorWidget` renders the issue. It is a stateful widget that shows the glyph by default and, on mouse-enter, inserts an `OverlayEntry` popup positioned to the right of the icon. The popup composes three optional parts from the `Issue`: the `message`, a tappable `url` row (launched via `url_launcher` and wrapped in a `ClickableWidget`), and — separated by a `Divider` — the `suggestion`. Exit handling is delayed 50 ms so the pointer can travel from the icon into the popup without dismissing it, and `dispose()` removes any lingering overlay entry. Sources: [error.dart](lib/src/gutter/error.dart#L17-L90), [error.dart](lib/src/gutter/error.dart#L92-L163), [clickable.dart](lib/src/gutter/clickable.dart#L4-L19)

## Where Diagnostics Originate Beyond Analyzers

Not every gutter error comes from an analyzer. `InvalidFoldableBlock` synthesizes an `Issue` of type `error` at construction time for any block missing its opposite pair character, and `DefaultLocalAnalyzer` surfaces exactly these. This means the diagnostic pipeline is fed by two upstream sources — pluggable analyzers and the folding parser's own structural validation — that converge on the same `Issue` model and the same gutter rendering. Sources: [invalid_foldable_block.dart](lib/src/folding/invalid_foldable_block.dart#L10-L29), [default_analyzer.dart](lib/src/analyzer/default_analyzer.dart#L10-L15)

## Next Steps

To understand how the gutter's diagnostic column shares its row geometry with line numbers and folding handles, continue to [Configuring the Gutter & Line Numbers](8-configuring-the-gutter-and-line-numbers). For the rendering-cost model behind the `CodeGutter` leaf render object, see [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield) and [Span Building & Render Caching](11-span-building-and-render-caching). The structural errors that `DefaultLocalAnalyzer` reports are produced by the folding subsystem documented in [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers).