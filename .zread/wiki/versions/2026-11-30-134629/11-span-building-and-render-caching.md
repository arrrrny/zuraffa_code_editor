This page dissects the two-stage pipeline that turns a parsed, folded, and highlighted document into the `TextSpan` tree Flutter paints — and the single-entry cache that keeps that tree from being rebuilt on every `EditableText` rebuild. It is written for developers who already understand the [Dual-Renderer Architecture](9-dual-renderer-architecture-re_editor-vs-textfield) and the [Document State & Offset Mapping](10-document-state-and-offset-mapping), and who need to reason about *why* an unchanged document does no work, *what* invalidates the cache, and *where* the correctness hazards live. The scope is deliberately narrow: `SpanBuilder`, `SearchResultHighlightedBuilder`, and `CodeController.buildTextSpan` — nothing about parsing, folding internals, or the `re_editor` path, each of which has its own page.

## Where Span Building Sits in the Render Pipeline

`EditableText` does not cache its own text. On **every rebuild** — selection change, focus change, scroll notification, or any ancestor rebuild — it calls `TextEditingController.buildTextSpan`, which `CodeController` overrides. That single override is the seam where all span construction and all caching happens. The override first peels off the IME composing case, then computes a cache key, and only on a miss does it walk the highlight tree (first pass) and flatten search matches (second pass).

```mermaid
flowchart TD
    A["EditableText rebuild"] --> B["CodeController.buildTextSpan"]
    B --> C{"hasActiveComposition?"}
    C -- yes --> D["super.buildTextSpan<br/>(composing-aware, never cached)"]
    C -- no --> E["cut fullSearchResult against<br/>Code.hiddenRanges"]
    E --> F["Build _SpanCacheKey<br/>(code, style, theme, language,<br/>searchResult, currentMatchIndex)"]
    F --> G{"key == _spanCacheKey?"}
    G -- hit --> H["return _cachedTextSpan<br/>(identical object)"]
    G -- miss --> I["SpanBuilder.build()<br/>or plain TextSpan"]
    I --> J["SearchResultHighlightedBuilder.build()<br/>flatten matches"]
    J --> K["store key + span<br/>return span"]
```

The critical structural fact is that the cache wraps *both* passes. The first pass (`SpanBuilder`) allocates a parallel `TextSpan` tree for every node in the parsed highlight tree; the second pass (`SearchResultHighlightedBuilder`) re-walks that tree and allocates new leaves whenever a search is active. A scroll notification that rebuilds `EditableText` re-parses nothing but, without the cache, would re-walk and re-allocate the entire tree for an unchanged document.
Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1548-L1613)

## First Pass — SpanBuilder: Highlight Tree to TextSpan

`SpanBuilder.build()` is the translation layer from the `highlight` package's `Node` tree (produced at parse time and stored on `Code.visibleHighlighted`) into Flutter's `TextSpan` tree. It is a pure allocation walk: it reads `code.visibleHighlighted`, and if that is `null` (no language, or nothing parsed) it falls back to `_buildPlain`, which emits the visible text directly. When a tree exists, `_buildList` maps each `Node` through `_buildNode`, which resolves the node's style from the theme by `className`, recurses into children carrying the resolved style as the ancestor, and copies the node's `value` into a `TextSpan`.

The single mutable cursor during the walk is `_visibleLineIndex`. `_updateLineIndex` advances it by the newline count of each node's own value (clamped to the last line), so at any point in the walk the builder knows which visible line it is emitting. That counter is what makes the two rendering-only concerns below possible without ever touching the editing buffer.

```mermaid
flowchart LR
    subgraph Code
      VH["visibleHighlighted<br/>(Node tree)"]
      VT["visibleText"]
      FB["foldedBlocks"]
      HL["hiddenLineRanges"]
      VSN["visibleSectionNames"]
    end
    VH -->|"walk nodes"| SB["SpanBuilder"]
    FB -->|"kept-line indexes"| SB
    HL -->|"cutLineIndexIfVisible"| SB
    VSN -->|"pale read-only?"| SB
    SB -->|"TextSpan tree"| SRHB["SearchResultHighlightedBuilder"]
```

Two behaviors are spliced in *during* the walk rather than after it, because both depend on knowing the current line as nodes stream past. First, **fold markers**: when a node's value ends in a newline and the line it just terminated is a folded block's kept line, `_markFoldIfKeptLine` splits the node's trailing newline run and inserts a `' …'` marker before it, keeping child spans (already on the following line) behind the marker. Second, **read-only paling**: `_paleIfRequired` halves the alpha of a node's color when the line is read-only, unless visible named sections are active. Both are rendering-only — the marker in particular never enters `Code.visibleText`, because every offset the field maps (caret, selection, gutter numbering) is measured against that buffer.
Sources: [span_builder.dart](lib/src/code_field/span_builder.dart#L53-L84), [span_builder.dart](lib/src/code_field/span_builder.dart#L149-L179), [span_builder.dart](lib/src/code_field/span_builder.dart#L183-L214), [span_builder.dart](lib/src/code_field/span_builder.dart#L239-L251)

### Resolving Folded Kept Lines Once Per Build

The set of kept-line indexes that need a marker is computed once at the top of `build()` by `_foldedKeptLineIndexes`, not per node. For each folded block it asks `hiddenLineRanges.cutLineIndexIfVisible(block.firstLine)`; a block nested inside an already-folded block returns `null` (its kept line is itself hidden) and correctly gets no marker. Resolving this set once is safe precisely because a fold set does not change while a single tree is being walked — the same invariant that lets `_visibleLineIndex` be a plain counter.
Sources: [span_builder.dart](lib/src/code_field/span_builder.dart#L42-L44), [span_builder.dart](lib/src/code_field/span_builder.dart#L216-L237)

## Second Pass — SearchResultHighlightedBuilder

When a search is active, the first-pass tree is not painted directly. `SearchResultHighlightedBuilder` flattens it into a new `TextSpan` list, slicing each leaf's text at match offsets and applying either the match background or the current-match background. Its constructor precomputes `matchIndexes` (start/end pairs) and `highlightedMatchIndex` from the navigation state; `build()` short-circuits and returns the input span untouched when there are no matches, and otherwise visits every leaf and re-emits new leaves via `_processText`.

This pass has two properties the cache depends on. It **never mutates** the tree it is handed — it only reads `span.text` and `span.style`, and every leaf it produces is a fresh `TextSpan` built from `substring`. And it is **one-shot**: its `_spans` list accumulates and its `matchIndexes` is `late final`, so a single instance cannot be `build()`-ed twice without interleaving two trees' leaves. The cache honors this by constructing a brand-new builder on every miss.
Sources: [search_result_highlighted_builder.dart](lib/src/code_field/search_result_highlighted_builder.dart#L92-L110), [search_result_highlighted_builder.dart](lib/src/code_field/search_result_highlighted_builder.dart#L120-L151)

A subtle interaction lives at the boundary between the two passes. Match offsets are cut against `Code.visibleText`, which carries **no** fold marker, so while matches are being sliced out the first pass is told `withFoldEllipsis: false`. Every marker the tree carried would shift each following match off its own text; the marker returns the instant the pattern is cleared.
Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1594-L1608)

## Render Caching — The Single-Entry `_SpanCacheKey`

The cache is one `TextSpan?` field plus one key record, compared field by field — there is no attempt to compare the trees themselves. The key is a Dart **record type**, chosen deliberately so that comparison is the language's own structural `==`, which gives each component exactly the equality semantics it needs: `TextStyle` and `SearchResult` implement value equality, while `Code`, `CodeThemeData`, and `Mode` compare by identity.

| Key component | Source in build | Why it is in the key | Comparison |
| --- | --- | --- | --- |
| `code` | `_code` | text, parse result, folds, and hidden sections all live behind this one identity | identity |
| `style` | `style` param | forwarded into every span as `rootStyle` | `==` (`TextStyle`) |
| `theme` | `CodeTheme.of(context)` | `SpanBuilder` reads `theme.styles[…]` per node | identity (normalised) |
| `language` | `_language` | chooses `SpanBuilder` vs plain `TextSpan` | identity (`Mode`) |
| `searchResult` | `cutSearchResult(fullSearchResult)` | drives the highlight flattening | value (`SearchResult`) |
| `currentMatchIndex` | nav controller value | selects which match is "current" | value (`int?`) |

On a hit the method returns `lastTextSpan = _cachedTextSpan!` — the *same object*, not a copy. On a miss it builds, stores the key and span, and returns. `hasActiveComposition` is handled *before* the key is ever computed, delegating to `super.buildTextSpan` and bypassing the cache entirely, because its output depends on the composing range, which is not a key component.
Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L41-L64), [code_controller.dart](lib/src/code_field/code_controller.dart#L266-L271), [code_controller.dart](lib/src/code_field/code_controller.dart#L1581-L1612)

### Two Non-Obvious Key Decisions

Two components are keyed in a normalized form rather than by the raw object the build reads, and both decisions exist to avoid a cache that silently never hits. The **theme** is keyed as `CodeTheme.of(context)`, not as `_getTheme(context)`: the latter fabricates a fresh `CodeThemeData()` when no `CodeTheme` ancestor exists, and that class implements no `==`, so keying the fabricated object would make every such call a miss — a no-op indistinguishable from having no cache. The **navigation** is keyed by `currentMatchIndex` (an `int?`) rather than by the `SearchNavigationState` object, because that state implements no `==` and the controller hands out a new instance on every result change and every move, which would invalidate on things the tree never shows (total match count, a non-current match's index).
Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1569-L1588), [code_controller.dart](lib/src/code_field/code_controller.dart#L1633-L1635)

### Why `Code` Identity Is a Complete Proxy

The key does not decompose `Code` into text + parse + folds because it does not need to: every mutation path installs a *new* `Code`. All eight `_code =` sites — constructor, language setter, history apply, `_updateCode`, `foldAt`, `unfoldAt`, and the folded-blocks pass — assign a freshly constructed instance, and `Code` declares every field `final` with no setter anywhere. Identity therefore covers text, parse, folds, and hidden sections at once, and it is the cheapest component to compare. An *extra* identity change costs only a missed hit; the failure mode that matters (a missing key component) is a stale render, which is why the spec treats the key list as a correctness contract rather than a tuning knob.
Sources: [code.dart](lib/src/code/code.dart#L36-L45), [code.dart](lib/src/code/code.dart#L152-L168)

## The RenderParagraph `identical` Fast Path

The entire feature leans on one framework mechanism, read from the installed Flutter rather than assumed. `RenderParagraph.text`'s setter switches on `_textPainter.text!.compareTo(value)` and returns immediately on `RenderComparison.identical`, which `InlineSpan.compareTo` returns *only* when the two spans are the same instance. Returning the identical object therefore skips relayout, repaint, semantics update, and the `_disposeSelectableFragments` teardown in the `layout` branch.

```mermaid
flowchart TD
    S["RenderParagraph.text = value"] --> C{"_textPainter.text.compareTo(value)"}
    C -- "identical (same instance)" --> R["return: no work"]
    C -- "metadata" --> M["markNeedsSemanticsUpdate"]
    C -- "paint" --> P["markNeedsPaint"]
    C -- "layout" --> L["markNeedsLayout +<br/>dispose selectable fragments"]
```

This mechanism has two load-bearing consequences. Returning the **same instance** is the whole point — a structurally-equal **copy** would compare as `paint` or `layout` and re-walk the tree, making a copy strictly worse than today in the `layout` case. And it is exactly why an **under-specified key is a rendering bug, not a performance bug**: if the key says "unchanged" while the rendered output changed, `RenderParagraph` returns on `identical` and paints the stale tree with no framework backstop.
Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L48-L52)

## Invalidation Matrix

Every functional requirement reduces to "this input change produces a different object." The table below maps each invalidation trigger to the key component that catches it.

| Trigger | Invalidating component | Notes |
| --- | --- | --- |
| Type a character | `code` (new `Code`) | new text → new parse → new tree |
| Fold / unfold | `code` (new `Code` via `foldedAt`/`unfoldedAt`) | hidden ranges rebuilt |
| Change `style` | `style` (`==`) | forwarded as `rootStyle` |
| Change `CodeTheme` in scope | `theme` (identity) | the case a naive identity key gets wrong |
| Open / navigate / close search | `searchResult` + `currentMatchIndex` | highlight follows nav state |
| Change language | `language` (identity) | switches builder path |
| IME composing active | none — bypasses cache | composing range not in key |
| Selection-only `notifyListeners` | none — **hit** | nothing the span reads changed |

The last two rows are the ones that distinguish a correct cache from a decorative one: a selection change must **hit** (return the same object), and an active composition must **miss by bypass** (never serve a cached composing span).
Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1557-L1563)

## Verification Posture

The test suite pins the cache by its only observable surface — *which instance* comes back — because the feature is otherwise invisible. Each invalidation test is deliberately two-part: a **hit at baseline** first, then the change, because "a different object" is vacuously true of any implementation that caches nothing and would pass even if the cache were deleted. The suite also asserts the structural invariant that a hit returns a tree identical in plain text, leaf count, and per-leaf styles to what a miss builds, and that a second call under an active search does not accumulate leaves (the one-shot builder is reconstructed per miss). The consumer's non-mutation and the builder's one-shot nature are verified rather than assumed.
Sources: [build_text_span_cache_test.dart](test/src/code_field/build_text_span_cache_test.dart#L17-L56)

## What This Page Does Not Cover

The cache sits one level *above* parsing: `_updateCode` still re-parses on every keystroke, and a parse cache is a separate concern with a different risk profile. It also does not touch `EditableText`'s other per-rebuild work, and it does not help the search path allocate less — an active search invalidates on every keystroke in the search field, which is correct and is precisely why `fullSearchResult` is in the key. For how the document state feeding this pipeline is produced and mapped, see [Document State & Offset Mapping](10-document-state-and-offset-mapping); for the fold machinery whose kept lines drive the marker splicing, see [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers); and for the search whose offsets drive the second pass, see [Search Architecture & Strategies](17-search-architecture-and-strategies).