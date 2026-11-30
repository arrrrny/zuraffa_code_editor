Three features in this editor look unrelated from the outside — a `[START name]` comment in the source, a block the user cannot type into, and a chunk of text that is simply not on screen — but they are one mechanism viewed at three altitudes. **Named sections** are an authoring syntax recovered from comments, **read-only regions** are a line-granular editing constraint, and **hidden ranges** are the character-granular substrate that both of the others are compiled into. This page explains how a tag in a comment becomes a lock on a line and a cut in the rendered text, what invariants hold at each step, and which parts of the pipeline are public API versus internal machinery.

Sources: [code.dart](lib/src/code/code.dart#L49-L169), [zuraffa_code_editor.dart](lib/zuraffa_code_editor.dart#L1-L46)

## Three Mechanisms, One Substrate

The pipeline starts from the full document text and ends in two parallel projections: a *visible* text/highlight pair that the widget renders, and a *line index map* that keeps the gutter honest. Every feature on this page is a producer feeding that pipeline, and `Code` is the single object that holds the result.

```mermaid
flowchart TD
    A["Code.text<br/>(full document)"] --> B["SingleLineCommentParser<br/>per-language comment sequences"]
    B --> C["ServiceCommentFilter<br/>readonly + section tags"]
    B --> D["AbstractNamedSectionParser"]
    C --> E["HiddenRanges keyed by int<br/>(comment offsets)"]
    D --> F["Map&lt;String, NamedSection&gt;"]
    F --> G["visibleSectionNames<br/>'beginning' / 'ending' ranges"]
    G --> H["HiddenRanges keyed by String"]
    A --> I["CodeLinesBuilder<br/>CodeLine.isReadOnly"]
    F --> I
    J["Folded blocks"] --> K["HiddenRanges keyed by FoldableBlock"]
    E --> L["HiddenRangesBuilder._merge"]
    H --> L
    K --> L
    L --> M["HiddenRanges<br/>sorted · merged · non-adjacent"]
    M --> N["visibleText<br/>visibleHighlighted"]
    M --> O["HiddenLineRanges<br/>LineNumberingBreakpoint"]
    I --> P["read-only gate<br/>+ paled() spans"]
    O --> Q["Gutter numbers<br/>SpanBuilder line mapping"]
```

Read the diagram as a single parse producing three keyed families of cuts that are merged once. The `Code` factory does the comment parse, the section parse, the read-only line marking and the range merge in that order, then derives `visibleText` and `visibleHighlighted` from the merged ranges — nothing downstream re-derives them.

Sources: [code.dart](lib/src/code/code.dart#L57-L168)

| Mechanism | Declared by | Granularity | Public surface | What it changes |
| --- | --- | --- | --- | --- |
| Named section | `[START name]` / `[END name]` in a single-line comment | Whole lines, `firstLine`..`lastLine` | `NamedSection`, `AbstractNamedSectionParser`, `BracketsStartEndNamedSectionParser` | Nothing on its own; it is the addressable handle the other two use |
| Read-only region | `// readonly` comment, or membership in `readOnlySectionNames` | Per `CodeLine` flag | `CodeController.readOnlySectionNames`, `CodeController.readOnly`, `CodeField.readOnly` | Refuses edits; pales the text style |
| Visible section | `visibleSectionNames` on the controller | Character ranges plus line-number breakpoints | `CodeController.visibleSectionNames` | Hides everything outside one section and locks the whole field |
| Hidden range | Not user-authored — derived | Character offsets | None: `HiddenRanges` is deliberately not exported | The cut itself, plus offset/selection/line translation |

The last row is the one to internalize: hidden ranges are an implementation contract, not a feature. The package exports the named-section types but not the hidden-range types, and the builder is the only constructor used inside `lib/`.

Sources: [zuraffa_code_editor.dart](lib/zuraffa_code_editor.dart#L43-L45), [hidden_ranges_builder.dart](lib/src/hidden_ranges/hidden_ranges_builder.dart#L35-L39)

## Tagging Sections in Source

A named section is a pair of tags in ordinary single-line comments. The built-in parser recognizes exactly two patterns, and it exposes them as public statics so that consumers can tell a section's own tag apart from an unrelated comment without re-writing the regex.

| Element | Pattern | Notes |
| --- | --- | --- |
| Start tag | `\[(\s*)START(\s+)([_0-9a-zA-Z]+)(\s*)\]` | Group 3 is the name |
| End tag | `\[(\s*)END(\s+)([_0-9a-zA-Z]+)(\s*)\]` | Group 3 is the name |
| Name charset | `[_0-9a-zA-Z]+` | English letters, digits, underscores; must not be empty |
| Whitespace | Allowed inside the brackets, before the name, after the name | `[ START s ]` is a valid tag |

Because the parser scans every comment for *all* matches rather than anchoring to the whole comment, prose around a tag is fine (`a [START text_before]` works), several tags may share one comment (`[START line][END line]` describes an empty section on one line), and sections may overlap or nest freely.

Sources: [brackets_start_end.dart](lib/src/named_sections/parsers/brackets_start_end.dart#L7-L33), [brackets_start_end_test.dart](test/src/named_sections/parsers/brackets_start_end_test.dart#L15-L35)

The resolution rules are deliberately forgiving, and they are all implemented in one pass over the comments using two name-keyed maps. A name seen only in an end tag starts at line 0; a name seen only in a start tag gets `lastLine == null`, meaning "to the end of the document"; a name started several times takes the **minimum** line and a name ended several times takes the **maximum**. Comment order in the list is irrelevant, which is what lets the service-comment filter reuse the same parser on a single comment.

Sources: [brackets_start_end.dart](lib/src/named_sections/parsers/brackets_start_end.dart#L35-L87), [service_comment_filter.dart](lib/src/service_comment_filter/service_comment_filter.dart#L16-L34)

The abstract base class then applies the only two validity rules and sorts. A section is dropped when it starts before line 0 or when its end precedes its start; a section whose end lies past the last line is *not* dropped, because the parser has no line count to compare against. Survivors are sorted by `firstLine`, so `Code.namedSections` and anything iterating the list sees document order.

Sources: [abstract.dart](lib/src/named_sections/parsers/abstract.dart#L15-L35), [brackets_start_end_test.dart](test/src/named_sections/parsers/brackets_start_end_test.dart#L41-L49)

`NamedSection` itself is an `InclusiveRange` with a nullable `last`, which is what makes "to the end of the document" representable rather than special-cased. That same `overlaps` implementation is what `foldOutsideSections` uses to decide which blocks to leave expanded.

Sources: [named_section.dart](lib/src/named_sections/named_section.dart#L5-L31), [inclusive_range.dart](lib/src/util/inclusive_range.dart#L1-L34), [code_controller.dart](lib/src/code_field/code_controller.dart#L1518-L1546)

One prerequisite governs the whole feature: **tags are only found in languages that have single-line comment sequences registered**. The map covers Dart, Go, Java, PHP, Python, Scala, VHDL, TypeScript, JavaScript and YAML; anything else yields no comments, hence no sections and no `// readonly`.

Sources: [single_line_comments.dart](lib/src/single_line_comments/parser/single_line_comments.dart#L13-L32), [code_read_only_test.dart](test/src/code/code_read_only_test.dart#L57-L63)

## Read-Only Regions: Line-Granular Protection

Read-only state is a property of a `CodeLine`, not of a range, and it arrives from two independent sources that are combined in the `Code` factory. The first is the `readonly` keyword inside a comment: any comment whose inner content contains `readonly` as a whitespace-separated word marks its line. The second is `readOnlySectionNames`, which marks every line from a section's `firstLine` through its `lastLine` (or the document end when the section is unterminated). Unknown names in the set are skipped silently.

Sources: [single_line_comment.dart](lib/src/single_line_comments/single_line_comment.dart#L69-L72), [tokens.dart](lib/src/code/tokens.dart#L1-L3), [code.dart](lib/src/code/code.dart#L208-L226)

Line construction adds one inheritance rule worth knowing: a trailing empty last line inherits the previous line's flag, so a document that ends in a read-only line stays read-only at its final POSIX newline. A non-empty last line does not inherit, and an empty line in the middle of the document does not inherit either.

Sources: [code_lines_builder.dart](lib/src/code/code_lines_builder.dart#L46-L61), [code_read_only_test.dart](test/src/code/code_read_only_test.dart#L13-L55)

There is a third path that overrides both: when `visibleSectionNames` is non-empty, **every** line is marked read-only before any section-based marking happens. Presentation mode locks the field completely, which is the documented answer to the risk of a user editing text whose surroundings are hidden.

Sources: [code.dart](lib/src/code/code.dart#L113-L122), [code.dart](lib/src/code/code.dart#L202-L206)

Enforcement is spread across four gates, and knowing which one catches you explains most surprising behaviour:

| Gate | Location | Refuses |
| --- | --- | --- |
| Whole-field | `set value` → `_getEditResultNotBreakingReadOnly` | Any edit at all, when `CodeController.readOnly` is true |
| Changed-lines | same method, via `isReadOnlyInLineRange` | An edit whose *resulting* line range touches any read-only line |
| Line-wise | `modifySelectedLines` | Comment-out, indent and friends — cancelled entirely if any selected line is locked |
| Caret | `_replaceRange` | Caret movement after a refused write |

The changed-lines gate is the subtle one: it diffs the visible text, maps the changed region back to full-text lines, and refuses if any of those lines is locked. Because the check is on the *result*, an edit that starts outside a locked section but expands into it is refused too. And because refusal is signalled only by "the text did not change", the shared `_replaceRange` helper compares before/after and leaves the caret alone — a refused `Enter` used to advance the caret one offset into the region the user may not edit.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1298-L1309), [code.dart](lib/src/code/code.dart#L384-L410), [code_controller.dart](lib/src/code_field/code_controller.dart#L1217-L1237), [code_controller.dart](lib/src/code_field/code_controller.dart#L607-L631)

Two consequences follow from routing everything through the value setter. `text` and `value` cannot be used to modify a partially locked document, because they are the user-input path; `fullText` is the escape hatch that replaces the document wholesale. And the caret is *not* confined to editable territory — arrow keys still land inside a read-only region, which is correct, since only text-changing edits are refused.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L801-L809), [code_controller.dart](lib/src/code_field/code_controller.dart#L1461-L1468)

Visually, read-only lines are dimmed rather than marked: the span builder halves the alpha of the line's style through `paled()`, and skips the treatment entirely in presentation mode, where every line is read-only and dimming would carry no information.

Sources: [span_builder.dart](lib/src/code_field/span_builder.dart#L239-L251), [text_style.dart](lib/src/code/text_style.dart#L13-L28)

## Presenting One Section: visibleSectionNames

Setting `visibleSectionNames` switches the editor into presentation mode: everything outside one named section becomes hidden ranges, and the section's own tag lines are trimmed so the content renders flush. Only the **first** matching section in the set is used; the rest are ignored, and the README calls the multi-name behaviour undefined.

Sources: [code.dart](lib/src/code/code.dart#L124-L132), [code.dart](lib/src/code/code.dart#L228-L251)

Two ranges do the work, keyed by the sentinel strings `'beginning'` and `'ending'` so that a later `copyWithoutRange` can remove them by origin. `'beginning'` spans offset 0 to the start of the section's first line; `'ending'` spans the end of the section's last line to the end of the document, and is omitted when those coincide (a last line with no trailing newline). A section that does not exist at all hides the entire document.

Sources: [code.dart](lib/src/code/code.dart#L252-L280)

The tag-line trim is the part with real rules, and it exists because a comment's own hidden range only covers the comment text — the indentation before it and the line break after it used to survive, leaving a blank line above and below the presented content.

```mermaid
flowchart TD
    S["Service comment"] --> A{"Is it the visible section's own tag?<br/>(same regex, same name)"}
    A -- no --> R["Hide the comment text only"]
    A -- yes --> B{"Does the line carry<br/>only the comment?"}
    B -- no --> R
    B -- yes --> C{"Is there a '\n'<br/>after the comment?"}
    C -- no --> R
    C -- yes --> W["Hide from line start<br/>through the line break"]
```

Recognition is by pattern and name, never by line number. That matters for an unterminated section, which is pinned to line 0: a `// readonly` comment sitting on line 0 is *not* that section's tag, so it keeps its line and its line number. A tag sharing its line with code keeps the line, because the code before the comment belongs to the section. An end tag with no trailing newline has no line break to consume, so its leading whitespace is the remnant that survives.

Sources: [code.dart](lib/src/code/code.dart#L311-L337), [code.dart](lib/src/code/code.dart#L339-L382)

| Input | `visibleSectionNames` | Resulting `visibleText` |
| --- | --- | --- |
| `before1\n\n// [START s]\n  int x;\n// [END s]\n\nafter1\n` | `{'s'}` | `  int x;\n` |
| `class A {// [START s]\n  int x;\n}// [END s]\n` | `{'s'}` | `class A {\n  int x;\n}\n` |
| `before\n// [START s]\n  int x;\n  // [END s]` | `{'s'}` | `  int x;\n  ` |
| `\n// [START s]\n// [END s]\n` | `{'s'}` | `` (empty section) |
| `// readonly\nint x;\n// [END s]\n` | `{'s'}` | `\nint x;\n` |

Sources: [code_visible_section_tag_lines_test.dart](test/src/code/code_visible_section_tag_lines_test.dart#L23-L180)

The setter rebuilds the code and then re-publishes the value through the selection-preserving path, so the caret survives the switch; `readOnlySectionNames`, by contrast, rebuilds and calls `notifyListeners()`.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1470-L1502)

## Hidden Ranges: The Character-Granular Substrate

A `HiddenRange` is a `NormalizedTextRange` plus three facts the line-numbering pass needs: which full line it starts on, which it ends on, and whether it consumes its first line entirely. The constructor asserts a non-empty range with `lastLine >= firstLine`, so a zero-length cut is unrepresentable.

Sources: [hidden_range.dart](lib/src/hidden_ranges/hidden_range.dart#L5-L41)

`HiddenRanges` holds the merged list plus a prefix-sum array `hiddenCharactersBeforeRanges` of length `ranges.length + 1`, where the last element is the total hidden character count. That array is what turns every offset translation into arithmetic instead of a scan, and the class enforces its own precondition in the constructor: ranges must be sorted, non-overlapping **and non-adjacent**. The non-adjacency clause is not decoration — a run of touching ranges would collapse onto one visible position and make the affinity choice in `recoverPosition` ambiguous, so the builder merges them and the assert names the merge as the reason.

Sources: [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L11-L69)

| Operation | Direction | Contract |
| --- | --- | --- |
| `cutPosition` | full → visible | A hidden position returns the last visible position before it |
| `recoverPosition` | visible → full | `TextAffinity.downstream` places collapsed ranges before the cursor, `upstream` after |
| `cutSelection` / `recoverSelection` | full ↔ visible | Collapsed selections recover with `downstream` |
| `cutString` | full → visible | Cuts a substring, given the substring's `start` in the full text |
| `cutHighlighted` | full → visible | Rebuilds the highlight node tree with the same cuts; returns the input unchanged when nothing is hidden |
| `cutSearchResult` | full → visible | Maps every match through `cutPosition` |

Both position translations short-circuit the common cases (`ranges.isEmpty`, positions before the first or after the last range) and otherwise run a **linear interpolation search** over the ranges, which is why the prefix sums matter: the interpolation only has to guess a range index, and the answer is a single subtraction. The overshoot guards that keep the interpolation inside the candidate window are pinned by their own test.

Sources: [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L177-L237), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L239-L314), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L316-L365)

## Source-Keyed Composition with HiddenRangesBuilder

Ranges arrive from several independent producers and must be removable by origin — un-folding one block must not disturb the cuts that came from comments. The builder solves this with a two-level map: level one is the key's `runtimeType`, level two is the key itself.

| Level-1 key (`Type`) | Level-2 key | Producer | Removal |
| --- | --- | --- | --- |
| `String` | `'beginning'` / `'ending'` | Visible-section presentation | `copyWithoutRange('beginning')` |
| `int` | Comment's `characterIndex` | Service comments (tags, `readonly`) | `copyWithoutRange(offset)` |
| `FoldableBlock` | The block object | Folding | `copyWithoutRange(block)`, or wholesale via `copyMergingSourceMap` |

`copyMergingSourceMap` replaces an entire `Type` bucket in one step, which is exactly what `foldedAs` needs after an edit: re-fold the surviving blocks and swap the whole `FoldableBlock` bucket, leaving the comment and section buckets untouched. Every mutator re-runs `_merge`, so the non-adjacency invariant is re-established on each rebuild rather than trusted.

Sources: [hidden_ranges_builder.dart](lib/src/hidden_ranges/hidden_ranges_builder.dart#L6-L65), [hidden_ranges_builder.dart](lib/src/hidden_ranges/hidden_ranges_builder.dart#L93-L120), [code.dart](lib/src/code/code.dart#L747-L767)

The merge itself sorts by `(start, end)` and folds whenever `previous.end >= current.start`, taking the maximum end and preserving the earlier range's `firstLine` and `wholeFirstLine` unless the current range supplies the end. Because folding and presentation cuts can overlap arbitrarily, this is the step that guarantees the rest of the system only ever sees disjoint ranges with at least one visible character between them.

Sources: [hidden_ranges_builder.dart](lib/src/hidden_ranges/hidden_ranges_builder.dart#L41-L64), [hidden_range.dart](lib/src/hidden_ranges/hidden_range.dart#L28-L38)

## Line Numbering Across the Cuts

Character cuts and line numbers are separate problems, and conflating them is what produces off-by-one gutters. A hidden range that spans no newline does not remove a row at all — the line is still there, just shorter. A range that spans newlines removes rows, and the only question is whether its first line survives.

That decision is a single expression: `range.wholeFirstLine ? 0 : 1`. When the range begins at the very start of its line, the whole line disappears and the breakpoint lands on that line; when there is visible content before the range, the line stays and the breakpoint moves to the next one.

Sources: [hidden_line_ranges_builder.dart](lib/src/hidden_ranges/hidden_line_ranges_builder.dart#L16-L57)

Each such discontinuity is recorded as a `LineNumberingBreakpoint` carrying the full index, the visible index it maps to, and the spread that preceded it. The class asserts that a breakpoint strictly increases the spread, which is what makes the mapping monotonic and the inverse well-defined.

Sources: [line_numbering_breakpoint.dart](lib/src/hidden_ranges/line_numbering_breakpoint.dart#L4-L50)

`HiddenLineRanges` then materializes the mapping as two flat arrays built once in the factory — full→visible with `null` for invisible lines, and visible→full — so lookups are O(1) indexing rather than a walk over breakpoints. Consumers use `visibleLineNumbers` when they need to iterate rows and `cutLineIndexIfVisible` when they hold a full index and need to know whether it has a row at all; the span builder relies on that `null` to skip fold markers for blocks nested inside an already folded one.

Sources: [hidden_line_ranges.dart](lib/src/hidden_ranges/hidden_line_ranges.dart#L12-L73), [span_builder.dart](lib/src/code_field/span_builder.dart#L216-L237)

The invariant that ties the two representations together is asserted in the tests rather than in code: the number of visible line numbers equals the number of rows the rendered visible text splits into. That is the check that catches a tag-line cut which removes a line break without a corresponding breakpoint.

Sources: [code_visible_section_tag_lines_test.dart](test/src/code/code_visible_section_tag_lines_test.dart#L35-L51), [gutter.dart](lib/src/gutter/gutter.dart#L190-L214)

## Editing Over Hidden Text

Because the field only ever holds `visibleText`, every user edit is a diff between two visible strings and must be attributed to a region of the full text. `Code.getEditResult` does that: it diffs, then resolves the boundaries through the hidden ranges, attributing an ambiguous changed region **upstream** so that text typed at a fold boundary lands before the collapsed range rather than inside the comment that generated it. The old selection is consulted to disambiguate the special cases around a collapsed range.

Sources: [code.dart](lib/src/code/code.dart#L412-L470), [code.dart](lib/src/code/code.dart#L463-L470)

The controller wraps that with a snapshot: it lifts the new visible selection into full coordinates before the rebuild, then cuts it back through the new ranges. If the two do not round-trip, the selection was truncated by a fold and the full-text selection is remembered, which is what makes fold and unfold inverse operations on the caret rather than lossy ones.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L998-L1016), [code_controller.dart](lib/src/code_field/code_controller.dart#L1479-L1502)

Line-oriented commands go through `getSelectedLineRange`, which recovers both endpoints with `downstream` affinity and subtracts one from the end when the selection is not collapsed, so selecting a line's newline does not drag in the following line.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1279-L1294)

## API Summary

| Task | Call |
| --- | --- |
| Enable section parsing | `CodeController(namedSectionParser: const BracketsStartEndNamedSectionParser())` |
| Lock sections | `controller.readOnlySectionNames = {'section1'}` |
| Lock the whole field | `CodeController(readOnly: true)` or `CodeField(readOnly: true)` |
| Replace text under a lock | `controller.fullText = ...` |
| Present one section | `controller.visibleSectionNames = {'section1'}` |
| Focus without hiding | `controller.foldOutsideSections(['section1'])` |
| Custom tag syntax | Subclass `AbstractNamedSectionParser`, implement `parseUnsorted` |

`CodeField.readOnly` and `CodeController.readOnly` are independent and the renderer ORs them together with `!enabled`, so a disabled field is read-only regardless of either flag.

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L124-L128), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L592-L593), [abstract.dart](lib/src/named_sections/parsers/abstract.dart#L27-L29)

## Where to Go Next

Hidden ranges are shared infrastructure, so the two features that consume the same substrate are the natural next reads: [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers) for the third producer of ranges, and [Fold State Preservation & Programmatic Folding](13-fold-state-preservation-and-programmatic-folding) for how the `FoldableBlock` bucket survives edits. For the offset arithmetic in full, see [Document State & Offset Mapping](10-document-state-and-offset-mapping); for how the visible text reaches the screen, see [Span Building & Render Caching](11-span-building-and-render-caching) and [Configuring the Gutter & Line Numbers](8-configuring-the-gutter-and-line-numbers).