This page covers two hooks that let a host app react to what the user does inside a `CodeField`: the **selection toolbar** (the context menu that appears over a selection) and the **tap callback** (`onTap`, fired when the user touches the code). Both are thin, deliberate forwardings of parameters that Flutter's own `TextField` already accepts — the editor's job here is to pass them through without breaking the gesture or menu behaviour that Flutter builds in. Understanding *why* they are forwarded rather than reimplemented is the key insight of this page, because the obvious "just wrap it in a `GestureDetector`" approach is a documented dead end.

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L81-L122)

## The Two Renderers and Where These Hooks Live

Before the hooks make sense, you need one fact about the architecture: a `CodeField` draws its code through **one of two renderers**, and the hook you use is forwarded to whichever one is active. The `CodeFieldRenderer` enum names them — `textField` (Flutter's own text field, which lays out the whole document) and `reEditor` (the line-virtualized renderer, the default). The `build` method branches on this choice and sends `onTap` down the matching path.

```mermaid
flowchart TD
    A["CodeField widget"] --> B{"renderer?"}
    B -->|"textField"| C["TextField(onTap, contextMenuBuilder)"]
    B -->|"reEditor (default)"| D["CodeFieldRe(onTap)"]
    C --> E["Flutter's own tap recognizers<br/>place caret + fire onTap"]
    D --> F["Listener(onPointerDown)<br/>fires onTap, editor places caret"]
```

The important consequence for a beginner: `contextMenuBuilder` is only meaningful on the `textField` renderer, because it is a `TextField` parameter. `onTap` works on **both** renderers, but it is wired differently under each — a detail the next two sections make concrete.

Sources: [code_field_renderer.dart](lib/src/code_field/code_field_renderer.dart#L1-L15), [code_field.dart](lib/src/code_field/code_field.dart#L853-L855), [code_field.dart](lib/src/code_field/code_field.dart#L1012-L1038)

## The Tap Callback (`onTap`)

`onTap` is the hook for "the user touched the code" — focus the field, dismiss an overlay, log an event. The critical thing to understand is that it is **forwarded to the field's own gesture recognizer, not attached as a new one**. On the `textField` renderer it is passed straight to the inner `TextField` (`onTap: widget.onTap`), so the same tap that notifies your host is the tap that places the caret. Nothing about selection, focus, or caret placement changes.

On the `reEditor` renderer the same callback is delivered through a `Listener` wrapping the editor with `onPointerDown`, and the source comments explain the choice precisely: a `GestureDetector` would declare its recognizers *above* the editor's own tap recognizers in the gesture arena, and the deeper recognizers win — so the wrapper would be handed nothing at all, with no error to debug. A `Listener` sidesteps the arena entirely by reacting to the raw pointer event.

| Renderer | Wiring | Fires on | Caret still placed? |
|---|---|---|---|
| `textField` | `TextField.onTap` | The field's own tap recognizer | Yes — same gesture |
| `reEditor` | `Listener(onPointerDown)` | Raw pointer-down, no arena contest | Yes — editor handles it too |

### Why a `GestureDetector` wrapper does not work

This is the single most important takeaway for beginners, because it is the first thing most people try. Wrapping a `CodeField` in a `GestureDetector` **silently fails**: `TextField` builds its own `TextSelectionGestureDetector` *inside* the field's render box, and those child recognizers win the arena over a parent detector. The outer detector receives no callback and throws no error — the worst possible failure mode. The fix is not to restructure the gesture tree but simply to forward `onTap`, which the editor now does for you.

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L110-L122), [code_field.dart](lib/src/code_field/code_field.dart#L890-L890), [code_field_re.dart](lib/src/code_field/code_field_re.dart#L624-L630)

## The Context Menu (`contextMenuBuilder`)

The context menu is the selection toolbar that appears when text is selected (long-press or drag). `CodeField` exposes `contextMenuBuilder` — the same `EditableTextContextMenuBuilder` that Flutter's `TextField` accepts — and forwards it so an app can replace the platform toolbar with its own actions (search, format, go to line). The builder receives the editor's real `EditableTextState`, so it can read the actual text, selection, and `contextMenuAnchors` to position itself.

The subtle part is the **null-handling rule**, and it is the reason the forwarding looks more careful than a plain `contextMenuBuilder: widget.contextMenuBuilder`. `TextField` declares the parameter nullable but defaults it to a *private* default builder; that default is reachable **only by leaving the argument out**. Passing an explicit `null` disables the toolbar outright — Copy and Select All would vanish from every `CodeField`. So the editor reads the real default off a bare `const TextField().contextMenuBuilder` and falls back to it, never forwarding null.

```mermaid
flowchart LR
    A["widget.contextMenuBuilder"] --> B{"is it null?"}
    B -->|"no"| C["use the app's builder"]
    B -->|"yes"| D["_defaultContextMenuBuilder<br/>(read off a bare TextField)"]
    C --> E["TextField shows the app's toolbar"]
    D --> E
```

| Scenario | `contextMenuBuilder` value | Result |
|---|---|---|
| App supplies a builder | non-null | The app's toolbar replaces the platform one |
| App omits it | null → falls back to default | Platform menu (Copy / Select All) stays |
| App wants no menu | returns `SizedBox.shrink()` | No toolbar shown |

One boundary worth stating plainly: the context menu changes **only what the selection toolbar looks like**. The editor's own actions — search, comment, indent, Tab — stay wired through `FocusableActionDetector` regardless, so replacing the menu never changes what the keyboard does.

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L31-L39), [code_field.dart](lib/src/code_field/code_field.dart#L81-L89), [code_field.dart](lib/src/code_field/code_field.dart#L892-L899)

## Putting It Together

A minimal host that wants both hooks simply passes them to `CodeField`; the renderer decides the internal wiring, and the null-safe forwarding protects the default menu. The code below is the shape the tests exercise — a `textField` renderer with a custom tap callback and a custom selection toolbar.

```dart
CodeField(
  controller: controller,
  renderer: CodeFieldRenderer.textField,
  onTap: () => debugPrint('user touched the code'),
  contextMenuBuilder: (context, editableTextState) {
    return AdaptiveTextSelectionToolbar(
      anchors: editableTextState.contextMenuAnchors,
      children: const [Text('EDITOR_MENU')],
    );
  },
)
```

The behaviours this configuration guarantees — and that the test suite pins — are: every tap reaches the callback (not just the first), the tap still focuses the field and places a collapsed caret, the custom builder is consulted with the live editor state, the platform menu survives when no builder is given, and a builder returning an empty widget leaves no menu behind.

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L863-L900), [context_menu_builder_test.dart](test/src/code_field/context_menu_builder_test.dart#L45-L128), [code_field_on_tap_test.dart](test/src/code_field/code_field_on_tap_test.dart#L45-L117)

## Where to Go Next

Both hooks are examples of a recurring pattern in this editor: **forward a `TextField` parameter rather than reimplement it**, because Flutter's own recognizers and defaults already do the right thing. To see the parameter-forwarding philosophy applied to look-and-feel, continue to [Applying & Customizing Themes](7-applying-and-customizing-themes) and [Configuring the Gutter & Line Numbers](8-configuring-the-gutter-and-line-numbers). For the deeper reason the two renderers exist and how the field chooses between them, read [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield). And to understand the gesture-arena mechanics that make a `GestureDetector` wrapper fail, the interaction with keyboard actions is covered in [Keyboard Shortcuts & Code Modifiers](4-keyboard-shortcuts-and-code-modifiers).