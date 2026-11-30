The code editor feels like a real IDE because two cooperating systems sit beneath every keystroke. **Keyboard shortcuts** map physical key combinations (Ctrl‑C, Tab, Shift‑Tab, Ctrl‑/) to named *intents*, which are then executed by *actions* against the controller. **Code modifiers** are a separate, character‑level layer that reacts to *what you type* — auto‑pairing brackets, inserting indentation after a newline, or outdenting on Backspace — transforming the text before it lands in the document. This page explains both layers for beginners: what each does, how they differ, and how to configure them.

Sources: [shortcuts.dart](lib/src/code_field/shortcuts.dart#L13-L110), [code_modifier.dart](lib/src/code_modifiers/code_modifier.dart#L5-L43)

## Two Layers, One Keystroke

It helps to picture the flow of a single key press. A key combination like Ctrl‑/ is intercepted by the **shortcut layer** and never reaches the document as text. A plain character like `{` or a newline does reach the document, but on its way it passes through the **modifier layer**, which may rewrite it.

```mermaid
flowchart TD
    A[Key pressed] --> B{Matches a shortcut?}
    B -- Yes --> C[Intent raised]
    C --> D[Action invokes controller method]
    D --> E[Document updated]
    B -- No, it is text --> F{Matches a code modifier?}
    F -- Yes --> G[Modifier rewrites the insert/delete]
    G --> E
    F -- No --> H[Character inserted verbatim]
    H --> E
```

The shortcut layer is defined once as a shared table and consumed by both rendering backends, while the modifier layer lives inside the controller's value setter, so it applies no matter which renderer is active.

Sources: [shortcuts.dart](lib/src/code_field/shortcuts.dart#L13-L22), [code_controller.dart](lib/src/code_field/code_controller.dart#L944-L990)

## The Shortcut Table

Every built‑in shortcut is declared in a single `Map<ShortcutActivator, Intent>`. Each entry pairs a key combination with an *intent object*; a matching *action* later reads that intent and calls a controller method. The table is split in two: `codeFieldShortcuts` (always active) and `codeFieldShortcutsIgnoringComposition` (suppressed while an IME composition is in progress, so keys like Enter and Tab belong to the IME rather than the editor).

| Key combination | Intent | Effect |
|---|---|---|
| Ctrl‑C / Cmd‑C / Ctrl‑Insert | `CopySelectionTextIntent.copy` | Copy selection |
| Ctrl‑X / Cmd‑X / Shift‑Delete | `CopySelectionTextIntent.cut` | Cut selection |
| Ctrl‑Z / Cmd‑Z | `UndoTextIntent` | Undo |
| Ctrl‑Shift‑Z / Cmd‑Shift‑Z | `RedoTextIntent` | Redo |
| Tab | `IndentIntent` | Indent selection |
| Shift‑Tab | `OutdentIntent` | Outdent selection |
| Ctrl‑/ / Cmd‑/ | `CommentUncommentIntent` | Toggle line comment |
| Ctrl‑F / Cmd‑F | `SearchIntent` | Open find |
| Page Up / Page Down | `PageScrollIntent` | Scroll one viewport |
| Escape | `DismissIntent` | Dismiss popup |
| Enter | `EnterKeyIntent` | Newline / accept suggestion |
| Tab (ignoring composition) | `TabKeyIntent` | Insert spaces / accept suggestion |
| Insert | `ToggleOvertypeIntent` | Toggle overtype mode |

Sources: [shortcuts.dart](lib/src/code_field/shortcuts.dart#L22-L109)

Note that most actions bind both a `LogicalKeySet` (Control‑based) and a `SingleActivator` with `meta: true`, which is how the same shortcut works on Windows/Linux (Control) and macOS (Command) from one table.

Sources: [shortcuts.dart](lib/src/code_field/shortcuts.dart#L24-L27)

## How Shortcuts Reach the Controller

The table is wired differently per renderer but converges on the same controller. The **TextField renderer** merges the two tables into a map and hands them to the field, conditionally dropping the composition‑sensitive entries while composing. The **re_editor renderer** wraps its editor in a `Shortcuts` widget plus an `Actions` widget built from `controller.actions`.

```mermaid
flowchart LR
    subgraph TextField renderer
    A1[codeFieldShortcuts] --> A2[+ ignoring-composition if not composing]
    A2 --> A3[TextField shortcuts]
    end
    subgraph re_editor renderer
    B1[Shortcuts widget] --> B2[Actions: controller.actions]
    B2 --> B3[Editor]
    end
    A3 --> C[CodeController]
    B3 --> C
```

Each intent maps to an action object registered in the controller's `actions` map. The action is a thin adapter: it extracts the controller and calls a single method. For example `IndentIntentAction` calls `controller.indentSelection()`, and `CommentUncommentIntent` calls `controller.commentOutOrUncommentSelection()`.

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L857-L861), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L632-L638), [code_controller.dart](lib/src/code_field/code_controller.dart#L358-L370), [indent.dart](lib/src/code_field/actions/indent.dart#L9-L19)

A subtlety worth knowing: re_editor binds some of the same keys (Tab, Enter, undo) itself, and its binding wins because its `Shortcuts` widget sits closer to the focus node. The package compensates by overriding the *actions* of the intents re_editor raises, so the editor's own editing semantics still apply.

Sources: [shortcuts.dart](lib/src/code_field/shortcuts.dart#L15-L21)

## Anatomy of a Code Modifier

A `CodeModifier` is an abstract class with two identifying fields and one method. The `char` field names the typed character that triggers it; the optional `deletesChar` field names a character whose *deletion* triggers it (this is what makes "outdent on Backspace" possible). The `updateString` method receives the current text, selection, and editor params, and returns a new `TextEditingValue` — or `null` to leave the edit untouched.

| Member | Purpose |
|---|---|
| `char` | The typed character that fires this modifier |
| `deletesChar` | A deleted character that fires this modifier (null = insertion‑only) |
| `updateString(text, sel, params)` | Compute the transformed value, or null to pass through |
| `replace(text, start, end, str)` | Helper that splices `str` and places the caret after it |

The two registrations are **mutually exclusive**: setting `deletesChar` keeps `char` out of the insertion map. A modifier that must react to both a typed character and a deleted one therefore needs two instances.

Sources: [code_modifier.dart](lib/src/code_modifiers/code_modifier.dart#L5-L43)

## The Default Modifier Set

The controller ships a `defaultCodeModifiers` list that is applied unless you pass your own `modifiers` list. These are the behaviors you get out of the box.

| Modifier | Trigger | Behavior |
|---|---|---|
| `IndentModifier` | `\n` | Reproduces leading whitespace on the new line; adds a level after `:` or `{` |
| `CloseBlockModifier` | `}` | Removes one indent level of spaces before a closing brace |
| `TabModifier` | `\t` | Marker that enables tab‑to‑spaces conversion |
| `OutdentModifier` | Backspace on a space | Removes one indent level inside leading whitespace |
| `InsertionCodeModifier` (×6) | `` ` `` `{` `[` `"` `(` `'` | Auto‑pairs the opening character and places the caret inside |

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L372-L383), [indent_code_modifier.dart](lib/src/code_modifiers/indent_code_modifier.dart#L8-L42), [close_block_code_modifier.dart](lib/src/code_modifiers/close_block_code_modifier.dart#L10-L40), [tab_code_modifier.dart](lib/src/code_modifiers/tab_code_modifier.dart#L8-L19), [outdent_code_modifier.dart](lib/src/code_modifiers/outdent_code_modifier.dart#L25-L67)

The presence of a `TabModifier` in the list is detected at construction time and flips an internal flag that converts typed tabs into spaces using `params.tabSpaces` (which defaults to 2).

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L402-L402), [editor_params.dart](lib/src/code_field/editor_params.dart#L2-L4)

## How Modifiers Are Dispatched

When the value setter detects changed text, it locates the inserted character and looks it up in `_modifierMap`. If a modifier is found and returns a value, that value replaces the pending edit. Deletions are handled separately: because a deletion carries no typed character, the controller uses the character that *was removed* to probe `_deletionModifierMap`, then confirms the deletion before running the modifier.

```mermaid
flowchart TD
    A[Text changed] --> B{Insertion or deletion?}
    B -- Insertion --> C[char = inserted char]
    C --> D[_modifierMap[char]]
    B -- Deletion --> E[char = removed char]
    E --> F[_deletionModifierMap[char]]
    F --> G[Confirm deletion]
    D --> H[updateString returns value?]
    G --> H
    H -- Yes --> I[Replace pending edit]
    H -- No --> J[Keep original edit]
```

After modifiers run, the setter optionally converts tabs to spaces and, in overtype mode, replaces the following character. This ordering guarantees that modifier output is itself subject to tab conversion.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L944-L990), [code_controller.dart](lib/src/code_field/code_controller.dart#L415-L424)

## Smart Editing Commands vs. Character Modifiers

Beginners often conflate the two indentation systems. They are distinct: **commands** run from shortcut intents and operate on whole selections; **modifiers** run from typed characters and operate at the caret.

| Aspect | Command (e.g. Shift‑Tab) | Modifier (e.g. Backspace outdent) |
|---|---|---|
| Triggered by | Shortcut intent | Typed/deleted character |
| Scope | Selected lines | Caret position |
| Behavior | Strips a full level, trims partial indents (`trimLeft`) | Removes exactly one level, clamped to available spaces |
| Entry point | `controller.outdentSelection()` | `OutdentModifier.updateString()` |

For instance, `outdentSelection` removes `tabSpaces` leading spaces (or `trimLeft`s a partial indent), while `OutdentModifier` on Backspace only fires when the caret sits inside leading whitespace and removes `tabSpaces.clamp(1, indent)` spaces.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1060-L1109), [outdent_code_modifier.dart](lib/src/code_modifiers/outdent_code_modifier.dart#L19-L66)

## Configuring Your Modifiers

To customize behavior, pass a `modifiers` list to `CodeController`. The built‑in modifier classes are exported from the package entry point, so you can compose your own list — for example, keeping auto‑pairing but dropping the smart indent. If you want a modifier to fire on Backspace, give it a `deletesChar` value; if it should react to a typed character, give it a `char`.

Sources: [zuraffa_code_editor.dart](lib/zuraffa_code_editor.dart#L25-L29), [code_controller.dart](lib/src/code_field/code_controller.dart#L385-L396), [code_modifier.dart](lib/src/code_modifiers/code_modifier.dart#L9-L24)

## Where to Go Next

Now that you understand keys and modifiers, continue with [Find & Search Navigation](5-find-and-search-navigation) to see the `SearchIntent` in action, or jump to [Context Menus & Tap Callbacks](6-context-menus-and-tap-callbacks) for pointer‑driven editing. For the deeper mechanics behind these commands, read [Undo/Redo History & Text Editing Lifecycle](18-undo-redo-history-and-text-editing-lifecycle) and [Document State & Offset Mapping](10-document-state-and-offset-mapping).