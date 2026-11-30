Folding in this editor is not a cosmetic toggle — it is a **stateful transformation of the document model** that must survive edits, undo/redo, and search navigation without corrupting the visible text or the caret. This page explains the two-layer data model that makes folding reversible, the programmatic API surface exposed by `CodeController`, and the matching algorithm that re-applies a user's folds after every keystroke. It assumes you already understand how foldable blocks are *discovered* — for that, read [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers) first.

## Two Layers: Foldable Blocks vs. Hidden Ranges

Folding rests on a clean separation of concerns. A **`FoldableBlock`** is a purely structural description — a `firstLine`, a `lastLine`, and a `FoldableBlockType` — with no notion of what gets hidden. It is a value object (equatable, immutable) that knows how to `join`, `offset` by a line delta, and test `includes`/`isSameLines`. The transformation from "block" to "hidden characters" happens in exactly one place, `Code.foldableBlockToHiddenRange`, which converts a block into a **`HiddenRange`** carrying character offsets plus `firstLine`/`lastLine`/`wholeFirstLine` metadata.

```mermaid
graph LR
    A[FoldableBlock<br/>structural: firstLine/lastLine/type] -->|foldableBlockToHiddenRange| B[HiddenRange<br/>char offsets + line metadata]
    B -->|copyWithRange keyed by block| C[HiddenRangesBuilder<br/>sourceMap: Type -> key -> range]
    C -->|merge + sort| D[HiddenRanges<br/>sorted, non-adjacent, offset math]
    D -->|cutString / cutHighlighted| E[visibleText + visibleHighlighted]
```

The critical design decision is that hidden ranges are stored in a **two-level source map** keyed first by the range's `runtimeType` and then by the originating object. A folded block is registered under `sourceMap[FoldableBlock][<block>]`, which means a specific fold can be added (`copyWithRange`) or removed (`copyWithoutRange`) by identity without recomputing anything else. This is what lets `foldedBlock` and `unfoldedAt` be O(1) transformations of an immutable builder rather than full re-parses.

Sources: [foldable_block.dart](lib/src/folding/foldable_block.dart#L8-L70), [code.dart](lib/src/code/code.dart#L639-L720), [hidden_ranges_builder.dart](lib/src/hidden_ranges/hidden_ranges_builder.dart#L24-L108)

## The Programmatic Folding API

`CodeController` is the public entry point. Every method funnels down to one of two `Code`-level primitives — `foldedAt`/`foldedBlock` and `unfoldedAt` — and then routes the result through `_getValueWithCode`, which rebuilds the visible `TextEditingValue` while preserving the selection. The following table summarizes the surface an application developer actually calls.

| Method | Level | Purpose | Guard / Skip behavior |
|---|---|---|---|
| `foldAt(int line)` | Single | Fold the block starting at `line` | No-op if no block starts there |
| `unfoldAt(int line)` | Single | Unfold the block starting at `line` | No-op if not folded |
| `foldBlocks(Iterable<FoldableBlock>)` | Batch | Fold many blocks in one value assignment | Skips already-folded / stale blocks; no assignment if nothing changes |
| `foldImports()` | Batch | Fold every `imports`-type block | Delegates to `foldBlocks` |
| `foldCommentAtLineZero()` | Single | Fold a leading comment block at line 0 | No-op unless block 0 `isComment` |
| `foldOutsideSections(names)` | Batch | Fold everything not overlapping the named sections | Overlap test via `InclusiveRange.overlaps` |

The batch method `foldBlocks` is the performance-conscious primitive: it threads `newCode = newCode.foldedBlock(block)` through a loop and assigns `super.value` **once**, so folding fifty blocks fires a single listener notification rather than fifty. The `identical(newCode, _code)` short-circuit guarantees that a batch which folds nothing produces no assignment at all.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1426-L1546), [code.dart](lib/src/code/code.dart#L590-L637), [inclusive_range.dart](lib/src/util/inclusive_range.dart#L13-L34)

## Fold State Preservation Across Edits

The hard problem is that a fold is defined against *line numbers*, and every edit shifts line numbers. When the user types, `_updateCode` rebuilds a fresh `Code` from the new text and then calls `newCode.foldedAs(_code, changedOldLines: …)`, which delegates the entire re-application to the **`FoldableBlockMatcher`**. The matcher's contract is subtle: it re-adds a folded block to the new code *only if the content the fold hides is unchanged* — even if the block is no longer structurally valid afterward.

```mermaid
flowchart TD
    Start[oldFoldedBlocks] --> Empty{empty?}
    Empty -->|yes| Done[nothing to match]
    Empty -->|no| Scan[scan for firstDiffLineIndex<br/>+ lineCountDelta]
    Scan --> EachLoop[for each old folded block]
    EachLoop --> Before{before diff?}
    Before -->|yes delta 0| AddIfMatch
    Before -->|no delta lineCountDelta| AddIfMatch[_addIfMatch]
    AddIfMatch --> FirstLine{first line all whitespace?}
    FirstLine -->|yes| Drop[drop block]
    FirstLine -->|no| Body[compare body lines to lastLine]
    Body -->|mismatch| Drop
    Body -->|match| SameLine{new block same line<br/>different lineCount?}
    SameLine -->|yes| Drop
    SameLine -->|no| Touched{edit touched hidden content?}
    Touched -->|yes| Drop
    Touched -->|no| Keep[keep block offset by lineCountDelta]
```

Two mechanisms cooperate. The **positional heuristic** computes `firstDiffLineIndex` (the first line that differs) and `lineCountDelta` (net lines inserted/removed); blocks before the diff keep their line numbers, blocks after shift by the delta. The **content check** in `_addIfMatch` then verifies the hidden body lines are byte-identical, and the `changedOldLines` guard (`_editTouchedHiddenContent`) drops a fold whose hidden lines the edit actually replaced. That last guard is what solves the "two identical blocks" ambiguity: without it, deleting one of two textually identical folded blocks would transfer the fold to the survivor that was never folded.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1311-L1320), [foldable_block_matcher.dart](lib/src/folding/foldable_block_matcher.dart#L31-L158), [fold_survives_identical_blocks_test.dart](test/src/folding/fold_survives_identical_blocks_test.dart#L17-L114)

## Selection Preservation: Making Fold/Unfold Inverses

A fold hides characters, so a caret sitting inside the hidden region would be truncated to the fold marker. The controller keeps folding and unfolding **information-theoretically reversible** on the selection by stashing the pre-fold full-text selection in `_selectionHiddenByFold`. `_getValueWithCode` lifts the current visible selection back to full-text coordinates, cuts it against the new hidden ranges, and then tests whether re-recovering the cut selection reproduces the original — if not, the full selection is remembered; otherwise the stash is cleared.

```mermaid
sequenceDiagram
    participant Caller
    participant Ctrl as CodeController
    participant Code as Code/HiddenRanges
    Caller->>Ctrl: foldAt(line)
    Ctrl->>Code: foldedAt(line) -> newCode
    Ctrl->>Code: recoverSelection(value.selection) [full coords]
    Ctrl->>Code: newCode.hiddenRanges.cutSelection(full)
    Note over Ctrl: if recover(cut) != full -> stash full<br/>else clear stash
    Ctrl-->>Caller: super.value = visibleText + cutSelection
```

The same care appears in the edit path: `_editStartAffinity` chooses `TextAffinity.upstream` when an edit removes the first visible character after a folded block's hidden range, so the block's body survives a replacement (e.g. typing `} else {` over the closer) instead of being silently swallowed. Undo/redo takes a parallel route — `applyHistoryRecord` calls `foldedAs` without `changedOldLines` and lets the history record's own selection supersede any fold-truncated one.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L182-L187), [code_controller.dart](lib/src/code_field/code_controller.dart#L1479-L1502), [code.dart](lib/src/code/code.dart#L547-L588), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L316-L352), [code_controller.dart](lib/src/code_field/code_controller.dart#L1043-L1055)

## Programmatic Triggers: Gutter Toggle & Search Reveal

Two subsystems drive folding programmatically without the application wiring anything up. The **gutter** hit-tests pointer-down events, maps the tapped y-position to a *document* line via `hiddenLineRanges.visibleLineNumbers`, and calls `_toggleFold`, which unfolds if the line is already folded and folds otherwise — checking `foldedBlocks` before `foldableBlocks` so the chevron direction and the action always agree. **Search navigation** does the inverse: before moving the caret to a match, `_expandFoldedBlocksIfNeed` builds a `union`-type `FoldableBlock` spanning the match and calls `unfoldAt` on every folded block that `overlaps` it, guaranteeing a search result is never left hidden.

Sources: [code_gutter.dart](lib/src/gutter/code_gutter.dart#L531-L607), [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L136-L163)

## Correctness Guarantees & Edge Cases

The subsystem encodes several hard-won invariants worth knowing before you extend it. `foldableBlockToHiddenRange` keeps the block's **first line visible** and, for a closing last line, ends the range at the *start* of that line so the closer stays on screen (`parsers: [` folds to `parsers: [  ],` rather than a dangling bracket). When the closing line also *opens* the next block (`}void main(){`), `_startsAnotherFoldableBlock` forces the closer onto its own row so the following block keeps its line number and fold toggle. `HiddenRanges` asserts on construction that ranges are sorted, merged, and **non-adjacent**, because a run of touching ranges would collapse to one visible position and make `recoverPosition`'s affinity choice ambiguous. Finally, `_copyWithFolding` reuses the previous `visibleText`/`visibleHighlighted` when the merged ranges are unchanged — the common case of editing a document with nothing folded — avoiding a second full highlight-tree cut per keystroke.

| Concern | Mechanism | Guarantee |
|---|---|---|
| Closer visibility | End range at start of closing line | Folded block never looks like broken code |
| Adjacent blocks | `_startsAnotherFoldableBlock` row split | Next block keeps its gutter toggle |
| Identical blocks | `changedOldLines` / `_editTouchedHiddenContent` | Fold never transfers to an untouched twin |
| Range integrity | `HiddenRanges` non-adjacent assertion | Unambiguous caret recovery |
| Perf (nothing folded) | `visibleUnchanged` reuse in `_copyWithFolding` | No redundant highlight cut |

Sources: [code.dart](lib/src/code/code.dart#L639-L739), [code.dart](lib/src/code/code.dart#L769-L806), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L21-L57)

## Where to Go Next

To understand how blocks are initially parsed from the highlight tree (the input to everything on this page), continue to [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers). For the offset-mapping math that `cutPosition`/`recoverPosition` rely on, and how named sections and read-only regions share the same hidden-range machinery, read [Named Sections, Read-Only Regions & Hidden Ranges](14-named-sections-read-only-regions-and-hidden-ranges) and [Document State & Offset Mapping](10-document-state-and-offset-mapping). To see how fold-truncated selections interact with the undo stack, follow [Undo/Redo History & Text Editing Lifecycle](18-undo-redo-history-and-text-editing-lifecycle).