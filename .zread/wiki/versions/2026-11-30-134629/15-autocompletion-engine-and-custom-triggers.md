The autocompletion subsystem turns a raw stream of keystrokes into a ranked list of completions and paints them in a floating popup anchored to the caret. It is built from four cooperating parts: an **`Autocompleter`** that accumulates candidate words from four independent sources, an in-house **trie engine** (`AutoComplete`) that stores and ranks them, a **`PopupController`** that owns the transient UI state of the suggestion list, and a **`CodeField`** overlay that actually draws the popup. On top of this sits the **custom trigger** seam — a public API that lets a host replace the built-in keyword completer with its own callback the moment a chosen string (say `' >> '` or `'@'`) appears before the caret. This page explains how those pieces fit together, how a suggestion is ranked and committed, and how to register and reason about custom triggers.

Sources: [autocompleter.dart](lib/src/autocomplete/autocompleter.dart#L1-L24), [code_controller.dart](lib/src/code_field/code_controller.dart#L197-L240)

## Architecture at a Glance

The engine is deliberately layered so that the *source* of suggestions, the *storage and ranking* of them, the *transient popup state*, and the *rendering* are all separable. The `CodeController` is the conductor: it owns an `Autocompleter`, drives a `PopupController`, and exposes `customAutocompleteTriggers` for hosts. The `CodeField` widget listens to the `PopupController` and inserts or removes an overlay entry, so the popup is always a *view of controller state* rather than something the widget manages on its own.

```mermaid
graph TD
    KT["Keystroke / value change"] --> CC["CodeController.set value"]
    CC --> AS["Autocompleter.getSuggestions(prefix)"]
    CC --> GT["_armedCustomTrigger()"]
    GT -->|"armed"| CB["CustomAutocompleteTrigger.getSuggestions"]
    GT -->|"none"| KW["keyword path (wordToCursor)"]
    AS --> PC["PopupController.show / hide"]
    CB --> PC
    KW --> PC
    PC -->|"ChangeNotifier"| CF["CodeField overlay"]
    CF --> POP["Popup widget (root overlay)"]
    POP -->|"on tap / enter / tab"| ISW["insertSelectedWord()"]
    ISW --> CC
```

The four suggestion sources inside `Autocompleter` — custom words, language keywords, and per-controller indexed document text — are merged and de-duplicated before ranking, while an armed custom trigger *bypasses* that whole path and hands the list straight to the popup. Sources: [autocompleter.dart](lib/src/autocomplete/autocompleter.dart#L142-L153), [code_controller.dart](lib/src/code_field/code_controller.dart#L1350-L1388)

## The Autocompleter: Four Sources, One Ranked List

`Autocompleter` is the accumulator. It holds a `_customAutocomplete`, a `_keywordsAutocomplete`, and a map of per-key `_textAutocompletes`, each backed by its own trie. `getSuggestions(prefix)` unions the suggestions from all of them into a `Set` (which removes duplicates), drops anything on the blacklist, sorts alphabetically, and returns the result. The four sources answer four different questions: *what did the host explicitly add*, *what does the language call keywords*, *what words already appear in the document*, and *what must never be suggested right now*.

| Source | Setter | Populated from | Purpose |
|---|---|---|---|
| Custom words | `setCustomWords(words)` | Host library symbols | Widen *which* words are suggested |
| Keywords | `mode = language` | `Mode.keywords` of the highlight language | Language-level completions |
| Document text | `setText(key, text)` | The live editor text, per controller | Words already typed in this or other fields |
| Blacklist | `blacklist = [...]` | `wordAtCursor` on each change | Suppress the word currently under the caret |

The keyword source is parsed lazily whenever the language changes: `set mode` calls `_parseKeywords`, which accepts `Mode.keywords` as a `String` (whitespace-split), a `Map<String, String>` (each value parsed), or a `Map<String, dynamic>` (keys taken directly). This is what lets the completer stay in lockstep with the highlight language without any extra wiring. Sources: [autocompleter.dart](lib/src/autocomplete/autocompleter.dart#L18-L65), [code_controller.dart](lib/src/code_field/code_controller.dart#L490-L497)

### Incremental Word Indexing

The document-text source is the performance-critical one. Rather than re-tokenizing the entire document on every keystroke, `_updateText` splits the new text into a `Set` of words and compares it against the previously indexed set for that key. If every previously indexed word is still present — the common case, since typing one character changes at most a word or two — it enters only the *difference* (the words that newly appeared). Only when a word has *left* the document does it fall back to a full `clearEntries` + `enterList` rebuild. This keeps the cost of a keystroke proportional to the edit rather than to the file size. Sources: [autocompleter.dart](lib/src/autocomplete/autocompleter.dart#L104-L133)

## The In-House Trie Engine

`AutoComplete` is a from-scratch trie that replaced the `autotrie` package. The reason is web compatibility: `autotrie` imports `dart:io` in its only entry point, so anything reaching the autocompleter failed to compile for the web target. Only the in-memory surface is ported — the file-persistence methods that needed `dart:io` are dropped — which is exactly what `Autocompleter` consumes. This is the same class of web-driven divergence documented in [Web Compatibility & JS Workarounds](19-web-compatibility-and-js-workarounds). Sources: [auto_complete.dart](lib/src/autocomplete/auto_complete.dart#L1-L9)

The engine's ranking is a two-level total order. Each terminal trie node carries a `hits` count (how many times the word was entered) and a `lastInsert` timestamp; `SortEngine.entriesOnly` scores by `hits`. When two suggestions tie on score, the sort falls back to DFS position — the order the words were first entered — so the result never depends on `List.sort`'s stability. `suggest(prefix)` walks down the trie to the prefix node, collects all terminal descendants via `_suggestRec`, then applies that score-then-DFS comparator. Sources: [auto_complete.dart](lib/src/autocomplete/auto_complete.dart#L88-L102), [auto_complete.dart](lib/src/autocomplete/auto_complete.dart#L141-L176)

A subtle correctness fix lives in the deletion path: `_delete` zeroes a node's `hits` *before* pruning childless nodes, so a word that shares a prefix with a longer one can actually be removed — the original `autotrie` only pruned childless nodes and left such a word permanently stuck. Sources: [auto_complete.dart](lib/src/autocomplete/auto_complete.dart#L198-L215)

## From Keystroke to Popup: The Triggering Flow

Every text change funnels through `set value`. When the text has changed, the controller updates the blacklist to the current `wordAtCursor`, re-indexes the document text, and fires `generateSuggestions()` (unawaited). A pure selection change instead hides the popup, because the text the suggestions were computed from has not moved but the caret has. `generateSuggestions` is the single decision point that either runs an armed custom trigger or falls back to the keyword path. Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1032-L1041)

```mermaid
sequenceDiagram
    participant U as User
    participant CC as CodeController
    participant T as CustomTrigger
    participant PC as PopupController
    participant CF as CodeField
    U->>CC: type a character (set value)
    CC->>CC: blacklist = wordAtCursor; setText()
    CC->>CC: generateSuggestions()
    alt a trigger is armed
        CC->>T: getSuggestions(prefix after trigger)
        T-->>CC: List<String>
    else no trigger armed
        CC->>CC: autocompleter.getSuggestions(wordToCursor)
    end
    CC->>PC: show(list) or hide()
    PC-->>CF: ChangeNotifier
    CF->>CF: insert / remove overlay entry
```

The keyword path computes `value.wordToCursor` — the part of the word from its start to the caret — and hides the popup when there is no such prefix. The word-boundary arithmetic behind `wordToCursor`, `wordAtCursor`, and `wordAtCursorStart` lives in the `TextEditingValue` extension and splits on `RegExps.wordSplit` (`[^_a-zA-Z0-9]+`), which is precisely why a trigger built from spaces and punctuation can never produce a keyword prefix — the limitation that motivated custom triggers. Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1371-L1379), [text_editing_value.dart](lib/src/code_field/text_editing_value.dart#L20-L86), [reg_exp.dart](lib/src/code/reg_exp.dart#L1-L2)

## Custom Triggers: The Public Seam

A `CustomAutocompleteTrigger` pairs a `trigger` string with a `getSuggestions` callback that receives the text typed after the trigger and returns a (possibly `FutureOr`) list. The host owns the source entirely — a remote index or a computed set costs nothing to add — and `FutureOr` keeps a synchronous provider synchronous. A host registers triggers by assigning `CodeController.customAutocompleteTriggers`; the list is read on every evaluation, so replacing it (or mutating it in place) takes effect on the next keystroke. Sources: [custom_autocomplete_trigger.dart](lib/src/autocomplete/custom_autocomplete_trigger.dart#L20-L38), [code_controller.dart](lib/src/code_field/code_controller.dart#L221-L229)

### The Arming Rule

`_armedCustomTrigger()` decides whether a trigger is active and, if so, where its prefix begins. It scans **only the caret's own line** and takes the **last** occurrence of each registered trigger in that line. The first trigger (in registration order) with an occurrence wins. Three properties fall out of this design, each covered by tests:

- **Last occurrence** makes the prefix mean "the text typed *after* the trigger" rather than "everything since it was first typed" — so a prefix may itself contain the trigger's characters (`'a >> b >> c'` hands the callback `'c'`).
- **Line bound** keeps a trigger typed long ago from arming a caret many lines below it; each line is its own completion scope.
- **First registered wins** resolves overlap deterministically (`'>>'` beats `' >> '` when both could match).

A caret of `-1` (the field's first value round-trip) arms nothing, and a trigger that is still being typed (`' > '` for a `' >> '` trigger) does not arm. Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1390-L1424), [custom_autocomplete_trigger_test.dart](test/src/code_field/custom_autocomplete_trigger_test.dart#L142-L210)

### Precedence and the Blacklist

An armed trigger **bypasses** the keyword completer for that evaluation: its callback owns the list, and the blacklist is *not* applied — the blacklist is the keyword path's `wordAtCursor` concern. When nothing is armed, the `wordToCursor` keyword path runs exactly as it did before triggers existed, including hiding the popup on an empty result. A misbehaving host callback that throws is caught and swallowed, so it can never crash the editor. Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1356-L1369), [custom_autocomplete_trigger_test.dart](test/src/code_field/custom_autocomplete_trigger_test.dart#L244-L258)

### Committing Without Re-Arming

Committing a custom suggestion is the one place the two paths must agree on geometry. `insertSelectedWord()` re-runs `_armedCustomTrigger()`; when armed it replaces from the trigger's recorded `prefixStart` (not `wordAtCursorStart`, since a trigger prefix need not be a word and can be empty), otherwise it uses the ordinary word range. Because both the show and the commit use the same scan of the same text and caret, the replaced range cannot drift. Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L744-L799)

The commit has a trap: it writes the chosen word into the prefix the trigger matched and *leaves the trigger in the text*, so the commit's own value write would re-arm the trigger and pop the list straight back up. The controller defuses this with a one-shot `_acceptedFromCustomTrigger` flag, set immediately before the value write and consumed by the `generateSuggestions` call that the write triggers — both happen in one synchronous call stack, so the flag is never left set. The next keystroke re-arms normally. Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L231-L240), [code_controller.dart](lib/src/code_field/code_controller.dart#L787-L798), [custom_autocomplete_trigger_test.dart](test/src/code_field/custom_autocomplete_trigger_test.dart#L291-L329)

## PopupController and the Popup View

`PopupController` is a `ChangeNotifier` holding the popup's transient state: the `suggestions` list, the `_selectedIndex`, a `shouldShow` flag, and an `enabled` gate. `show` resets the selection to `0` and scrolls to the top; `hide` flips `shouldShow`; `scrollByArrow` moves the selection with wraparound and only scrolls the list when the new selection is off-screen. Arrow-key navigation is routed here from `_onKeyDownRepeat`, and Enter/Tab commit through `onCompletionSelected` (wired to `insertSelectedWord`). Sources: [popup_controller.dart](lib/src/wip/autocomplete/popup_controller.dart#L4-L83), [code_controller.dart](lib/src/code_field/code_controller.dart#L668-L726)

The `Popup` widget is inserted into the **root overlay** at window coordinates by `CodeField._onPopupStateChanged`, which reacts to the controller's notifications to insert or remove the overlay entry. The widget measures the height the suggestions actually need (capped at `Sizes.autocompletePopupMaxHeight`, 100 px) and flips above the caret when the normal position would overflow the window. Each row is a `Material` wrapping either the built-in `InkWell` row or a host `suggestionItemBuilder`; both commit through the same `_commitAt` callback, which selects the row, returns focus to the editor, and inserts. Sources: [code_field.dart](lib/src/code_field/code_field.dart#L1368-L1383), [popup.dart](lib/src/wip/autocomplete/popup.dart#L90-L169), [popup.dart](lib/src/wip/autocomplete/popup.dart#L208-L264), [sizes.dart](lib/src/sizes.dart#L13-L15)

The popup's *placement* stays the package's even when a host customizes rows. `CodeField.suggestionItemBuilder` and `CodeField.autocompleteBackground` are the theming hooks — the builder receives each suggestion's text, whether it is selected, and a commit callback, because neither `Popup` nor `PopupController` is exported. The one caveat is row height: the flip and clamp are computed from a single-line measurement, so a taller custom row can overflow the reserved space. Broader popup and editor theming is covered in [Applying & Customizing Themes](7-applying-and-customizing-themes). Sources: [code_field.dart](lib/src/code_field/code_field.dart#L135-L168), [popup.dart](lib/src/wip/autocomplete/popup.dart#L36-L57)

## Configuration and API Summary

| Concern | API | Default / Notes |
|---|---|---|
| Extra words | `Autocompleter.setCustomWords(list)` | Clears and re-enters the custom trie |
| Exclusions | `Autocompleter.blacklist` | Set to `[wordAtCursor]` on each change |
| Language keywords | `controller.language = mode` | Drives `autocompleter.mode` |
| Custom triggers | `controller.customAutocompleteTriggers` | `const []`; read every evaluation |
| Trigger callback | `CustomAutocompleteTrigger(trigger, getSuggestions)` | `trigger` non-empty; `FutureOr` return |
| Popup enable gate | `popupController.enabled` | `true`; `dismiss()` honours it |
| Theming | `CodeField.suggestionItemBuilder`, `autocompleteBackground` | Placement/flip stay package-owned |

Sources: [autocompleter.dart](lib/src/autocomplete/autocompleter.dart#L135-L140), [code_controller.dart](lib/src/code_field/code_controller.dart#L219-L229), [popup_controller.dart](lib/src/wip/autocomplete/popup_controller.dart#L4-L45)

## Where to Go Next

The autocompleter's keyword source is fed directly by the highlight `Mode`, so [Syntax Highlighting & Language Support](3-syntax-highlighting-and-language-support) explains where those keywords originate. Committing a suggestion is a text edit that flows through the same value pipeline and undo integration described in [Undo/Redo History & Text Editing Lifecycle](18-undo-redo-history-and-text-editing-lifecycle), while Enter/Tab commit behaviour sits alongside the other key handling in [Keyboard Shortcuts & Code Modifiers](4-keyboard-shortcuts-and-code-modifiers). The popup is one of two overlays the field manages; the other is search, covered in [Search Architecture & Strategies](17-search-architecture-and-strategies). For how the caret offsets that anchor the popup are computed against the document, see [Document State & Offset Mapping](10-document-state-and-offset-mapping).