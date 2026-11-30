The text editing lifecycle in `zuraffa_code_editor` is architected around a fundamental separation between the **full document model** (`Code`) and the **visible editing surface** (`TextEditingValue`). Because code editors support code folding, named sections, and service-comment hiding, the text displayed in the editor widget (`visibleText`) is a strict subset of the underlying document (`fullText`). Standard Flutter `TextEditingController` undo/redo mechanisms operate exclusively on visible text and would permanently erase hidden lines if invoked while blocks are folded. To solve this, `CodeController` delegates history tracking to a custom `CodeHistoryController` that records immutable full-document snapshots (`CodeHistoryRecord`) on a bounded stack (`LimitStack`), while routing every user edit, programmatic mutation, and undo/redo operation through a unified diff-and-reconstruction pipeline that preserves active folds and read-only constraints.

Sources: [code_history_controller.dart](lib/src/history/code_history_controller.dart#L17-L46), [code_controller.dart](lib/src/code_field/code_controller.dart#L66-L68)

## Dual-Layer State Architecture: `Code` vs. `TextEditingValue`

Every editing state in the package is split across two complementary layers: the immutable domain model `Code` and the Flutter framework interface `TextEditingValue`. The `Code` class holds the complete, unfolded document string (`text`), parsed line metadata (`CodeLines`), syntax highlighting trees, named sections, foldable blocks (`foldableBlocks`), currently folded blocks (`foldedBlocks`), hidden character ranges (`hiddenRanges`), and the derived `visibleText` produced by cutting hidden ranges out of `text`. Meanwhile, `CodeController` extends Flutter's `TextEditingController`, exposing only `code.visibleText` and the visible `TextSelection` through `super.value` so that standard Flutter widgets (`TextField` in `CodeField` or `CodeFieldRe`) can render and interact with the visible viewport without ever seeing hidden content.

When an edit arrives at `CodeController`, the controller does not mutate `Code` in place; instead, it computes a `CodeEditResult` containing the updated `fullTextAfter` and the `TextRange` of `linesChanged`, constructs a new `Code` instance via `_createCode`, and reconciles previously folded blocks onto the new `Code` via `foldedAs`. Because `CodeHistoryRecord` stores a complete, immutable `Code` object alongside a `TextSelection` and implements value equality via `Equatable`, history snapshots are self-contained and immune to subsequent mutations.

Sources: [code.dart](lib/src/code/code.dart#L33-L46), [code_history_record.dart](lib/src/history/code_history_record.dart#L1-L14), [code_controller.dart](lib/src/code_field/code_controller.dart#L801-L809), [code_controller.dart](lib/src/code_field/code_controller.dart#L1311-L1333)

```mermaid
classDiagram
    class CodeController {
        +Code _code
        +CodeHistoryController historyController
        +bool readOnly
        +bool isOvertypeMode
        +set value(TextEditingValue newValue)
        +applyHistoryRecord(CodeHistoryRecord record)
        +set fullText(String fullText)
    }

    class Code {
        +String text
        +String visibleText
        +CodeLines lines
        +Set~FoldableBlock~ foldedBlocks
        +List~FoldableBlock~ foldableBlocks
        +HiddenRanges hiddenRanges
        +Code foldedAs(Code oldCode)
        +CodeEditResult getEditResult(TextSelection oldSelection, TextEditingValue visibleAfter)
    }

    class CodeHistoryController {
        +Code lastCode
        +TextSelection lastSelection
        +int _currentRecordIndex
        +bool _wasTextChanged
        +Timer? _debounceTimer
        +LimitStack~CodeHistoryRecord~ stack
        +void beforeCodeControllerValueChanged()
        +void undo()
        +void redo()
    }

    class CodeHistoryRecord {
        +Code code
        +TextSelection selection
    }

    class LimitStack~T~ {
        +int maxLength
        +List~T~ _items
        +void push(T value)
        +void removeStartingAt(int n)
    }

    CodeController --> Code : owns immutable snapshot
    CodeController --> CodeHistoryController : delegates history
    CodeHistoryController --> LimitStack : bounded 100-record stack
    LimitStack --> CodeHistoryRecord : stores entries
    CodeHistoryRecord --> Code : captures full document state
    CodeHistoryRecord --> TextSelection : captures visible caret/selection
```

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L180-L241), [code_history_controller.dart](lib/src/history/code_history_controller.dart#L28-L46), [limit_stack.dart](lib/src/history/limit_stack.dart#L1-L36)

## History Recording & Debouncing Lifecycle

`CodeHistoryController` intercepts every state transition prior to `super.value` assignment through `beforeCodeControllerValueChanged`. Rather than recording every keystroke as a separate undo step, it classifies each change using `_getAction` into one of three strategies defined by the `HistoryControllerAction` enum: `newEntriesBeforeAndAfterEdit`, `newEntryAfterEdit`, or `setTimer`. Any text modification or non-trivial selection change immediately invalidates any forward redo history by calling `_dropRedoIfAny()`, which truncates `LimitStack` at `_currentRecordIndex + 1`.

When a user types continuously—detected when the full text grows by exactly one character (`code.text.length == lastCode.text.length + 1`) and the collapsed selection moves one character to the right (`selection.hasMovedOneCharacterRight(lastSelection)`)—the controller does not push a record immediately. Instead, it (re)starts a 5-second debounce timer (`CodeHistoryController.idle`). If typing pauses for 5 seconds, `_push()` commits the accumulated typing burst as a single history record. In contrast, structural edits that change the line count (`code.lines.length != lastCode.lines.length`, such as pressing `Enter` or deleting a line) or pure caret movements following a text change (`!isTextChanging && selection != lastSelection`) trigger `newEntriesBeforeAndAfterEdit`, pushing both the pre-edit state (`lastCode`, `lastSelection`) and the post-edit state (`code`, `selection`) so that undoing restores both the text and the selection position prior to the edit.

Sources: [code_history_controller.dart](lib/src/history/code_history_controller.dart#L11-L114), [text_selection.dart](lib/src/code_field/text_selection.dart#L14-L20)

| Action Enum | Trigger Condition | Stack Behavior | Purpose |
| :--- | :--- | :--- | :--- |
| `setTimer` | Single character typed (`len + 1`) and caret moved 1 right (`start == old.start + 1`) | Cancels & resets 5s `idle` timer (`_setTimer()`) | Groups continuous typing into a single undo entry after 5s idle |
| `newEntriesBeforeAndAfterEdit` | Line count changed (`lines.length != lastCode.lines.length`) OR selection-only change after text edit (`!isTextChanging && selection != lastSelection`) | Pushes pre-edit record (`lastCode`, `lastSelection`) AND post-edit record (`code`, `selection`) | Captures both states across newlines and selection shifts |
| `newEntryAfterEdit` | Any other text change (paste, multi-char replace, backspace, programmatic write) | Pushes post-edit record (`code`, `selection`) immediately | Records discrete non-continuous edits immediately |

Sources: [code_history_controller.dart](lib/src/history/code_history_controller.dart#L39-L87)

Whenever `_push()` executes, it cancels any pending debounce timer, appends `_createRecord()` to `stack`, resets `_currentRecordIndex` to `stack.length - 1`, and runs two redundancy eliminators. `_removeLastRedundantSelectionOnlyChanges()` inspects the last one to three records on the stack; if consecutive records share the exact same `code.text` and differ only by intermediate cursor positions, it removes the middle record so that only the boundary states before and after the selection movement remain. Next, `_removeLastIdenticalChanges()` checks if the newly pushed record is identical in both `code` and `selection` to the immediately preceding record (`last == preLast`) and drops the duplicate if so. Finally, `LimitStack` enforces a hard ceiling of `CodeHistoryController.limit = 100` records; when `push` exceeds `maxLength`, it evicts the oldest entries from index `0` via `_items.removeRange(0, _items.length - maxLength)`.

Sources: [code_history_controller.dart](lib/src/history/code_history_controller.dart#L116-L170), [code_history_controller.dart](lib/src/history/code_history_controller.dart#L199-L226), [limit_stack.dart](lib/src/history/limit_stack.dart#L10-L20)

```mermaid
flowchart TD
    A["Value Change / beforeCodeControllerValueChanged"] --> B{"isTextChanging OR selection != lastSelection?"}
    B -- Yes --> C["_dropRedoIfAny()"]
    B -- No --> D["_getAction()"]
    C --> D
    D --> E{"Line count changed?"}
    E -- Yes --> F["newEntriesBeforeAndAfterEdit"]
    E -- No --> G{"Selection changed without text change?"}
    G -- Yes --> F
    G -- No --> H{"1 char longer AND moved 1 char right?"}
    H -- Yes --> I["setTimer (5s debounce)"]
    H -- No --> J["newEntryAfterEdit"]
    F --> K["_push() immediately"]
    J --> K
    I --> L{"Timer elapsed 5s?"}
    L -- Yes --> K
    K --> M["_removeLastRedundantSelectionOnlyChanges()"]
    M --> N["_removeLastIdenticalChanges()"]
    N --> O["Update _currentRecordIndex to top"]
```

Sources: [code_history_controller.dart](lib/src/history/code_history_controller.dart#L48-L114), [code_history_controller.dart](lib/src/history/code_history_controller.dart#L199-L211)

## The Text Editing Lifecycle: From Platform Event to `Code`

When a user types, deletes, pastes, or triggers a shortcut, the platform or widget assigns a new `TextEditingValue` to `CodeController.value`. The setter orchestrates a deterministic sequence of gates, transformations, diff calculations, and notifications before updating `super.value`. First, it evaluates whether `text`, `selection`, or `composing` actually changed and clears `_selectionHiddenByFold`. If an IME composition is active or just concluded (`hasActiveComposingInNewValue || hadActiveCompositionInOldValue`), the setter bypasses editor modifiers and read-only diff checks (after checking `readOnly`), converts tabs if enabled, synchronizes `_code` via `_updateCodeIfChanged`, and updates `super.value` directly so CJK/IME composition commits are never corrupted.

For standard (non-composing) text changes, the lifecycle proceeds through five sequential stages. First, **gate enforcement** rejects text changes when `readOnly` is true and normalizes tabs to spaces (`newValue.tabsToSpaces(params.tabSpaces)`) when `TabModifier` is present. Second, **modifier dispatch** checks if the change is a single-character insertion at a collapsed caret (`_insertedLoc`) or a single-character deletion (`_deletedLoc`) and applies the corresponding `CodeModifier` from `_modifierMap` or `_deletionModifierMap` (such as auto-closing brackets, quotes, or outdent-on-backspace), followed by overtype replacement (`_overtypedValue`) when `isOvertypeMode` is enabled.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L881-L990), [code_modifier.dart](lib/src/code_modifiers/code_modifier.dart#L5-L43)

Third, **read-only and diff resolution** invokes `_getEditResultNotBreakingReadOnly(newValue)`, which calls `Code.getEditResult(value.selection, newValue)`. Inside `getEditResult`, the changed range in `visibleText` is mapped back to full-document coordinates (`rangeBefore`) using `hiddenRanges.recoverPosition`. The start offset uses `_editStartAffinity` to select `TextAffinity.upstream` when a deletion or replacement targets the first visible character after a folded block (preserving the folded block's hidden body) and `TextAffinity.downstream` otherwise. The resulting `linesChanged` range is checked against `_code.isReadOnlyInLineRange`; if any touched line is read-only (either globally or via named read-only sections), the edit is rejected (`null`) and neither the text nor the caret moves. Fourth, **model reconstruction** calls `_updateCodeIfChanged(editResult.fullTextAfter, changedOldLines: editResult.linesChanged)`, which builds a fresh `Code` and re-applies active folds via `foldedAs`. Fifth, **history recording and listener notification** calls `historyController.beforeCodeControllerValueChanged`, assigns `super.value = newValue`, and triggers autocomplete suggestion generation (`generateSuggestions`) if text changed or hides the popup (`popupController.hide()`) if only the selection changed.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L992-L1041), [code.dart](lib/src/code/code.dart#L428-L545), [code.dart](lib/src/code/code.dart#L560-L588)

```mermaid
flowchart TD
    Start["New TextEditingValue assigned to CodeController.value"] --> CheckDiff{"text, selection, or composing changed?"}
    CheckDiff -- No --> Return1["Return early"]
    CheckDiff -- Yes --> CheckIME{"Active IME Composition?"}
    CheckIME -- Yes --> IMEPath["Tab normalize (if enabled) -> _updateCodeIfChanged -> super.value"]
    CheckIME -- No --> CheckText{"hasTextChanged?"}
    CheckText -- No --> SelOnly["Call historyController.beforeCodeControllerValueChanged -> super.value -> hide popup"]
    CheckText -- Yes --> Gate1{"readOnly?"}
    Gate1 -- Yes --> Return2["Reject change"]
    Gate1 -- No --> Modifiers["Apply CodeModifiers & Overtype"]
    Modifiers --> TabNorm["Convert tabs to spaces if TabModifier enabled"]
    TabNorm --> EditResult["_getEditResultNotBreakingReadOnly()"]
    EditResult --> Gate2{"Any modified line isReadOnly?"}
    Gate2 -- Yes --> Return3["Reject change"]
    Gate2 -- No --> UpdateCode["_updateCodeIfChanged -> newCode.foldedAs(_code)"]
    UpdateCode --> ClipSel["Clip visible selection to visibleText"]
    ClipSel --> RecordHist["historyController.beforeCodeControllerValueChanged"]
    RecordHist --> SuperVal["super.value = newValue (notifies listeners)"]
    SuperVal --> AutoComplete["Update autocompleter & generateSuggestions"]
```

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L882-L1041), [code.dart](lib/src/code/code.dart#L747-L767)

## Undo, Redo & Fold State Preservation

When `UndoAction` or `RedoAction` (or `CodeFieldRe`'s shortcut overrides) invokes `historyController.undo()` or `historyController.redo()`, `CodeHistoryController` first checks if there is any uncommitted typing burst (`_wasTextChanged == true`) on `undo()` and flushes it via `_push()` so the user can undo the most recent characters first. It then moves `_currentRecordIndex` backward or forward within the bounds of `LimitStack` (returning early at index `0` for undo or `stack.length - 1` for redo) and calls `_applyHistoryRecord`.

Crucially, `_applyHistoryRecord` delegates to `CodeController.applyHistoryRecord(record)`, which restores the snapshot without discarding the user's current folding state: it executes `_code = record.code.foldedAs(_code)`, re-folding in the historical `Code` snapshot whatever blocks are currently folded in `_code`. It then recovers the full-text selection from `record.code.hiddenRanges` and cuts it against the current `_code.hiddenRanges` before assigning `super.value`. This ensures that if a user starts typing, folds a function block, continues typing, and then presses `Ctrl+Z` repeatedly, the document text reverts step by step while the folded block remains folded throughout the entire undo and redo sequence.

Sources: [code_history_controller.dart](lib/src/history/code_history_controller.dart#L172-L197), [code_controller.dart](lib/src/code_field/code_controller.dart#L1043-L1058), [undo.dart](lib/src/code_field/actions/undo.dart#L5-L15), [redo.dart](lib/src/code_field/actions/redo.dart#L5-L15)

Programmatic editing methods on `CodeController`—including `_replaceRange` (used by `insertStr`, `removeChar`, `removeSelection`, and `backspace`), `modifySelectedLines` (used by `indentSelection`, `outdentSelection`, `commentOutOrUncommentSelection`, and `OutdentModifier`), and `insertSelectedWord`—feed directly into this same lifecycle. `modifySelectedLines` first verifies `!readOnly` and checks each selected `CodeLine.isReadOnly` before constructing the modified text, then calls `_updateCodeIfChanged`, notifies `historyController.beforeCodeControllerValueChanged`, and updates `super.value`. Similarly, direct assignments to `controller.fullText` replace the entire document, clear `_selectionHiddenByFold`, and update `super.value` with the new visible text. To reset the undo stack—for example when loading a new file into an existing controller instance—hosts can call `historyController.deleteHistory()`, which clears `LimitStack`, pushes a single baseline record of the current state, and resets `_currentRecordIndex = 0`.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L588-L640), [code_controller.dart](lib/src/code_field/code_controller.dart#L1217-L1277), [code_history_controller.dart](lib/src/history/code_history_controller.dart#L222-L230), [shortcuts.dart](lib/src/code_field/shortcuts.dart#L39-L59)

## Related Reading

To explore how full-text offsets map to visible coordinates and line indices, continue to [Document State & Offset Mapping](10-document-state-and-offset-mapping). For deeper details on how `foldedAs` matches foldable blocks across edits and how programmatic folding works, see [Code Folding & Foldable Block Parsers](12-code-folding-and-foldable-block-parsers) and [Fold State Preservation & Programmatic Folding](13-fold-state-preservation-and-programmatic-folding). For how keybindings and `CodeModifier` transformations integrate with the editing pipeline, refer to [Keyboard Shortcuts & Code Modifiers](4-keyboard-shortcuts-and-code-modifiers).