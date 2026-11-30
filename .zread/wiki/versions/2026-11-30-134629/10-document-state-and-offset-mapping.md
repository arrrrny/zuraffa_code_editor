A code editor that folds blocks, hides service comments and presents named sections is really maintaining **two documents at once**: the *full text* the user's file contains, and the *visible text* the editor renders. Every caret offset, search match, gutter row and edit the platform reports lives in one of those two spaces, and none of them agree once anything is hidden. This page documents the data structures that hold the document state and the arithmetic that translates between the two coordinate systems — `Code` as an immutable snapshot, `CodeLines` as the offset↔line index, `HiddenRanges` as the offset↔offset map, and `HiddenLineRanges` as the line↔line map — plus the controller pipeline that keeps them coherent across an edit.

## Two Coordinate Spaces and the Objects That Bridge Them

The package's public surface speaks Flutter's language: a `TextEditingController` whose `value.text` is a single string addressed by a single integer offset. Internally, `CodeController` holds a `Code` object, and `Code` holds both strings — `text` and `visibleText` — along with the machinery to move between them. `Code` is built once per document change by a factory that parses comments, sections and foldable blocks out of the raw text, then derives every hidden range and the two cut artifacts (`visibleText`, `visibleHighlighted`) from them; the private constructor is `const`, so a `Code` instance is a fully immutable snapshot and all subsequent folding produces new instances rather than mutations.

Sources: [code.dart](lib/src/code/code.dart#L33-L47), [code.dart](lib/src/code/code.dart#L49-L169), [code.dart](lib/src/code/code.dart#L171-L200)

```mermaid
graph LR
  subgraph "Full-text space"
    T["Code.text<br/>full document"]
    L["Code.lines<br/>CodeLines"]
    HR["Code.hiddenRanges<br/>HiddenRanges"]
    HLR["Code.hiddenLineRanges<br/>HiddenLineRanges"]
  end
  subgraph "Visible-text space"
    VT["Code.visibleText<br/>what the field renders"]
    SEL["TextEditingValue.selection<br/>caret / search matches"]
  end
  T -->|"cutString"| VT
  HR -->|"cutPosition / cutSelection"| SEL
  SEL -->|"recoverPosition / recoverSelection"| T
  T --> L
  L -->|"characterIndexToLineIndex"| HLR
  HLR -->|"cutLineIndexIfVisible / recoverLineIndex"| GUT["gutter rows<br/>line backgrounds"]
```

The four mapping concerns are deliberately separated by *what kind of thing* is being translated, because each has a different cost profile and a different consumer:

| Concern | Type | Full → visible | Visible → full | Primary consumers |
|---|---|---|---|---|
| Character offsets | `HiddenRanges` | `cutPosition`, `cutSelection` | `recoverPosition`, `recoverSelection` | controller edits, search, indent |
| Line indices | `HiddenLineRanges` | `cutLineIndexIfVisible` | `recoverLineIndex` | gutter, line backgrounds, fold markers |
| Offset → line | `CodeLines` | `characterIndexToLineIndex` | — (line start offsets) | edit-result line ranges, read-only checks |
| Offset ↔ (line, column) | `LinePositionMapper` | `resolve` | `toOffset` | re_editor renderer bridge |

Sources: [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L177-L352), [hidden_line_ranges.dart](lib/src/hidden_ranges/hidden_line_ranges.dart#L12-L73), [code_lines.dart](lib/src/code/code_lines.dart#L24-L73), [line_position_mapper.dart](lib/src/code_field/line_position_mapper.dart#L9-L67)

## Line Construction: Where Offsets Are Born

Every offset in the system is anchored by `CodeLinesBuilder.textToCodeLines`, which splits the text on `\n` and re-appends the separator to every line except the last, then walks the result accumulating a running `charIndex`. The consequence is a hard invariant worth internalizing: **every `CodeLine.textRange` includes its trailing newline**, so `lines[i].textRange.end == lines[i+1].textRange.start`, and the final line's `end` equals `text.length`. The same pass computes each line's `indent` (leading spaces, tabs and newlines) and resolves read-only state, including the special case where a trailing empty line inherits the previous line's read-only flag so a POSIX-terminated document can still end read-only.

Sources: [code_lines_builder.dart](lib/src/code/code_lines_builder.dart#L7-L44), [code_lines_builder.dart](lib/src/code/code_lines_builder.dart#L46-L61), [code_line.dart](lib/src/code/code_line.dart#L21-L29), [code_line.dart](lib/src/code/code_line.dart#L65-L76)

Because ranges are contiguous and newline-inclusive, `CodeLine` needs no stored start offset beyond `textRange`, and the whole line index can be recovered from an offset by search rather than by a scan. `CodeLines.characterIndexToLineIndex` performs an **interpolation search** over the line ranges — it guesses a line proportional to where the offset falls between the first and last line's characters, then narrows — giving expected logarithmic lookup on typical source text, with the degenerate single-line case short-circuited to avoid division by zero. The `end`-boundary rule is subtle and load-bearing: an offset equal to a line's `end` belongs to the *next* line when that line ends in `\n`, which is what places a caret at a line break on the following row, and offsets outside `[0, text.length]` throw `RangeError` — a fact callers such as the line-background layer must guard themselves.

Sources: [code_lines.dart](lib/src/code/code_lines.dart#L30-L73), [line_background.dart](lib/src/code_field/line_background.dart#L74-L95)

## HiddenRanges: The Offset Translation Layer

`HiddenRanges` is a sorted, merged, non-adjacent list of `HiddenRange`s plus one prefix-sum array, `hiddenCharactersBeforeRanges`, of length `ranges.length + 1`. That array is the entire translation engine: the number of hidden characters strictly before the visible position that collapses a given range is a single indexed read, so both directions of the offset map run in expected logarithmic time via interpolation search over range boundaries rather than in time proportional to the number of hidden characters. The constructor asserts the sortedness invariant, and documents why adjacency is forbidden: two touching ranges would collapse onto the same visible position and make the affinity choice in `recoverPosition` ambiguous.

Sources: [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L11-L69), [hidden_range.dart](lib/src/hidden_ranges/hidden_range.dart#L5-L26), [text_range.dart](lib/src/code/text_range.dart#L11-L32)

The two directions are not symmetric, and the asymmetry is the design's core decision. `cutPosition` is a function: a hidden offset maps to the last visible position before it, so a selection endpoint inside a folded block is pulled back to the fold boundary. `recoverPosition` is a *relation* — many full-text positions collapse to one visible position — so it takes a `TextAffinity` argument that decides whether hidden ranges collapsed at that position are placed before the cursor (`downstream`, returning `range.start`) or after it (`upstream`, returning `range.end`). "After" effectively ignores the hidden content; "before" makes the caret land inside it.

Sources: [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L181-L237), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L245-L314)

| Operation | Direction | Hidden position at ambiguity | Effect |
|---|---|---|---|
| `cutPosition(pos)` | full → visible | last visible before it | caret/selection pulled to fold edge |
| `recoverPosition(pos, downstream)` | visible → full | `range.start` | hidden content treated as *after* the caret |
| `recoverPosition(pos, upstream)` | visible → full | `range.end` | hidden content treated as *before* the caret |
| `cutSelection` / `recoverSelection` | both | collapsed → collapsed | per-endpoint mapping, direction preserved |

Sources: [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L316-L352)

String and highlight cutting reuse the same prefix-sum machinery. `cutString` walks only the ranges that can overlap the requested window — the `_getFirstRangeIndexThatCanOverlapWith` skip means a substring query never iterates ranges that end before its start — and `cutHighlighted` applies `cutString` recursively over the highlighter's node tree while threading a `fullChar` cursor through it, short-circuiting entirely when nothing is hidden so an editor with no folds pays nothing per keystroke.

Sources: [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L74-L124), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L126-L175)

## Provenance-Keyed Composition of Hidden Ranges

Hidden ranges arrive from independent producers — service comments keyed by their character offset, folded blocks keyed by the `FoldableBlock` object, named-section visibility keyed by the strings `'beginning'` and `'ending'`. `HiddenRangesBuilder` keeps them in a two-level `Map<Type, Map<Object, HiddenRange>>` so an entire origin can be dropped in one call, then merges everything on demand through `_merge`, which sorts by `(start, end)` and coalesces overlapping *or touching* ranges. That merge is what enforces the non-adjacency invariant the translation algorithms rely on, and `Code` passes the builder's output straight into the `HiddenRanges` assertion.

Sources: [code.dart](lib/src/code/code.dart#L124-L150), [code.dart](lib/src/code/code.dart#L228-L337), [hidden_ranges_builder.dart](lib/src/hidden_ranges/hidden_ranges_builder.dart#L24-L65), [hidden_ranges_builder.dart](lib/src/hidden_ranges/hidden_ranges_builder.dart#L67-L108)

Folding is expressed as a builder operation rather than as a mutation of the range list: `Code.foldedBlock` converts the block to a `HiddenRange`, calls `copyWithRange(block, range)`, and hands the new builder to `_copyWithFolding`, which recomputes `hiddenRanges`, rebuilds `HiddenLineRanges`, and re-cuts the visible text and highlight. One guard makes the common case free: `visibleUnchanged` compares the new `HiddenRanges` to the old by value, and when folding hid nothing new the previous `visibleText` and `visibleHighlighted` are reused verbatim, avoiding a second full highlight-tree walk per keystroke.

Sources: [code.dart](lib/src/code/code.dart#L601-L630), [code.dart](lib/src/code/code.dart#L769-L806), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L367-L375)

The fold's own range geometry is the most intricate offset arithmetic in the codebase. `foldableBlockToHiddenRange` keeps line `firstLine` visible by starting the range at the newline *before* line `firstLine + 1`, and chooses the end based on the last line's shape: a closing line (`)`, `]`, `}`) ends the range at its *start* so the closer survives on screen, while a content line is hidden through its end so it is not glued onto the line above. Two refinements handle blocks that share a line with their neighbour: when another foldable block starts on this block's last line, the closer is given a row of its own, with a distinct equality branch for the two-line touching case where no preceding row exists.

Sources: [code.dart](lib/src/code/code.dart#L639-L739), [code_line.dart](lib/src/code/code_line.dart#L43-L52)

## From a Visible Edit to a Full-Text Edit

The hardest mapping problem is the inverse of `cutString`: given a diff in the visible text, recover which region of the full text was replaced. `Code.getEditResult` solves it in stages. It first clamps both selections, because an IME can report offsets outside the text it applies to while a composition is being replaced. It then diffs via `TextEditingValue.getChangedRange`, falling back to a plain string diff attributed `upstream` when the value-level diff cannot classify the edit as a common user edit. The visible range is lifted through `recoverPosition` at both ends, and the full replacement is reassembled as `textBefore + inserted + textAfter`.

Sources: [code.dart](lib/src/code/code.dart#L428-L545), [code.dart](lib/src/code/code.dart#L808-L826), [text_editing_value.dart](lib/src/code_field/text_editing_value.dart#L239-L306), [string.dart](lib/src/code/string.dart#L7-L58)

The two ends use **different affinities on purpose**. The `end` is always recovered `downstream`, so a collapsed hidden range at the insertion point ends up *after* the inserted text — typing at the head of a line must not inject the new characters into a section's marker comment. The `start` is recovered with the affinity chosen by `_editStartAffinity`, which returns `upstream` only when the edit actually removes something *and* the recovered start coincides with a hidden range owned by a folded block; a pure insertion, or a hidden range belonging to a named-section marker, keeps `downstream`.

Sources: [code.dart](lib/src/code/code.dart#L463-L498), [code.dart](lib/src/code/code.dart#L547-L588)

The result also carries `linesChanged`, a line range computed from the recovered full-text range with a correction for the glued-lines case, and that range is what the read-only check consumes — an edit is rejected when any line it touches is read-only. Two guards return the document unchanged instead of applying an edit: a collapsed one-character deletion whose span covers a folded block's last line, and any edit whose changed lines intersect a read-only region.

Sources: [code.dart](lib/src/code/code.dart#L500-L545), [code.dart](lib/src/code/code.dart#L401-L410), [code_controller.dart](lib/src/code_field/code_controller.dart#L1298-L1309)

```mermaid
sequenceDiagram
  participant F as TextField / re_editor
  participant C as CodeController
  participant K as Code (old)
  participant N as Code (new)
  F->>C: value = TextEditingValue(visible text, visible sel)
  C->>C: modifiers, tab→spaces, overtype
  C->>K: getEditResult(oldVisibleSel, newValue)
  K-->>C: fullTextAfter + linesChanged
  C->>N: _updateCode(fullTextAfter)
  N->>N: foldedAs(old, changedOldLines)
  C->>C: cutSelection(recoverSelection(snapshot))
  C->>F: super.value = (visibleText, visible sel)
```

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L882-L1041), [code_controller.dart](lib/src/code_field/code_controller.dart#L1311-L1333)

## Preserving a Selection a Fold Would Truncate

Because the selection lives in visible coordinates, folding the block the caret sits inside truncates the selection to the fold marker, and the visible text alone cannot express what was lost. `_getValueWithCode` therefore lifts the current selection into full-text coordinates, cuts it through the *new* ranges, and then tests the round trip: if lifting the truncated selection back through the new ranges does not reproduce the original, the full-text selection is stored in `_selectionHiddenByFold` so folding and unfolding become inverse operations on the caret. Anything that re-establishes the selection in the visible text — a field-originated change, a `fullText` assignment, a line modification — clears the memo.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1479-L1502), [code_controller.dart](lib/src/code_field/code_controller.dart#L182-L187), [code_controller.dart](lib/src/code_field/code_controller.dart#L895-L898), [code_controller.dart](lib/src/code_field/code_controller.dart#L1269-L1271)

History replay is the same translation applied twice: an undo record carries a selection in *its own* code's visible coordinates, so `applyHistoryRecord` recovers it through the record's ranges and re-cuts it through the current code's ranges after re-folding the old blocks onto the new document.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1043-L1058)

## Line-Level Mapping for the Gutter

Character offsets are the wrong currency for the gutter, which needs to know which rows exist and which full line each row shows. `HiddenLineRangesBuilder` walks the hidden ranges, skips any that hide no newline, and emits a `LineNumberingBreakpoint` per multi-line range; `HiddenLineRanges` then expands those breakpoints into two flat arrays, `_fullToVisible` (nullable, `null` for hidden lines) and `_visibleToFull`, making both line lookups O(1). `wholeFirstLine` decides whether the breakpoint lands on the range's end line or the one after it, which is what keeps a line whose prefix is visible from being renumbered.

Sources: [hidden_line_ranges_builder.dart](lib/src/hidden_ranges/hidden_line_ranges_builder.dart#L9-L65), [hidden_line_ranges.dart](lib/src/hidden_ranges/hidden_line_ranges.dart#L12-L73), [line_numbering_breakpoint.dart](lib/src/hidden_ranges/line_numbering_breakpoint.dart#L4-L50)

`LineNumberingBreakpoint` also carries the arithmetic in closed form — `spread`, `addedSpread`, `fullBefore`, `cutLineIndex`, `cutLineIndexIfVisible` — so a single breakpoint can answer line mapping in isolation, with `cutLineIndexIfVisible` returning `null` for a line the fold removed. That `null` is what tells the span builder a nested folded block has no visible kept line and therefore gets no fold marker, and what tells the gutter a diagnostic belongs to a hidden line.

Sources: [line_numbering_breakpoint.dart](lib/src/hidden_ranges/line_numbering_breakpoint.dart#L29-L66), [span_builder.dart](lib/src/code_field/span_builder.dart#L216-L251), [gutter.dart](lib/src/gutter/gutter.dart#L298)

## Bridging to re_editor's Line/Column Addressing

The re_editor renderer does not address text by offset at all: its controller and find model use `(line index, column offset)` pairs. `LinePositionMapper` is the adapter. It precomputes each line's start offset once in the constructor, then resolves an offset to a `(line, column)` record by binary search and converts back with per-line clamping; `_lineEnd` trims a trailing `\n` and then a `\r`, with an explicit guard that an empty trailing line is not trimmed into an inverted range. The mapper is constructed over the **visible** text on the render path, so a folded block cannot shift a match off the text it belongs to.

Sources: [line_position_mapper.dart](lib/src/code_field/line_position_mapper.dart#L1-L99), [re_editor_controller.dart](lib/src/code_field/re_editor_controller.dart#L12-L51), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L428-L469)

The bridge is guarded by a `_syncing` flag and a build-phase check, because the editor notifies while it is being built and writing back to the controller would notify listeners that rebuild. Note also the deliberate asymmetry in what each direction compares against: an incoming edit is compared to `code.visibleText`, while the outgoing push reads `controller.text` — the controller's *value* text lags one notification behind `code.visibleText` on a fold.

Sources: [code_field_re.dart](lib/src/code_field/code_field_re.dart#L377-L447), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L323-L375)

## Complexity and Invariants

| Structure | Space | Lookup | Invariant enforced |
|---|---|---|---|
| `CodeLines` | O(L) line objects | interpolation search, expected O(log L) | ranges contiguous, newline-inclusive, `last.end == text.length` |
| `HiddenRanges` | O(R) ranges + O(R) prefix sums | interpolation search, expected O(log R) | sorted, non-overlapping, **non-adjacent** |
| `HiddenLineRanges` | O(full lines) × 2 arrays | O(1) array index | `full >= visible` per breakpoint, spread strictly increases |
| `LinePositionMapper` | O(L) line starts | O(log L) binary search | offsets clamp into `[0, text.length]` |

Sources: [code_lines.dart](lib/src/code/code_lines.dart#L11-L73), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L21-L57), [hidden_line_ranges.dart](lib/src/hidden_ranges/hidden_line_ranges.dart#L12-L48), [line_numbering_breakpoint.dart](lib/src/hidden_ranges/line_numbering_breakpoint.dart#L14-L27), [line_position_mapper.dart](lib/src/code_field/line_position_mapper.dart#L91-L99)

Two rules of thumb prevent most offset bugs in this codebase. First, **never mix spaces**: an offset from `TextEditingValue`/`TextSelection` is visible-space and must pass through `recover*` before touching `Code.text`, and any offset derived from `Code.text` must pass through `cut*` before being handed to the framework. Search is the canonical example — matches are computed against the full text and then `cutSearchResult` translates them, while the span cache is keyed on the *cut* result so a fold marker cannot shift a highlight off its match. Second, **affinity is semantics, not a detail**: choosing `upstream` versus `downstream` at a collapsed hidden range decides whether the user's edit lands inside hidden content or beside it.

Sources: [search/controller.dart](lib/src/search/controller.dart#L84-L115), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L354-L365), [code_controller.dart](lib/src/code_field/code_controller.dart#L1565-L1606), [code.dart](lib/src/code/code.dart#L458-L497)

## Where to Go Next

The snapshot and its offset maps are consumed by the rendering pipeline — see [Span Building & Render Caching](11-span-building-and-render-caching) for how `visibleText` and `visibleHighlighted` become a `TextSpan` tree and how the cache key invalidates. For the producers of hidden ranges, continue with [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers) and [Named Sections, Read-Only Regions & Hidden Ranges](14-named-sections-read-only-regions-and-hidden-ranges). The edit path documented here feeds [Undo/Redo History & Text Editing Lifecycle](18-undo-redo-history-and-text-editing-lifecycle), and the two-renderer split that motivates `LinePositionMapper` is introduced in [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield).