`zuraffa_code_editor` operates a **dual-renderer architecture** centered on the public `CodeField` widget, supporting both a line-virtualized `re_editor` rendering engine (`CodeFieldRenderer.reEditor`) and a paragraph-based Flutter `TextField` rendering engine (`CodeFieldRenderer.textField`). Originally built entirely on Flutter's `TextField` and `EditableText`—which lays out the entire document as a single `RenderParagraph` on every keystroke in $O(n)$ time—the package underwent a core rendering migration to integrate `re_editor` (Reqable) while retaining a fully functional `TextField` path for compatibility with RTL text direction, wrap calibrations, and legacy widget tests. This page examines the architectural dispatch mechanism, component interaction, state synchronization bridge, and capability trade-offs between the two rendering backends for advanced platform and editor engineers.
Sources: [code_field_renderer.dart](lib/src/code_field/code_field_renderer.dart#L1-L15), [re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L7-L24), [spec.md](specs/009-re-editor-migration/spec.md#L92-L114)

## Architectural Dispatch & Renderer Selection

At the top of the rendering hierarchy, `CodeField` acts as a `StatefulWidget` facade that owns the shared `CodeController` and selects one of two internal rendering subtrees based on the `renderer` property (`CodeFieldRenderer`, defaulting to `CodeFieldRenderer.reEditor`) and the resolved ambient text direction. Because `re_editor` 0.10.0 hardcodes `TextDirection.ltr` in its internal paragraph builders and caret painters, `_CodeFieldState` computes an effective renderer flag (`_textFieldRenderer`) inside `_syncEffectiveRenderer()` during `initState`, `didChangeDependencies`, and `didUpdateWidget`: if the user explicitly requests `CodeFieldRenderer.textField` or if the resolved `textDirection` (`widget.textDirection ?? Directionality.maybeOf(context) ?? TextDirection.ltr`) is `TextDirection.rtl`, the state switches `_textFieldRenderer` to `true` and delegates rendering to Flutter's `TextField`.
Sources: [code_field.dart](lib/src/code_field/code_field.dart#L175-L228), [code_field.dart](lib/src/code_field/code_field.dart#L349-L355), [code_field.dart](lib/src/code_field/code_field.dart#L386-L456), [re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L110-L119)

The following diagram illustrates the architectural relationship between `CodeField`, renderer selection, and the two underlying rendering stacks:

```mermaid
graph TD
    Host[Host Widget / Example App] -->|CodeField| CF[CodeField / _CodeFieldState]
    CF -->|_syncEffectiveRenderer| Dir{Check Direction & Renderer}
    Dir -->|LTR & reEditor Default| CRE[CodeFieldRe]
    Dir -->|RTL or textField Explicit| CTF[TextField + Gutter + Overlays]

    CRE -->|Wraps & Overrides Actions| RE[re_editor CodeEditor]
    RE -->|Uses| REC[ReEditorCodeController]
    REC -->|Wraps| RLC[CodeLineEditingController]
    CRE -->|Indicator Builder| CG[CodeGutter]

    CTF -->|Uses| RE_Editable[RenderEditable]
    CTF -->|Linked Scroll Controllers| CG2[GutterWidget]
    CTF -->|Span Builder| SB[CodeController.buildTextSpan]

    CF -->|Owns & Synchronizes| CC[CodeController]
    REC <-->|Visible Text & Global Offsets| CC
    RE_Editable <-->|TextEditingValue| CC
```

The table below summarizes the configuration parameters and runtime behaviors that govern renderer selection and state initialization across `_CodeFieldState`:
Sources: [code_field.dart](lib/src/code_field/code_field.dart#L254-L360), [code_field.dart](lib/src/code_field/code_field.dart#L821-L855), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L36-L120)

| Parameter / Mechanism | `CodeFieldRenderer.reEditor` (Default) | `CodeFieldRenderer.textField` (Fallback) | Architectural Impact |
| :--- | :--- | :--- | :--- |
| **Selection Trigger** | Default value when LTR direction is active | Explicit parameter or `TextDirection.rtl` detected | Automatic fallback preserves RTL support without forking `re_editor` |
| **Widget Mounted** | `CodeFieldRe` wrapping `re_editor`'s `CodeEditor` | Flutter `TextField` wrapped in `FocusableActionDetector` | Both paths share the same `CodeController` instance |
| **Package Highlight (`highlightEnabled`)** | Forced `false` via `setHighlightEnabledSilently(false)` | Forced `true` via `setHighlightEnabledSilently(true)` | Avoids $O(n^2)$ `package:highlight` parse on large files in `reEditor` mode |
| **Gutter Integration** | `CodeEditor.indicatorBuilder` (`CodeGutter`) | Linked `ScrollController` (`GutterWidget`) | `reEditor` synchronizes gutter rows directly from laid-out visible chunks |
| **Autofocus Support** | Supported via `autofocus` property (`false` by default) | Ignored (`TextField` never self-focuses) | Prevents dangling mobile cursor blink timers in widget tests |

## Comparative Analysis of Rendering Backends

The primary motivation for maintaining two rendering backends is the fundamental difference in layout complexity between single-paragraph text layout and line-virtualized rendering, combined with `re_editor`'s lack of native RTL support in version 0.10.0. In the `textField` backend, `CodeField` constructs a standard Flutter `TextField` whose `RenderEditable` lays out the entire string whenever any character changes; furthermore, `CodeController.buildTextSpan` must parse the entire document via `package:highlight`, which exhibits quadratic $O(n^2)$ string concatenation behavior on unmatched stretches, taking nearly a minute to construct and edit a 50,000-line document before optimization. By contrast, the `reEditor` backend mounts `CodeFieldRe`, which renders only visible lines through `re_editor`'s `CodeEditor` in $O(1)$ viewport cost per frame and delegates syntax highlighting to `re_highlight` via `buildReHighlightTheme`, reducing 50,000-line document construction from 47,000 ms to 743 ms and single-character edits from 58,725 ms to 1,223 ms.
Sources: [re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L25-L53), [code_controller.dart](lib/src/code_field/code_controller.dart#L86-L128), [code_field.dart](lib/src/code_field/code_field.dart#L422-L450)

| Architectural Dimension | `reEditor` Renderer (`CodeFieldRe`) | `textField` Renderer (`TextField`) |
| :--- | :--- | :--- |
| **Layout & Paint Complexity** | Line-virtualized; lays out only visible lines in viewport | Whole-document single paragraph (`RenderParagraph`) laid out on every change |
| **Syntax Highlighting Engine** | `re_highlight` (via `ReHighlightModeConverter` and `CodeEditorStyle.codeTheme`) | `package:highlight` (via `CodeController.buildTextSpan`, gated by `highlightEnabled`) |
| **Text Direction (RTL)** | Hardcoded LTR in `re_editor` 0.10.0; delegates RTL to `textField` | Native Flutter `TextDirection` support via `TextField.textDirection` |
| **Controller Bridge** | `ReEditorCodeController` wrapping `CodeLineEditingController` | Direct `CodeController` (`extends TextEditingController`) binding |
| **Shortcut & Action Routing** | `CodeEditor.shortcutOverrideActions` + outer `Shortcuts`/`Actions` | `FocusableActionDetector` wrapping `TextField` |
| **Folded Block Indicator** | Gutter fold chevron (avoids shifting visible text offsets) | In-text ` …` ellipsis appended to kept line + gutter chevron |
| **Per-Line Backgrounds** | `cursorLineColor` only (`lineBackgroundBuilder` not ported) | `LineBackgroundLayer` synced via `_backgroundScroll` |
| **Caret Auto-Reveal on Write** | Native `re_editor` viewport tracking | Custom `_revealCaretOnScreen` microtask + post-frame hook |

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L568-L726), [code_field.dart](lib/src/code_field/code_field.dart#L928-L954), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L20-L35), [re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L62-L137)

## The `re_editor` Rendering Subsystem (`CodeFieldRe`)

When `_textFieldRenderer` is `false`, `CodeField.build` returns `_buildReEditor`, which instantiates `CodeFieldRe` and passes down the `CodeController`, resolved `CodeTheme`, `GutterStyle`, `TextStyle`, and input parameters. Inside `_CodeFieldReState.initState`, the package's quadratic `CodeController` highlighter is immediately disabled via `widget.controller.setHighlightEnabledSilently(false)`, and a `ReEditorCodeController` bridge is created from `widget.controller.code.text` unless an external `lineController` is injected. `ReEditorCodeController` uses composition to wrap `re_editor`'s factory-constructed `CodeLineEditingController`, translating between `re_editor`'s line-addressed `(index, offset)` coordinates (`CodeLineSelection`) and the global character offsets (`TextSelection`) expected by `CodeController` using `LinePositionMapper`.
Sources: [code_field.dart](lib/src/code_field/code_field.dart#L1007-L1039), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L26-L61), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L220-L242), [re_editor_controller.dart](lib/src/code_field/re_editor_controller.dart#L6-L51)

### Bidirectional State Synchronization & Fold Preservation

To preserve full-document integrity across folded blocks, `CodeFieldRe` maintains a **visible-text bridge** guarded by a reentrancy flag (`_syncing`) and a frame-phase check (`_isBuilding`). When `CodeController` notifies of a change (such as a fold toggle or programmatic edit), `_onControllerChanged` invokes `_pushVisibleText()`, which reads `widget.controller.text` (the document with hidden/folded line ranges removed), updates `_line.text` if changed, and maps `widget.controller.selection` into `CodeLineSelection` via `_pushSelection`. Conversely, when a user types or edits inside `re_editor`, `_onLineChanged` fires (deferring to `addPostFrameCallback` if invoked mid-build), maps `re_editor`'s line/column cursor back to global offsets on the visible text, and writes a new `TextEditingValue` to `widget.controller.value` so `CodeController`'s diff engine splices the edit into the full source while keeping folded lines intact.
Sources: [code_field_re.dart](lib/src/code_field/code_field_re.dart#L207-L242), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L315-L320), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L377-L469)

### Shortcut Overrides & Search Integration

Because `re_editor` installs its own `Shortcuts` widget closer to the focus node than the outer package shortcuts, `CodeFieldRe` supplies `shortcutOverrideActions` directly to `CodeEditor` (`build`, lines 588–622). This map intercepts `re_editor`'s internal intents—`CodeShortcutIndentIntent`, `CodeShortcutOutdentIntent`, `CodeShortcutNewLineIntent`, `CodeShortcutUndoIntent`, `CodeShortcutRedoIntent`, `CodeShortcutCommentIntent`, `CodeShortcutFindIntent`, `CodeShortcutCopyIntent`, and `CodeShortcutCutIntent`—and routes them through `_ControllerAction` to `CodeController`'s history, comment, and clipboard methods so hidden lines are preserved during copy/cut and undo/redo. Similarly, `_updateFindMatches` queries `widget.controller.searchController` on the visible text, converts match offsets into `CodeLineSelection` objects via `LinePositionMapper`, and feeds them into `CodeFindController` so `re_editor` paints highlights that stay in exact lockstep with the package's search panel.
Sources: [code_field_re.dart](lib/src/code_field/code_field_re.dart#L151-L193), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L327-L375), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L588-L657)

## The `TextField` Rendering Subsystem & Fallback Mechanics

When `_textFieldRenderer` is `true`—either because `renderer: CodeFieldRenderer.textField` was specified or because the field is rendering in `TextDirection.rtl`—`_CodeFieldState` first enables the package's native highlighter via `widget.controller.setHighlightEnabledSilently(true)` and attaches `_onPopupStateChanged` to `widget.controller.popupController`. The build method then assembles a `Row` containing `GutterWidget` (constrained to `constraints.maxWidth` to prevent narrow-field overflow) and an `Expanded` `TextField` wrapped in `FocusableActionDetector`. Vertical scrolling across the gutter, text editor, and per-line background layer is synchronized through `LinkedScrollControllerGroup` (`_numberScroll`, `_codeScroll`, `_backgroundScroll`), while horizontal scrolling and soft-wrap gutter height calibration are handled by `_wrapInScrollView` and `_wrappedRowHeights`.
Sources: [code_field.dart](lib/src/code_field/code_field.dart#L404-L450), [code_field.dart](lib/src/code_field/code_field.dart#L856-L1005), [code_field.dart](lib/src/code_field/code_field.dart#L1081-L1163)

```mermaid
sequenceDiagram
    participant Host as Host Application
    participant CF as CodeField (_CodeFieldState)
    participant CRE as CodeFieldRe (_CodeFieldReState)
    participant REC as ReEditorCodeController
    participant CC as CodeController

    Note over CF, CRE: Path A: LTR (Default reEditor Renderer)
    CF->>CRE: build _buildReEditor()
    CRE->>CC: setHighlightEnabledSilently(false)
    CRE->>REC: create from CC.code.text
    CRE->>CC: _pushVisibleText() (folded text + selection)
    User->>CRE: Type / Edit in CodeEditor
    CRE->>REC: _onLineChanged() reads visible text
    REC->>CC: update value (TextEditingValue)
    CC-->>CRE: notifyListeners() -> _pushVisibleText()

    Note over CF, CC: Path B: RTL or Explicit (textField Renderer)
    CF->>CC: setHighlightEnabledSilently(true)
    CF->>CC: buildTextSpan() -> TextField
    User->>CC: Type in TextField
    CC-->>CF: _onTextChanged() & _revealCaretOnScreen()
```

## Intentional Divergences & Platform Constraints

Maintaining a dual-renderer architecture requires explicit handling of four platform and architectural divergences documented in the migration plan. First, because `re_editor` 0.10.0 hardcodes `TextDirection.ltr` across its paragraph, field, and indicator render objects, RTL text automatically falls back to the `textField` renderer. Second, `re_editor` selects between mobile and desktop builds based on its internal `kIsAndroid` check; on Android and iOS, `re_editor` handles the Enter key inside its own focus node before `shortcutOverrideActions` can intercept it, whereas Tab, Undo/Redo, Comment, and Find shortcuts are properly overridden on all platforms. Third, injecting a trailing ` …` fold marker into the visible string in `reEditor` mode would shift character offsets during bridge synchronization, so the gutter chevron serves as the fold indicator instead. Fourth, tests that rely on `TextField`'s exact keyboard navigation and caret semantics default to `CodeFieldRenderer.textField` in `createApp`, while `re_editor` interactions are verified through dedicated `code_field_re_*` test suites.
Sources: [re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L110-L159), [test/src/common/create_app.dart](test/src/common/create_app.dart#L60-L95), [code_field_renderer_switch_test.dart](test/src/code_field/code_field_renderer_switch_test.dart#L7-L64)

## Further Reading

To continue exploring the architecture and internals of `zuraffa_code_editor`, proceed to:
- [Document State & Offset Mapping](10-document-state-and-offset-mapping) — Explore how `CodeController`, `Code`, and `LinePositionMapper` maintain global offsets across visible and hidden lines.
- [Span Building & Render Caching](11-span-building-and-render-caching) — Examine `_SpanCacheKey` and `CodeController.buildTextSpan` in the `TextField` rendering path.
- [Web Compatibility & JS Workarounds](19-web-compatibility-and-js-workarounds) — Review browser-specific patches for spellcheck and CanvasKit IME handling across rendering backends.
- [Migration Guides & Upstream Divergence](21-migration-guides-and-upstream-divergence) — Review the full migration history and breaking changes from upstream `akvelon/flutter-code-editor`.