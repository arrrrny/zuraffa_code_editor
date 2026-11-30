The search subsystem is a self-contained module under `lib/src/search` that provides pattern matching, match navigation, and result highlighting for the code editor. Its design is deliberately **decoupled from rendering**: a family of interchangeable `SearchStrategy` implementations turns a query into a flat list of offset pairs, while separate controllers manage the search panel lifecycle, settings, and match traversal. This page dissects that architecture — the strategy pattern at its core, the controller topology that surrounds it, and the two distinct rendering paths (the native `re_editor` renderer and the `TextField`-based renderer) that consume its output. Understanding these boundaries is essential before extending search behavior or debugging offset-related issues.

Sources: [controller.dart](lib/src/search/controller.dart#L1-L128), [abstract.dart](lib/src/search/strategies/abstract.dart#L1-L7)

## The Strategy Pattern: Three Matching Algorithms
The heart of the subsystem is a minimal abstraction: `SearchStrategy` declares a single method, `searchPlain(String text, {required SearchSettings settings})`, that returns a `SearchResult`. Every concrete strategy honors this contract, so the caller never branches on *how* matching happens — only on *which* strategy to instantiate. This is a textbook **Strategy pattern**, and it keeps the three algorithms (case-sensitive plain, case-insensitive plain, and regular expression) completely isolated from one another and from the UI.

The selection logic lives in `CodeSearchController.getSearchStrategy`, a pure decision function that maps a `SearchSettings` value to a concrete strategy. The precedence is strict: a regexp flag wins first, then case sensitivity, with case-insensitive plain as the default fallback. Because this method is `@visibleForTesting`, the mapping is directly unit-testable without any widget or controller state.

| Strategy Class | Condition | Mechanism | Notable Behavior |
|---|---|---|---|
| `RegExpSearchStrategy` | `settings.isRegExp == true` | `RegExp(pattern, multiLine: true, caseSensitive: ...)` | Filters out zero-width matches; returns `SearchResult.empty` on any `Exception` (invalid pattern) |
| `PlainCaseSensitiveSearchStrategy` | `isRegExp == false && isCaseSensitive == true` | `pattern.allMatches(text)` | Direct substring scan, offsets preserved verbatim |
| `PlainCaseInsensitiveSearchStrategy` | default | lowercases both text and pattern, then `allMatches` | Case folding via `toLowerCase()` before matching |

A subtle but important detail distinguishes the regexp strategy from the plain ones: it explicitly discards matches where `match.start == match.end`, preventing zero-width regex matches (e.g. from patterns like `.*`) from polluting the result set. The plain strategies do not need this guard because a non-empty literal pattern always produces non-empty matches. All three strategies share the same output type — a `SearchResult` wrapping an ordered `List<SearchMatch>`, where each `SearchMatch` is an `Equatable` pair of `start`/`end` integer offsets. Both `SearchResult` and `SearchMatch` implement value equality, which is what allows the controller to short-circuit redundant recomputation.

Sources: [abstract.dart](lib/src/search/strategies/abstract.dart#L1-L7), [controller.dart](lib/src/search/controller.dart#L117-L128), [regexp.dart](lib/src/search/strategies/regexp.dart#L6-L26), [plain_case_sensitive.dart](lib/src/search/strategies/plain_case_sensitive.dart#L6-L16), [plain_case_insensitive.dart](lib/src/search/strategies/plain_case_insensitive.dart#L6-L18), [match.dart](lib/src/search/match.dart#L1-L11), [result.dart](lib/src/search/result.dart#L1-L14)

## Data Model: Settings, Matches, and Results
Three small immutable value types form the vocabulary of the subsystem. `SearchSettings` bundles the query `pattern` together with two booleans — `isCaseSensitive` and `isRegExp` — and exposes a `copyWith` for fluent updates plus an `empty` constant. `SearchMatch` is a `start`/`end` offset pair, and `SearchResult` is a list of those matches with an `empty` constant. All three extend `Equatable`, so structural equality is free; this is the mechanism the controllers rely on to detect "nothing actually changed" and skip work.

`SearchSettingsController` is a `ValueNotifier<SearchSettings>` that owns the live pattern via a `TextEditingController`. Every keystroke in the pattern field flows through `_onPatternControllerChanged`, which rebuilds the settings value; the two toggles (`toggleCaseSensitivity`, `toggleIsRegExp`) flip their respective flags. Because it is a `ValueNotifier`, anything listening — the settings widget, and critically the `CodeController`'s search-result updater — is notified of every change.

Sources: [settings.dart](lib/src/search/settings.dart#L1-L34), [settings_controller.dart](lib/src/search/settings_controller.dart#L10-L34), [match.dart](lib/src/search/match.dart#L1-L11), [result.dart](lib/src/search/result.dart#L1-L14)

## Controller Topology
The subsystem is coordinated by three cooperating controllers, each with a single responsibility. The diagram below shows how they relate and how the `CodeController` sits at the center, consuming their outputs.

```mermaid
graph TD
    CSC["CodeSearchController<br/>(ChangeNotifier)"]
    SSC["SearchSettingsController<br/>(ValueNotifier&lt;SearchSettings&gt;)"]
    SNC["SearchNavigationController<br/>(ValueNotifier&lt;SearchNavigationState&gt;)"]
    CC["CodeController"]
    STRAT["SearchStrategy<br/>(3 implementations)"]

    CSC -->|owns| SSC
    CSC -->|owns| SNC
    CSC -->|getSearchStrategy| STRAT
    STRAT -->|SearchResult| CC
    CC -->|fullSearchResult| SNC
    SSC -->|settings changes| CC
    CSC -->|show/hide| CC
    SNC -->|selection + index| CC
```

**`CodeSearchController`** is the public entry point. It exposes `shouldShow`, owns the `SearchSettingsController` and `SearchNavigationController`, and holds the two `FocusNode`s that govern the interaction (the pattern field and the code field). Its `search` and `searchText` methods run the selected strategy; its `_hidingTimerCallback` implements a debounced auto-hide that dismisses the panel only when *neither* the pattern field nor the code field holds focus across a full one-second tick. This focus-juggling is why the controller tracks `_focusChangesWithinTimeFrame` — transient focus shifts during navigation must not trigger a hide.

**`SearchNavigationController`** listens to the `CodeController` and keeps a `SearchNavigationState` (current match index + total count) in sync with `fullSearchResult`. It is the component that actually moves the caret: `moveNext`/`movePrevious` cycle the index modulo the match count and then call `_moveSelectionToCurrentMatch`, which expands any folded blocks overlapping the match and sets the controller's selection.

**`SearchSettingsController`** (described above) is the reactive store for the query itself.

Sources: [controller.dart](lib/src/search/controller.dart#L24-L182), [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L26-L170), [search_navigation_state.dart](lib/src/search/search_navigation_state.dart#L1-L27), [settings_controller.dart](lib/src/search/settings_controller.dart#L10-L34)

## Search Execution and Result Propagation
Search does not run continuously; it is **event-driven**. The `CodeController` registers `_updateSearchResult` as a listener on three sources — itself (text edits), the settings controller (pattern/flag changes), and the search controller (panel show/hide). Whenever any fires, `_updateSearchResult` calls `searchController.search(code, settings: ...)`, compares the fresh result against the cached `fullSearchResult` by value equality, and only assigns plus `notifyListeners()` when it genuinely differs. This equality gate is the first of several caching layers that keep the quadratic-ish highlight work off the hot path.

The `search` method itself is guarded: it returns `SearchResult.empty` if the panel is hidden or the pattern is empty, otherwise it delegates to the strategy. A sibling method, `searchText(String text, ...)`, exists specifically for the `re_editor` rendering path — it searches arbitrary visible text rather than the code's own full text, a distinction that becomes critical when folds are involved.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L408-L450), [controller.dart](lib/src/search/controller.dart#L84-L115)

## Navigation, Fold Expansion, and Offset Mapping
Navigation is where search meets the document model, and it is the most offset-sensitive part of the subsystem. When the navigation controller advances to a match, `_moveSelectionToCurrentMatch` first calls `_expandFoldedBlocksIfNeed`, which converts the match's character offsets into line indices, builds a `FoldableBlock` spanning them, and unfolds every folded block that `overlaps` that range — ensuring the matched text is actually visible before the caret lands on it.

The offset translation in both directions is handled by `HiddenRanges`. Because matches are computed against the code's full text but selection and rendering operate on *visible* text, the controller uses `recoverPosition`/`recoverSelection` to map visible offsets back to full-text offsets when locating the nearest match, and `cutSelection`/`cutSearchResult` to map full-text match offsets forward into visible-text offsets for rendering. `_getNextOrFirstMatchIndex` uses this to find the first match at or after the current caret, wrapping to the last match if none is ahead.

The "nearest match" logic also defines the **editing mode**: when the text changes (`_wasEdited`), `_createValue` resets the current index rather than snapping to a match, so typing a new query does not yank the caret around. The `SearchNavigationState` supports this via `resetCurrentMatchIndex`, which clears the index while preserving the total count.

Sources: [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L50-L163), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L340-L365), [search_navigation_state.dart](lib/src/search/search_navigation_state.dart#L12-L26)

## Two Rendering Paths: Native Renderer vs. re_editor
The same search results feed two entirely different rendering pipelines, and the way each consumes offsets is a study in contrasts. The table below summarizes the divergence.

| Aspect | Native renderer (`CodeField`) | re_editor renderer (`CodeFieldRe`) |
|---|---|---|
| Search entry point | `searchController.search(code, ...)` → `fullSearchResult` | `searchController.searchText(visible, ...)` |
| Text searched | Code's full text | The *visible* text the editor shows |
| Offset handling | `hiddenRanges.cutSearchResult` maps to visible offsets | `LinePositionMapper` converts offsets to line/column pairs |
| Highlight mechanism | `SearchResultHighlightedBuilder` slices `TextSpan`s | `CodeFindValue`/`CodeFindResult` fed to re_editor's find controller |
| Fold safety | Fold markers suppressed while matches present | Matches computed on visible text so folds cannot shift them |

In the **native path**, `buildTextSpan` cuts the full result against hidden ranges, then `SearchResultHighlightedBuilder` walks the `TextSpan` tree, slicing text at each match boundary (stored as a flat ascending list of `[start, end, start, end, ...]`) and applying either a yellow `matchBackgroundColor` or an orange `currentMatchBackgroundColor` for the active match. A span cache keyed on `(code, style, theme, language, visibleSearchResult, currentMatchIndex)` avoids rebuilding when nothing relevant changed — and the key deliberately uses the current *index* rather than the whole navigation state object, since the state has no value equality.

In the **re_editor path**, `_updateFindMatches` runs `searchText` on the visible text and translates each offset match into a `CodeLineSelection` (line/column) via `LinePositionMapper`, then packages everything into a `CodeFindValue` that re_editor's own find controller renders. This design means a folded block can never shift a match off its text, because matching happens on exactly the text the editor displays.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1565-L1610), [search_result_highlighted_builder.dart](lib/src/code_field/search_result_highlighted_builder.dart#L15-L151), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L327-L375), [controller.dart](lib/src/search/controller.dart#L103-L115)

## Widget Layer and Panel Lifecycle
The visible search panel is a thin, composable widget tree. `SearchWidget` is an `AnimatedBuilder` on the search controller that lays out three regions inside a `FocusRedirector`: the `SearchSettingsWidget` (pattern field plus `Aa`/`.*` toggle buttons), the `SearchNavigationWidget` (up/down arrows and a `current / total` label), and a close button. `FocusRedirector` wraps the row in an invisible `InkWell` that re-requests focus on the pattern node on any tap, preventing accidental focus loss when the user misclicks.

The panel is mounted as an `OverlayEntry` by the `CodeField` in `_onSearchControllerChange`: when `shouldShow` becomes true it inserts the overlay, and when false it removes and nulls it. The `SearchNavigationWidget` only renders the arrow buttons when `totalMatchCount > 0`, and computes its label as `(currentMatchIndex ?? -1) + 1`, so an unset index reads as `0 / N`.

Sources: [search_widget.dart](lib/src/search/widget/search_widget.dart#L10-L58), [focus_rediretor.dart](lib/src/search/widget/focus_rediretor.dart#L8-L29), [search_settings_widget.dart](lib/src/search/widget/search_settings_widget.dart#L7-L74), [search_navigation_widget.dart](lib/src/search/widget/search_navigation_widget.dart#L7-L50), [code_field.dart](lib/src/code_field/code_field.dart#L1385-L1420)

## Keyboard Interaction and Auto-Hide
The pattern field's `FocusNode` is created with an `onKeyEvent` handler, `_onkey`, that centralizes keyboard behavior: Ctrl+F is swallowed (keeping focus in place), Enter triggers `_onEnterKeyPressed` (which focuses the code field, advances to the next match, then returns focus to the pattern field after a zero-delay), and Escape hides the panel and returns focus to the code field. This focus dance is why the settings widget uses a multi-line `TextField` with `maxLines: null` — it lets the controller catch Enter as a raw key event rather than through `onSubmitted`, which would otherwise double-fire the Enter key on the newly focused code field.

Auto-hide is handled by a periodic one-second timer started in `showSearch`. On each tick, `_hidingTimerCallback` checks whether any focus change occurred during the interval; if not, and both the pattern node and code field lack focus, it hides the panel. This debounce is what allows the brief focus handoff during navigation to occur without collapsing the panel.

Sources: [controller.dart](lib/src/search/controller.dart#L54-L182), [search_settings_widget.dart](lib/src/search/widget/search_settings_widget.dart#L29-L45)

## Testing and Extension Points
The subsystem is thoroughly unit-tested, with dedicated suites for each strategy, the settings model and widget, navigation state, focus behavior, and the highlighted-builder output. The architecture is intentionally open for extension: adding a new matching mode means implementing `SearchStrategy` and adding one branch to `getSearchStrategy`, with no changes to controllers, widgets, or rendering. The `@visibleForTesting` annotations on `getSearchStrategy`, the highlight color constants, and `hideSearch` signal the seams the maintainers consider stable contracts for testing.

Sources: [get_search_strategy_test.dart](test/src/search/get_search_strategy_test.dart#L1-L1), [search_result_highlighted_builder_test.dart](test/src/search/search_result_highlighted_builder_test.dart#L1-L1), [controller.dart](lib/src/search/controller.dart#L67-L128)

## Where to Go Next
Having mapped the search internals, continue with the rendering pipeline that consumes these results in [Span Building & Render Caching](11-span-building-and-render-caching), or explore the offset-mapping foundations in [Document State & Offset Mapping](10-document-state-and-offset-mapping). For the user-facing side of search, see [Find & Search Navigation](5-find-and-search-navigation), and for how folds interact with matches, consult [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers).