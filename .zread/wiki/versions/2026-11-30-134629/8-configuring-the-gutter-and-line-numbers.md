The gutter is the vertical strip to the left of your code that hosts line numbers, diagnostic error icons, and folding handles. In this editor it is not a single widget but a small family of collaborators governed by one configuration object, `GutterStyle`. This page explains how to turn each column on or off, restyle the numbers without breaking row alignment, customize diagnostic glyphs and popups, and understand the two rendering paths that draw the gutter under the hood. By the end you will be able to configure the gutter for any field width and font without triggering the classic "numbers drift off their lines" defect.

## The Gutter Is Three Columns Behind One Style Object
Everything the gutter shows is controlled by a single immutable `GutterStyle` instance passed to `CodeField` as `gutterStyle`. The style exposes three independent visibility flags — `showLineNumbers`, `showErrors`, and `showFoldingHandles` — plus a derived `showGutter` getter that is true when any column is visible. Geometry (width, margin, padding, background) and typography (text style, alignment) live on the same object, so a host configures the entire strip in one place rather than juggling separate widgets.

The three columns map to fixed internal widths: the issue (error) column and the folding column are each 16px, while the line-number column is flexible and absorbs the remaining requested width. When you hide a column, its fixed width is freed for the code area rather than handed to the numbers, which preserves the historical geometry of the strip.

| Flag | Default | Column width | Purpose |
|---|---|---|---|
| `showLineNumbers` | `true` | flexible (`width` minus fixed columns and margin) | Sequential line labels |
| `showErrors` | `true` | 16px fixed | Diagnostic issue icons with hover popups |
| `showFoldingHandles` | `true` | 16px fixed | Per-block fold/unfold chevrons |
| `showGutter` (getter) | derived | — | True if any column is shown |

Sources: [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L95-L156), [gutter.dart](lib/src/gutter/gutter.dart#L11-L16)

```mermaid
flowchart TD
    GS["GutterStyle<br/>(single config object)"]
    GS --> LN["showLineNumbers<br/>flexible column"]
    GS --> ER["showErrors<br/>16px fixed column"]
    GS --> FH["showFoldingHandles<br/>16px fixed column"]
    GS --> GEO["width · margin · padding · background"]
    GS --> TYP["textStyle · textAlign"]
    LN --> OUT["Gutter strip left of code"]
    ER --> OUT
    FH --> OUT
```

## Enabling, Disabling, and Composing Columns
You configure the gutter by constructing a `GutterStyle` and passing it to `CodeField`. Because the flags are independent, you compose exactly the strip you want; the bundled example wires each flag to a toggle button so you can watch columns appear and disappear live. To hide the gutter entirely, prefer the named constant `GutterStyle.none` over setting all three flags to `false` — the constant is the forward-compatible way to express "no gutter" as new columns are added in future versions.

The constructor is `const`, so a default `GutterStyle()` gives you all three columns with sensible geometry (width `80`, margin `10`, right-aligned numbers). Note that `CodeField` also accepts a deprecated `lineNumbers` boolean and `lineNumberStyle`; these are mapped onto `gutterStyle` internally, and supplying both the old and new parameters triggers an assertion. Migrate to `gutterStyle` for all new code.

```dart
CodeField(
  controller: _codeController,
  gutterStyle: GutterStyle(
    textStyle: const TextStyle(color: Colors.purple),
    showLineNumbers: _showNumbers,
    showErrors: _showErrors,
    showFoldingHandles: _showFoldingHandles,
  ),
)
```

Sources: [home_screen.dart](example/lib/03.change_language_theme/home_screen.dart#L107-L119), [code_field.dart](lib/src/code_field/code_field.dart#L205-L228)

## Restyling the Numbers Without Breaking Alignment
The line-number `textStyle` is the subtle part of gutter configuration. Three of its properties — `fontSize`, `fontFamily`, and `height` — are **ignored** and forcibly taken from `CodeField.textStyle`. This is deliberate: those three properties set the height of a line box, and the gutter's rows must sit exactly on the code's line grid. If the numbers used a different size, face, or line-height, each gutter row would fall back to the font's own metrics and the two grids would drift apart by that difference on every line — catastrophic once blocks are folded.

Everything else applies as given, so you can still restyle the numbers freely: `color`, `fontWeight`, `fontStyle`, `letterSpacing`, `wordSpacing`, `fontFeatures`, `background`, `decoration`, `foreground`, `shadows`, and more. When you omit `textStyle` entirely, the numbers inherit the code's style with the color at half opacity; a `color` you supply wins over that default because color is not a metric.

| Property | Source | Reason |
|---|---|---|
| `fontSize` | `CodeField.textStyle` | With `height`, sets the line box height |
| `fontFamily` | `CodeField.textStyle` | A different face has different metrics |
| `height` | `CodeField.textStyle` | The line-height multiplier itself |
| `color` | your `textStyle` (or 50% opacity) | Not a metric — safe to override |

The override is applied in `_buildGutter`, which copies the code's `fontFamily`, `fontSize`, and `height` onto whatever style you provide before the gutter is built.

Sources: [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L20-L41), [code_field.dart](lib/src/code_field/code_field.dart#L1041-L1059)

## Customizing Diagnostic Icons and Popups
The error column renders one glyph per analysis issue, and `GutterStyle` lets you override both the glyph and the popup without replacing the built-in widget. The fields `errorIcon`, `warningIcon`, and `infoIcon` override the glyph per `IssueType`; when a field is null the style falls back to `defaultIssueIcon` (`Icons.cancel`), so a style that sets none of them looks exactly as it always has. The `issueIcon(type)` helper resolves the correct glyph and never returns null, so callers never re-apply the fallback.

Only the glyph is overridable — the icon renders at a fixed size within the 16px column because its size is part of the row geometry, not the style. For deeper customization, `errorPopupBuilder` replaces the built-in `GutterErrorWidget` outright; it receives the issue plus the already-resolved popup text style and decoration, so a host that only wants to re-skin the popup can forward them to a `GutterErrorWidget` it constructs itself. A builder returning null is treated as if no builder were set, letting you replace only some issues' widgets.

| Field | Effect when set | Effect when null |
|---|---|---|
| `errorIcon` / `warningIcon` / `infoIcon` | Custom glyph for that `IssueType` | `defaultIssueIcon` (`Icons.cancel`) |
| `errorPopupTextStyle` | Popup text styling | Derived from theme `root` / code style |
| `errorPopupDecoration` | Popup container decoration | Derived from text style colors |
| `errorPopupBuilder` | Replaces built-in widget entirely | Default `GutterErrorWidget` |

The hover popup itself is an `OverlayEntry` inserted on mouse-enter, showing the issue message, an optional tappable URL, and an optional suggestion, with a delayed exit so the pointer can travel from icon to popup without dismissing it.

Sources: [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L6-L128), [gutter.dart](lib/src/gutter/gutter.dart#L216-L251), [error.dart](lib/src/gutter/error.dart#L59-L163)

## Two Rendering Paths: Widget Table vs. Leaf Render Object
The gutter is drawn by one of two implementations depending on the field's `renderer`. Understanding which one is active explains why the same `GutterStyle` behaves consistently across both. The default `CodeFieldRenderer.reEditor` path uses `CodeGutter`, a `LeafRenderObjectWidget` that paints only the paragraphs the editor has actually laid out (the ones on screen), so a document of any length costs the same to draw as a one-screen document. The alternative `TextField`-backed path uses `GutterWidget`, a `StatelessWidget` that builds a `Table` of visible rows and synchronizes its scroll through a shared `ScrollController`.

```mermaid
flowchart TD
    CF["CodeField.renderer"]
    CF -->|reEditor default| RE["CodeFieldRe"]
    RE --> CG["CodeGutter<br/>LeafRenderObjectWidget<br/>paints on-screen paragraphs"]
    CF -->|TextField| TW["GutterWidget<br/>StatelessWidget + Table<br/>scroll-synced"]
    CG --> GS["GutterStyle"]
    TW --> GS
```

Both paths resolve the number column width identically: `max(width − issueColumn − foldingColumn − margin, widestVisibleNumberWidth)`. The number column is the flexible one and never shrinks below what the widest visible number needs on a single line, which prevents a number from wrapping and doubling its row height (the root cause of the row-desync defect). Both also clamp the icon glyph size to the code line height so a short line box cannot let an icon set the row height and push every subsequent row off the grid.

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L216-L216), [code_gutter.dart](lib/src/gutter/code_gutter.dart#L14-L72), [gutter.dart](lib/src/gutter/gutter.dart#L18-L83), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L599-L608)

## Folding Handles and Wrapped-Line Alignment
Folding handles are rendered as `FoldToggle` widgets — a chevron rotated a quarter turn when open — placed in the fixed folding column at each foldable block's first line. Tapping calls `codeController.foldAt` or `unfoldAt` for that line. The gutter also renders toggles for blocks that are folded but no longer valid foldable blocks (for example, folded content that was edited), so a fold can always be reopened. The toggle color follows the number `textStyle` color for visual consistency.

When `CodeField.wrap` is true, a logical line can occupy several visual rows, so the gutter must be told each row's rendered height. `_buildGutter` passes `rowHeights` down, and `GutterWidget` pins each row to its code line's height via `_sized`. Without this, the gutter's scroll extent would stop matching the code's and the numbers would drift off their lines. The vertical padding the gutter carries is the shared `codeFieldVerticalPadding` constant (16px), kept equal to the editor's own content padding so the two scroll extents remain comparable.

Sources: [gutter.dart](lib/src/gutter/gutter.dart#L253-L311), [fold_toggle.dart](lib/src/gutter/fold_toggle.dart#L1-L37), [code_field.dart](lib/src/code_field/code_field.dart#L1073-L1078), [sizes.dart](lib/src/sizes.dart#L3-L10)

## Configuration Reference and Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Numbers drift off their lines | `fontSize`/`height`/`fontFamily` differ from code | Leave them unset; only override color/weight |
| A number wraps and doubles a row | Column narrower than widest number | Increase `width`; column auto-sizes to widest number |
| Gutter wider than a narrow field | Fixed `width` exceeds field width | The gutter yields width to the code area automatically |
| Icons push rows off grid | Glyph taller than line box | Glyph is clamped to line height — keep code `height` sane |
| Want no gutter at all | Setting all flags false | Use `GutterStyle.none` |

Sources: [gutter_style.dart](lib/src/line_numbers/gutter_style.dart#L20-L41), [gutter.dart](lib/src/gutter/gutter.dart#L70-L83), [code_field.dart](lib/src/code_field/code_field.dart#L977-L996)

## Where to Go Next
The gutter's diagnostic icons are fed by the analysis pipeline — see [Pluggable Code Analysis & Gutter Diagnostics](16-pluggable-code-analysis-and-gutter-diagnostics) for how issues reach the error column. Folding handles connect to the folding system covered in [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers) and [Fold State Preservation & Programmatic Folding](13-fold-state-preservation-and-programmatic-folding). For the surrounding visual system, continue to [Applying & Customizing Themes](7-applying-and-customizing-themes), and for how the gutter's rows are measured and cached during rendering, see [Span Building & Render Caching](11-span-building-and-render-caching).