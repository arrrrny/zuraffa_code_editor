Folding in this editor is not a rendering trick — it is a **parse-then-map pipeline**. A language-specific parser reads a document (either the highlight node tree or the raw text) and emits a flat list of `FoldableBlock` line ranges; folding one of those blocks then converts the range into a `HiddenRange` that the ordinary hidden-range machinery subtracts from the visible text. This page covers that first half: the block model, the parser hierarchy and factory, per-language strategies, and the geometry of block-to-hidden-range conversion. What happens to folds across edits, and the programmatic folding API, is covered in [Fold State Preservation & Programmatic Folding](13-fold-state-preservation-and-programmatic-folding); the range machinery itself in [Named Sections, Read-Only Regions & Hidden Ranges](14-named-sections-read-only-regions-and-hidden-ranges).

Sources: [code.dart](lib/src/code/code.dart#L33-L106), [parser_factory.dart](lib/src/folding/parsers/parser_factory.dart#L18-L66)

## The Block Model

A foldable block is nothing more than an **inclusive line range plus a type discriminator**. `FoldableBlock` extends `InclusiveRange` (so it inherits `overlaps`, used later by search and by section-aware folding) and mixes in `Equatable` so blocks can live in the `Set<FoldableBlock>` of folded blocks and be compared by value across re-parses.

| Member | Role |
| --- | --- |
| `firstLine` / `lastLine` | Inclusive bounds; `first`/`last` are aliases for the `InclusiveRange` contract |
| `type` | `FoldableBlockType` — drives comment/import predicates and diagnostics |
| `lineCount` | `lastLine - firstLine + 1`, used by fold matching to detect a changed block |
| `isComment` / `isImports` | Shortcuts for `foldCommentAtLineZero` and `foldImports` |
| `includes` / `isSameLines` / `join` / `offset` | Nesting test, duplicate test, merge, and line-delta shift |

`FoldableBlockType` enumerates the structural sources: `braces`, `brackets`, `parentheses`, `indent`, `multilineComment`, `singleLineComment`, `imports`, `markup`, plus `union` — the type given to synthetic blocks that are not produced by any parser, such as the temporary range the search controller builds to test overlap.

Sources: [foldable_block.dart](lib/src/folding/foldable_block.dart#L8-L71), [foldable_block_type.dart](lib/src/folding/foldable_block_type.dart#L1-L22), [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L136-L157)

### Normalizing the List: sort and join

Parsers push blocks in whatever order they discover them, so `finalize()` normalizes: sort by start line, then `joinIntersecting()`. The join pass is the subtlest piece of the model. It walks the sorted list maintaining a stack of `ancestors` — the current nesting hierarchy — and **bubbles** each block upward until the hierarchy is consistent. Three conditions force a merge: exact duplicates, blocks sharing a first line (the gutter renders one toggle per row, so two blocks opening on one line would fight over it), and *crossing* blocks, where one ends strictly inside the other. Blocks that merely **touch** — `}void main(){` closes one and opens the next on the same line — are deliberately *not* merged, because each keeps its own first line and therefore its own toggle row; merging them would make folding the upper block swallow the lower block's start.

Sources: [foldable_block.dart](lib/src/folding/foldable_block.dart#L73-L171), [abstract.dart](lib/src/folding/parsers/abstract.dart#L198-L216)

### Invalid blocks

An opener with no matching closer is not silently dropped. `InvalidFoldableBlock` records whichever bound is known (`startLine` or `endLine`, at least one non-null by assertion) and carries a synthesized `Issue` of type `IssueType.error` with the message `Invalid foldable block`, so the gutter diagnostics pipeline can render it like any other analyzer issue.

Sources: [invalid_foldable_block.dart](lib/src/folding/invalid_foldable_block.dart#L10-L38)

## Parser Architecture

Every parser derives from `AbstractFoldableBlockParser`, an **accumulator** rather than a pure function: it holds `blocks`, `invalidBlocks`, a stack of `_startedBlocks`, and a per-line semantics log, and subclasses only decide when to call `startBlock` / `endBlock` / `submitLine`.

```mermaid
classDiagram
    class AbstractFoldableBlockParser {
      <<abstract>>
      +List~FoldableBlock~ blocks
      +List~InvalidFoldableBlock~ invalidBlocks
      #startBlock(line, type)
      #endBlock(line, type)
      #submitLine(index, semantics)
      #endImportSequenceIfAny(lineIndex)
      #endCommentSequenceIfAny(lineIndex)
      #finalize()
      +parse(highlighted, serviceCommentsSources, lines)*
    }
    class TextFoldableBlockParser {
      <<abstract>>
      -int _lineIndex
      +submitCurrentLine()
      +onImportTerminatorLine()
    }
    class HighlightFoldableBlockParser
    class FallbackFoldableBlockParser
    class IndentFoldableBlockParser
    class MarkupFoldableBlockParser
    class MarkupFallbackFoldableBlockParser
    class JavaFoldableBlockParser
    class PythonFoldableBlockParser

    AbstractFoldableBlockParser <|-- TextFoldableBlockParser
    AbstractFoldableBlockParser <|-- IndentFoldableBlockParser
    AbstractFoldableBlockParser <|-- MarkupFoldableBlockParser
    AbstractFoldableBlockParser <|-- MarkupFallbackFoldableBlockParser
    AbstractFoldableBlockParser <|-- JavaFoldableBlockParser
    AbstractFoldableBlockParser <|-- PythonFoldableBlockParser
    TextFoldableBlockParser <|-- HighlightFoldableBlockParser
    TextFoldableBlockParser <|-- FallbackFoldableBlockParser
    FallbackFoldableBlockParser <|-- JavaFallbackFoldableBlockParser
    FallbackFoldableBlockParser <|-- PythonFallbackFoldableBlockParser
```

`endBlock` is where validity is decided: if the innermost started block does not match the closing type, an `InvalidFoldableBlock(endLine: ...)` is recorded; if opener and closer land on the same line, no block is produced at all (a single-line `{ ... }` is not foldable). `finalize()` closes any open comment/import sequences, converts every still-open started block into an invalid block, then sorts and joins.

Sources: [abstract.dart](lib/src/folding/parsers/abstract.dart#L15-L60), [abstract.dart](lib/src/folding/parsers/abstract.dart#L198-L232), [java_fallback.dart](lib/src/folding/parsers/java_fallback.dart#L7-L14), [python_fallback.dart](lib/src/folding/parsers/python_fallback.dart#L6-L12)

### Line semantics: how sequences form

Imports and `//` comment runs are not bracket structures, so they are detected by classifying each line into a `LineSemantics` value and then asking, at the moment the run ends, whether the accumulated lines form a valid block. `TextFoldableBlockParser.submitCurrentLine()` performs that classification with a strict precedence: import → import terminator → possible import → single-line comment → non-whitespace → multiline comment → blank. The precedence matters because a single line can carry several flags; `clearLineFlags()` resets them at each newline.

| Semantics | Meaning | Terminates |
| --- | --- | --- |
| `blank` | whitespace only | nothing |
| `singleLineComment` | only a `//`-style comment | nothing |
| `multilineComment` | wholly inside a block comment | import + comment run |
| `import` | a keyword with `KeywordSemantics.import` | nothing |
| `possibleImport` | a keyword that may be an import (`as`) | nothing |
| `singleLineCommentAndImportTerminator` | a keyword that is not an import | import + comment run |
| `singleLineCommentTerminator` | any other non-whitespace | comment run |

An import block requires at least one true `import` line, may span `possibleImport`, blank and comment lines, and stops at a gap in submitted lines (which is how uninterpreted regions break a run). A single-line comment block may contain only comment and blank lines.

Sources: [line_semantics.dart](lib/src/folding/parsers/line_semantics.dart#L1-L38), [text.dart](lib/src/folding/parsers/text.dart#L63-L126), [abstract.dart](lib/src/folding/parsers/abstract.dart#L71-L196)

## Choosing a Parser

`FoldableBlockParserFactory` exposes two entry points, and the distinction is architectural rather than cosmetic. `provideParser` reads structure out of the highlight node tree; `provideTextParser` reads the text itself, and exists because there is no node tree without a highlight. `Code`'s factory picks between them based on whether `highlighted` is null, and returns an empty block list when no language is set at all — folding is entirely language-gated.

| Mode | `provideParser` (highlighted) | `provideTextParser` (raw text) |
| --- | --- | --- |
| `python` | `PythonFoldableBlockParser` | `PythonFoldableBlockParser` |
| `java` | `JavaFoldableBlockParser` | `JavaFoldableBlockParser` |
| `yaml` | `IndentFoldableBlockParser` | `IndentFoldableBlockParser` |
| `xml` | `MarkupFoldableBlockParser` | `MarkupFallbackFoldableBlockParser` |
| anything else | `HighlightFoldableBlockParser` | `FallbackFoldableBlockParser` with `import `/`package ` prefixes, `/* */`, and per-mode line comments |

The Python and Java entries are **dispatchers**: each checks `highlighted.language == null` and delegates to its own fallback parser or to `HighlightFoldableBlockParser`, then re-exports the child's blocks and invalid blocks. The generic fallback's comment and import sequences are data, not code, which is how a new language gets folding without a new parser class.

Sources: [parser_factory.dart](lib/src/folding/parsers/parser_factory.dart#L18-L66), [code.dart](lib/src/code/code.dart#L72-L106), [java.dart](lib/src/folding/parsers/java.dart#L8-L27)

### Highlight parser: pairs from the node tree

`HighlightFoldableBlockParser` walks the highlight tree, dispatching on `Node.className`. Comments become multiline blocks by counting newlines inside the comment node; keywords set the import flags via `KeywordSemantics`; strings terminate import sequences; everything else is scanned rune by rune for `()[]{}`, with newlines submitting the current line. Because the structure comes from the highlighter, a brace inside a string or comment can never open a block.

The one piece of state that must outlive a line is `_absorbedOpens`, the stack of pair-character blocks swallowed by a multi-line import statement. A brace opened on an import line *after a qualifier* is absorbed — Scala's `import users.{ User }` — while JS/TS `import { ... } from 'module'` and Go's `import ( ... )` keep their own folds. If the import statement is then abandoned, `onImportTerminatorLine()` re-registers every still-open absorbed pair as a started block so `finalize()` reports it invalid at its opening line.

Sources: [highlight.dart](lib/src/folding/parsers/highlight.dart#L13-L142), [highlight.dart](lib/src/folding/parsers/highlight.dart#L215-L277), [keyword_semantics.dart](lib/src/highlight/keyword_semantics.dart#L1-L10)

### Fallback parser: a character state machine

`FallbackFoldableBlockParser` accumulates text rune by rune (with `// ignore_for_file: use_string_buffers` — the string concatenation is intentional and hot), tracking multiline comment sequences, single/double quote literals with backslash escapes, and whether the line has yet produced non-whitespace. Service comments — comments originating from named-section directives — are excluded from comment blocks by checking `serviceCommentLines`, so a section marker never joins a foldable comment run. One-line `/* ... */` comments are reclassified as single-line comments so they group with adjacent `//` lines.

Sources: [fallback.dart](lib/src/folding/parsers/fallback.dart#L1-L160)

### Indent parser: structure from whitespace

`IndentFoldableBlockParser` ignores highlighting entirely and works on `CodeLine.indent`. Blank/whitespace-only lines get a `null` indent and are treated as separators that do not close blocks. The parser keeps `_openBlocksLinesByIndent`, a map from indent width to opening line: a deeper indent opens a block, a shallower one closes every block at that width or deeper, and the last significant line closes whatever remains. This is what makes YAML foldable, and it is also half of the Python strategy.

Sources: [indent.dart](lib/src/folding/parsers/indent.dart#L11-L115)

### Markup parsers: tags instead of brackets

Markup nests on `<element>` / `</element>`, so the generic bracket parser opens nothing there. `MarkupFoldableBlockParser` visits `tag` nodes: `</` closes the innermost block, `<` opens one unless the last child ends with `/>` (self-closing, with attributes possibly in between). `MarkupFallbackFoldableBlockParser` does the same job on raw text with no highlighter, hand-scanning tags and explicitly skipping comments, CDATA, processing instructions and doctypes so a `<` inside them is never mistaken for an element.

Sources: [markup.dart](lib/src/folding/parsers/markup.dart#L22-L70), [markup_fallback.dart](lib/src/folding/parsers/markup_fallback.dart#L17-L96)

### Python: two parsers, one merged list

Python needs both pair characters and indentation, and the two disagree: for

```python
a = [     # 0
    1,    # 1
    ...
]         # 5
```

the highlight parser yields `[0, 5]` while the indent parser yields `[0, 4]`. `_combineBlocks` merges the two sorted lists with **priority to the highlight block**, dropping any indent block the highlight block `includes`, so the fold covers the closing bracket.

Sources: [python.dart](lib/src/folding/parsers/python.dart#L11-L111)

## From Block to Hidden Range

Folding a block does not change the document; it adds a hidden range. `Code.foldableBlockToHiddenRange` keeps the block's **first line visible** — the range starts at the newline before line two — and computes its end with three nested refinements, each of which exists to fix a concrete rendering defect.

| Case | Range end | Reason |
| --- | --- | --- |
| Last line is a closing line (`)`, `]`, `}`) | start of the last line | the closer stays on screen; hiding through its end read as broken code |
| Last line is content (comment tail, continued argument) | upstream end of line, excluding the trailing newline | stopping at the start would glue the line onto the row above (`// first// second`) |
| Degenerate block (`lastLine == firstLine`) | upstream end of line | an empty range is not representable |
| Last line also opens the next block (`}void main(){`) | one before the last line's start, or the start itself for a two-line block | the following block needs its own row for its line number and toggle |

The resulting `HiddenRange` carries `firstLine`, `lastLine` and `wholeFirstLine: false`, and is stored in `HiddenRangesBuilder` keyed by the block object itself — `sourceMap[FoldableBlock][block]` — which is what later lets a fold be removed individually. Whether a line counts as a closer is decided by `CodeLine.isClosingLine`, a `trimLeft()` test for a leading `)`, `]` or `}`.

Sources: [code.dart](lib/src/code/code.dart#L639-L739), [code_line.dart](lib/src/code/code_line.dart#L44-L52), [hidden_ranges_builder.dart](lib/src/hidden_ranges/hidden_ranges_builder.dart#L6-L80)

## Rendering the Toggle

Two gutter implementations consume the same two lists. The custom-painted `CodeGutter` builds `_foldableByLine()`, a map from start line to `(lastLine, isFolded)` — folded blocks are written second so they overwrite the unfolded entry — and paints a chevron path per row, pointing right when folded and down when not. The table-based `Gutter` fills a `FoldToggle` widget per foldable block and then a second pass for folded blocks that are no longer valid foldable blocks, so a fold survives structurally invalidating edits. Both resolve a document line to a table row through `hiddenLineRanges.cutLineIndexIfVisible`, which is why a block nested inside a folded block gets no marker at all: its kept line is already hidden. The same visibility rule governs the `…` ellipsis the span builder appends to a folded block's kept line.

Sources: [code_gutter.dart](lib/src/gutter/code_gutter.dart#L399-L440), [code_gutter.dart](lib/src/gutter/code_gutter.dart#L531-L609), [gutter.dart](lib/src/gutter/gutter.dart#L253-L299), [span_builder.dart](lib/src/code_field/span_builder.dart#L216-L237)

## Where to Go Next

Folds survive edits through `FoldableBlockMatcher`, which re-folds old blocks in the new parse when their hidden content is untouched — including the `changedOldLines` guard that stops a fold from transferring to a textually identical block that was never folded. That, plus `foldAt` / `unfoldAt` / `foldBlocks` / `foldImports` / `foldOutsideSections`, is the subject of [Fold State Preservation & Programmatic Folding](13-fold-state-preservation-and-programmatic-folding). For the range and line-numbering machinery that folding reuses, see [Named Sections, Read-Only Regions & Hidden Ranges](14-named-sections-read-only-regions-and-hidden-ranges); for how the highlighter's node tree that most parsers read is produced, see [Syntax Highlighting & Language Support](3-syntax-highlighting-and-language-support).