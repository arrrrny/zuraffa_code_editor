The editor ships a **find panel** that searches the whole document, walks you through the matches one by one, and paints every hit inside the code. This page covers the user-visible behaviour and the small set of objects that produce it: how the panel opens, what the two toggles do, how the match counter advances, and what happens when the document is folded or edited mid-search. Nothing here requires prior knowledge of the rendering pipeline — the deep mechanics live in [Search Architecture & Strategies](17-search-architecture-and-strategies).

## Opening the Find Panel

Find is bound to **Control-F** on Windows/Linux and **Command-F** on macOS; both bindings map to the same `SearchIntent`, which the `SearchAction` resolves by calling `controller.showSearch()`. Because the binding lives in the shared shortcut table, it works identically under both renderers. The panel is not part of the widget tree you build — it is an `OverlayEntry` that the code field inserts at the bottom-right of the editor while the search controller reports `shouldShow == true`, and removes the moment it reports false.

Sources: [shortcuts.dart](lib/src/code_field/shortcuts.dart#L74-L78), [search.dart](lib/src/code_field/actions/search.dart#L5-L20), [code_field.dart](lib/src/code_field/code_field.dart#L1385-L1398)

```dart
// 1. Press Ctrl-F (Cmd-F on macOS) inside the editor.
// 2. The panel appears; focus moves to the pattern field automatically.
controller.showSearch();          // same thing, from code

// 3. Type a pattern — matches highlight as you type.
controller.searchController
    .settingsController.value =
    const SearchSettings(
  isCaseSensitive: false,
  isRegExp: false,
  pattern: 'class',
);

// 4. Step through hits. The counter in the panel reads "2 / 7".
controller.searchController.navigationController.moveNext();
controller.searchController.navigationController.movePrevious();
```

Sources: [controller.dart](lib/src/search/controller.dart#L54-L65), [settings.dart](lib/src/search/settings.dart#L3-L18), [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L42-L48)

The search subsystem hangs off the code controller as one public field, `searchController`, which itself owns the two controllers you actually touch: `settingsController` (what to look for) and `navigationController` (where you are in the results). Keeping them nested under one object is why a single `showSearch()` call is enough to make the whole feature live.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L243-L253)

## Anatomy of the Panel

The panel is one row with four regions, and each region is a small widget driven by its own controller. The `FocusRedirector` wrapper exists for a practical reason: a stray click anywhere in the panel returns focus to the pattern field instead of letting the editor steal it, which would otherwise dismiss the panel mid-typing.

| Region | Widget | Controller | What it does |
| --- | --- | --- | --- |
| Pattern field | `SearchSettingsWidget` (text field) | `SearchSettingsController.patternController` | Holds the text to find; hint text is `Search…` |
| `Aa` toggle | `SearchSettingsWidget` | `SearchSettingsController` | Toggles case sensitivity |
| `.*` toggle | `SearchSettingsWidget` | `SearchSettingsController` | Toggles regular-expression mode |
| Up / down arrows + `n / m` | `SearchNavigationWidget` | `SearchNavigationController` | Moves between matches, shows the counter |
| ✕ | `InkWell` in `SearchWidget` | `CodeSearchController` | Closes the panel and returns focus to the code |

Sources: [search_widget.dart](lib/src/search/widget/search_widget.dart#L16-L57), [search_settings_widget.dart](lib/src/search/widget/search_settings_widget.dart#L22-L68), [search_navigation_widget.dart](lib/src/search/widget/search_navigation_widget.dart#L16-L49), [focus_rediretor.dart](lib/src/search/widget/focus_rediretor.dart#L1-L29)

```mermaid
flowchart TD
    A["Ctrl-F / Cmd-F"] --> B["SearchIntent"]
    B --> C["SearchAction.invoke"]
    C --> D["CodeSearchController.showSearch()"]
    D --> E["shouldShow = true<br/>notifyListeners()"]
    E --> F["CodeField inserts OverlayEntry"]
    F --> G["SearchWidget"]
    G --> H["SearchSettingsWidget<br/>(pattern + Aa + .*)"]
    G --> I["SearchNavigationWidget<br/>(arrows + n/m)"]
    G --> J["Close button"]
    H -->|"pattern / toggles change"| K["SearchSettingsController"]
    K -->|"notify"| L["CodeController._updateSearchResult"]
    L --> M["fullSearchResult"]
    M --> N["SearchNavigationController<br/>currentMatchIndex"]
    N --> O["selection moves +<br/>span repaints"]
```

Sources: [search.dart](lib/src/code_field/actions/search.dart#L9-L20), [controller.dart](lib/src/search/controller.dart#L54-L65), [code_controller.dart](lib/src/code_field/code_controller.dart#L438-L450), [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L69-L81)

## The Two Toggles and the Three Strategies

`SearchSettings` is a three-field value object — `pattern`, `isCaseSensitive`, `isRegExp` — and the choice of two booleans selects one of exactly three search strategies. This is the whole decision table; there is no fourth combination to worry about, because case sensitivity is meaningless without a pattern and is folded into the regexp branch when regexp mode is on.

| `isRegExp` | `isCaseSensitive` | Strategy class | Behaviour |
| --- | --- | --- | --- |
| false | false | `PlainCaseInsensitiveSearchStrategy` | Lowercases both text and pattern, then finds all occurrences |
| false | true | `PlainCaseSensitiveSearchStrategy` | Finds all occurrences verbatim |
| true | either | `RegExpSearchStrategy` | Compiles the pattern with `multiLine: true`; invalid patterns yield an empty result instead of throwing |

Sources: [controller.dart](lib/src/search/controller.dart#L117-L128), [plain_case_insensitive.dart](lib/src/search/strategies/plain_case_insensitive.dart#L6-L17), [plain_case_sensitive.dart](lib/src/search/strategies/plain_case_sensitive.dart#L6-L15), [regexp.dart](lib/src/search/strategies/regexp.dart#L6-L25)

Two details beginners usually trip over. First, a regexp that can match the empty string is filtered out — zero-length matches are dropped, so `a*` never produces a match at every character. Second, a syntactically broken pattern is not an error state: the panel simply reports no matches until you fix the expression. Toggling either button re-focuses the pattern field, so you can keep typing immediately after a toggle.

Sources: [regexp.dart](lib/src/search/strategies/regexp.dart#L16-L24), [search_settings_widget.dart](lib/src/search/widget/search_settings_widget.dart#L49-L62)

## How Matches Reach the Screen

The code controller recomputes the result whenever anything relevant changes — the document text, the settings, or the panel being shown or hidden all call the same `_updateSearchResult`, which stores the outcome in `fullSearchResult` and notifies listeners only when the result actually differs. The search itself is deliberately conservative: while the panel is hidden, or while the pattern is empty, the result is `SearchResult.empty`, so a closed panel costs nothing.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L408-L413), [code_controller.dart](lib/src/code_field/code_controller.dart#L438-L450), [controller.dart](lib/src/search/controller.dart#L88-L101)

A match is just a pair of offsets — `SearchMatch(start, end)` — and `SearchResult` is a list of them sorted by start position, with folds and hidden sections already excluded. That is the value that gets handed to the highlighter, and because `SearchResult` implements value equality, an unchanged result short-circuits the rebuild.

Sources: [match.dart](lib/src/search/match.dart#L3-L11), [result.dart](lib/src/search/result.dart#L5-L14), [controller.dart](lib/src/search/controller.dart#L84-L87)

Painting is a separate pass: `SearchResultHighlightedBuilder` walks the already-built text spans and slices them at each match boundary, applying a background colour to matched runs. All matches share one colour; the match you are currently on gets a second, stronger colour, which is how you tell "the hit I am editing" from "a hit".

| Visual state | Colour constant | Meaning |
| --- | --- | --- |
| Ordinary match | `matchBackgroundColor` (yellow) | Any hit that is not current |
| Current match | `currentMatchBackgroundColor` (orange) | The hit `currentMatchIndex` points at |
| Text on a match | `searchTextColor` (black) | Applied to both, for contrast |

Sources: [search_result_highlighted_builder.dart](lib/src/code_field/search_result_highlighted_builder.dart#L6-L13), [search_result_highlighted_builder.dart](lib/src/code_field/search_result_highlighted_builder.dart#L69-L90)

## Moving Between Matches

Navigation is a circular walk over the match list. `moveNext()` and `movePrevious()` apply `+1` / `-1` modulo the total count, so the last match steps to the first and vice versa — there is no disabled arrow at either end. Each move also assigns the match's offsets to the controller's `selection`, which is what makes the editor scroll the current hit into view.

Sources: [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L50-L67), [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L124-L134)

When there is no remembered current index — the panel just opened, or the text was edited since the last move — the controller picks the first match that starts at or after the caret, falling back to the last match if the caret is past all of them. This is why opening Find with the caret in the middle of the file starts you at the nearest hit below rather than at the top of the document.

Sources: [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L102-L122)

| Key | Where it is handled | Effect |
| --- | --- | --- |
| `Enter` | Pattern field's focus node | Moves to the next match, then returns focus to the pattern field |
| `Enter` (again, in the code) | `CodeController.onEnterKeyAction` | Moves to the next match if the selection is exactly the current match; otherwise inserts a newline |
| `Escape` | Pattern field's focus node | Closes the panel and returns focus to the code |
| `Ctrl-F` / `Cmd-F` | Pattern field and code field | Swallowed, so the browser or the editor does not open a second find UI |

Sources: [controller.dart](lib/src/search/controller.dart#L130-L157), [code_controller.dart](lib/src/code_field/code_controller.dart#L698-L713), [code_controller.dart](lib/src/code_field/code_controller.dart#L668-L672)

The `Enter` path deliberately bounces focus to the code field and back through a zero-delay future; the guard after the `await` exists so that closing the editor inside that gap cannot touch a disposed controller.

Sources: [controller.dart](lib/src/search/controller.dart#L149-L157), [controller.dart](lib/src/search/controller.dart#L43-L45)

## Editing, Folding, and Hidden Regions

Search results are computed against the **full** document text, while the editor draws the **visible** text. Two mechanisms reconcile the two. On the way to the screen, `HiddenRanges.cutSearchResult` rewrites every match offset into visible-text coordinates, so a folded block or a hidden named section cannot leave a highlight floating over the wrong characters. On the way to a match, `_expandFoldedBlocksIfNeed` unfolds any block that overlaps the match before selecting it, so navigating to a hit inside a collapsed block reveals it instead of selecting invisible text.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1565-L1567), [hidden_ranges.dart](lib/src/hidden_ranges/hidden_ranges.dart#L354-L365), [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L136-L157)

Editing the document while the panel is open is a first-class case rather than a glitch. The navigation controller notices that the text changed, keeps the (still populated) result, but **forgets the current index** and shows the new total; the next `moveNext()` recomputes the index from the caret. The visible consequence is that the counter drops its "current" number right after you type, then reacquires it on the next arrow press.

Sources: [search_navigation_controller.dart](lib/src/search/search_navigation_controller.dart#L69-L100), [search_navigation_state.dart](lib/src/search/search_navigation_state.dart#L22-L26), [search_navigation_after_edit_test.dart](test/src/search/search_navigation_after_edit_test.dart#L36-L58)

## When the Panel Closes Itself

You do not have to press Escape. A one-second timer watches focus: if neither the pattern field nor the code field held focus during the whole last tick, the panel hides itself without stealing focus back. A counter of focus changes inside the tick suppresses the check, which is what allows the brief focus hop that navigation performs without collapsing the panel.

Sources: [controller.dart](lib/src/search/controller.dart#L19-L19), [controller.dart](lib/src/search/controller.dart#L164-L182)

## Renderer Differences and the Web

Under the default `re_editor` renderer the matches are handed to the editor's own find controller as line/column pairs, computed from the visible text via `searchText`, so the editor scrolls and selects natively while the package remains the single source of truth for what matches. Under the text-field renderer the same `SearchResult` is painted by the span builder described above. Either way you drive the feature through the same `searchController` API.

Sources: [code_field_re.dart](lib/src/code_field/code_field_re.dart#L327-L375), [controller.dart](lib/src/search/controller.dart#L103-L115)

On the web the browser's own find bar would otherwise appear on Ctrl-F, so the package exports `disableBuiltInSearchIfWeb()`, which installs a `keydown` listener that calls `preventDefault()` for Ctrl/Cmd-F and F3. Call it once at startup on web builds only.

Sources: [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L30-L44), [zuraffa_code_editor.dart](lib/zuraffa_code_editor.dart#L21-L22)

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Panel never appears | `highlightEnabled` is unrelated; check the shortcut reached the field | Focus the editor first, then press Ctrl/Cmd-F, or call `controller.showSearch()` |
| Counter reads `0 / 0` | Empty pattern, hidden panel, or an invalid regexp | Type a pattern; fix the expression — a broken regexp returns an empty result rather than an error |
| Highlights appear on the wrong text | Only possible if offsets bypass `cutSearchResult` | Use the built-in renderers; do not build spans from `fullSearchResult` yourself |
| Match is hidden inside a collapsed block | Should not happen — blocks are unfolded on navigation | If it does, check that `moveNext`/`movePrevious` is the path you used |
| Panel vanishes while typing | Focus left both fields for a full tick | Click inside the panel; `FocusRedirector` returns focus to the pattern field |
| Browser find bar opens over the editor (web) | The JS workaround was not installed | Call `disableBuiltInSearchIfWeb()` at startup |

Sources: [controller.dart](lib/src/search/controller.dart#L88-L101), [regexp.dart](lib/src/search/strategies/regexp.dart#L22-L24), [code_controller.dart](lib/src/code_field/code_controller.dart#L1565-L1567), [focus_rediretor.dart](lib/src/search/widget/focus_rediretor.dart#L18-L28), [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L42-L44)

## Where to Go Next

The user-facing surface is now covered; the internals behind the three strategies, the offset mapping, and the span-slicing pass are documented in [Search Architecture & Strategies](17-search-architecture-and-strategies). If folds and hidden named sections are part of your editor setup, read [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers) and [Named Sections, Read-Only Regions & Hidden Ranges](14-named-sections-read-only-regions-and-hidden-ranges) to see how the ranges that search must respect are produced. For the other key bindings that sit alongside Ctrl-F, see [Keyboard Shortcuts & Code Modifiers](4-keyboard-shortcuts-and-code-modifiers), and for the coordinate systems that make offset conversion work, see [Document State & Offset Mapping](10-document-state-and-offset-mapping).