The web is a supported target of this package, but it is supported through a small set of deliberate seams rather than by accident. Four distinct classes of friction have to be handled: **browser chrome the editor cannot reach through Flutter's widget tree** (spellcheck, the browser's own find bar), **dart2js/dart2wasm semantic differences** (a reused `RegExp` carrying `lastIndex` state), **a dependency graph that must not touch `dart:io`** (or nothing compiles for the web at all), and **renderer-specific glyph and layout faults** (a tab drawn as a tofu box under CanvasKit). This page documents each seam, where it lives, what it costs, and how it is verified — so that a change to any of them can be made without silently breaking a web build.

Sources: [js_workarounds.dart](lib/src/code_field/js_workarounds/js_workarounds.dart#L1-L10), [pubspec.yaml](pubspec.yaml#L20-L30), [text_editing_value.dart](lib/src/code_field/text_editing_value.dart#L10-L18)

## The Four Classes of Web Friction

The workarounds are not one mechanism applied four times; they are four different mechanisms operating at four different layers. Keeping them distinct matters, because they fail differently and are tested differently — a DOM shim fails silently in a browser, a `dart:io` import fails at compile time, and a renderer glyph fault fails only visually.

```mermaid
flowchart TD
    subgraph L1["Layer 1 — Compile time"]
        A["Dependency graph must be dart:io-free<br/>autotrie -> in-house AutoComplete"]
    end
    subgraph L2["Layer 2 — Dart-to-JS semantics"]
        B["dart2js RegExp lastIndex carry-over<br/>wordSplitPatternForScan() seam"]
    end
    subgraph L3["Layer 3 — Browser chrome (DOM)"]
        C["Spellcheck suppression<br/>Built-in find suppression"]
    end
    subgraph L4["Layer 4 — Renderer output"]
        D["Tab -> spaces<br/>CanvasKit tofu / HTML word shift"]
    end
    A --> B --> C --> D
```

The ordering in the diagram is the order in which a web build encounters them: the graph decides whether the build exists, the JS semantics decide whether editing state stays correct, the DOM shims decide whether the browser fights the editor, and the renderer decides whether the result is legible.

Sources: [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L1-L44), [text_editing_value.dart](lib/src/code_field/text_editing_value.dart#L10-L18), [code_controller.dart](lib/src/code_field/code_controller.dart#L1335-L1339)

## The Conditional-Dependency Seam

Everything DOM-related is funnelled through one conditional import, so that the same public entry point exists on every platform and only its body changes. `js_workarounds.dart` selects between a stub and the web implementation using the `dart.library.js` environment constant, which the analyzer and both compilers resolve statically — the web file is never even parsed by a VM build.

```mermaid
flowchart LR
    A["js_workarounds.dart<br/>conditional import"] -->|"dart.library.js available"| B["js_workarounds_web.dart<br/>dart:js_interop"]
    A -->|"otherwise (VM, mobile, desktop)"| C["js_workarounds_stub.dart<br/>empty bodies"]
    B --> D["disableSpellCheck()"]
    B --> E["disableBuiltInSearch()"]
    C --> D
    C --> E
```

| File | Role | Body |
|---|---|---|
| `js_workarounds.dart` | Conditional façade; the only file the rest of `lib/` imports | Delegates `disableSpellCheckIfWeb()` / `disableBuiltInSearchIfWeb()` |
| `js_workarounds_stub.dart` | Non-web implementation | Two empty `void` functions |
| `js_workarounds_web.dart` | Web implementation | `dart:js_interop` + `dart:js_interop_unsafe`, `// ignore: avoid_web_libraries_in_flutter` |

The façade is what makes the seam cheap: `CodeField` calls `disableSpellCheckIfWeb()` unconditionally in `initState`, and on every non-web platform that call compiles to nothing. The web file is also excluded from the coverage helper that the CI pipeline generates, which is why the 100 % gate can hold while the JS bodies remain unexecuted by `flutter test`.

Sources: [js_workarounds.dart](lib/src/code_field/js_workarounds/js_workarounds.dart#L1-L10), [js_workarounds_stub.dart](lib/src/code_field/js_workarounds/js_workarounds_stub.dart#L1-L3), [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L1-L3), [code_field.dart](lib/src/code_field/code_field.dart#L365-L367), [dart.yaml](.github/workflows/dart.yaml#L60-L75)

**The interop surface was migrated once already.** The original implementation used `dart:js` with `js.context.callMethod('eval', [...])`; the Flutter 3.22 WASM work replaced it with `dart:js_interop` and `js.globalContext.callMethod('eval'.toJS, ...toJS)`, because `dart:js` has no WASM implementation. Any new DOM shim must be written against `dart:js_interop` from the start — `dart:js` is a dead end on this target.

Sources: [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L1-L3), [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L23-L28)

## Workaround 1 — Suppressing the Browser's Spellcheck

Flutter's web embedder renders editable text inside a shadow DOM `<flt-glass-pane>` containing a `<form>` with a `<textarea>` per editable field. Browsers spellcheck textareas by default, and the red squiggles land on top of the editor's own highlighting. The editor cannot set `spellcheck="false"` on that element through the framework, so the workaround reaches into the shadow root from JavaScript and sets the attribute directly.

The shim installs a `setInterval` that runs every 1000 ms, walks `flt-glass-pane` → shadow root → `form` children → every `textarea`, and sets `spellcheck` to `false`. It is installed once per page load, guarded by a module-level `_isTimerSet` flag, so repeated `CodeField` mounts do not stack timers. The polling shape is a consequence of the embedder owning the DOM: the textarea is recreated when the platform rebuilds its input connection, so a one-shot mutation would be lost.

Sources: [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L5-L28), [code_field.dart](lib/src/code_field/code_field.dart#L365-L367)

The call site is `CodeField`'s `initState`, commented as a Firefox workaround (upstream issue #197). `CodeFieldRe` contains no equivalent call — the re_editor renderer path does not install this shim.

Sources: [code_field.dart](lib/src/code_field/code_field.dart#L364-L368)

## Workaround 2 — Suppressing the Browser's Built-in Search

The editor ships its own find UI, bound to Ctrl+F (and Cmd+F) through `CodeController.onKey`, which calls `showSearch()`. On the web the browser also binds Ctrl+F and F3, so without intervention the user gets the browser's find bar over the editor instead of — or in addition to — the editor's own. The second shim registers a `keydown` listener on `window` that calls `preventDefault()` for `keyCode` 114 (F3) and for 70 (F) when `ctrlKey` or `metaKey` is held.

This is the one workaround that is part of the package's **public API**: `disableBuiltInSearchIfWeb` is exported from `zuraffa_code_editor.dart`, while the spellcheck shim stays internal. The asymmetry is deliberate — a host embedding several fields, or a host that wants the browser's find bar for its own reasons, must be able to decide.

Sources: [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L30-L44), [zuraffa_code_editor.dart](lib/zuraffa_code_editor.dart#L21-L22), [code_controller.dart](lib/src/code_field/code_controller.dart#L664-L671)

| Key | `keyCode` | Condition | Effect |
|---|---|---|---|
| F3 | 114 | none | `preventDefault()` |
| Ctrl+F / Cmd+F | 70 | `ctrlKey \|\| metaKey` | `preventDefault()` |

Note that the shim is a `window`-level listener installed by `eval`, not a Flutter `Shortcuts`/`Actions` entry. It therefore runs even when the editor has no focus, and it cannot be scoped to a single field — the first call wins for the whole page.

Sources: [js_workarounds_web.dart](lib/src/code_field/js_workarounds/js_workarounds_web.dart#L34-L44)

## Workaround 3 — The dart2js `RegExp` `lastIndex` Hazard

`RegExps.wordSplit` is a single shared `RegExp` instance (`[^_a-zA-Z0-9]+`). On the VM, handing that instance to `String.indexOf`, `lastIndexOf` or `split` is safe: the compiled pattern is cached and stateless across calls. On the web target, dart2js can carry `lastIndex` state between calls on a reused `RegExp`, so the next engine call sees a null match group and throws — which surfaced upstream as corrupt editing state: the cursor jumping to the bottom of the document and a phantom empty line appearing (upstream issue #61).

The fix is a **seam, not a de-duplication**: `wordSplitPatternForScan()` constructs a fresh `RegExp` from `RegExps.wordSplit.pattern` on every call, and the word-boundary scan in `_getWordAtCursorStartEnd()` goes through it for both `lastIndexOf` and `indexOf`.

| Call site | Form | Status |
|---|---|---|
| `text_editing_value.dart` `_getWordAtCursorStartEnd()` | `wordSplitPatternForScan()` per call | Fixed by this fork |
| `autocompleter.dart` `_splitWords()` | `RegExp(RegExps.wordSplit.pattern)` inline | Already on the fresh-instance form |

The seam is marked `@visibleForTesting` because the hazard itself is not observable on the VM: the test pins the seam's contract (the pattern string matches `RegExps.wordSplit.pattern`) plus determinism of `wordAtCursor` / `wordToCursor` / `wordAtCursorStart` across repeated calls on one value. That is the honest limit of a VM-side regression test for a dart2js-specific defect.

Sources: [reg_exp.dart](lib/src/code/reg_exp.dart#L1-L3), [text_editing_value.dart](lib/src/code_field/text_editing_value.dart#L10-L18), [text_editing_value.dart](lib/src/code_field/text_editing_value.dart#L59-L67), [autocompleter.dart](lib/src/autocomplete/autocompleter.dart#L127-L133), [word_boundary_pattern_test.dart](test/src/code_field/word_boundary_pattern_test.dart#L6-L20)

## Compiling for the Web at All — A `dart:io`-Free Graph

None of the above matters if the package cannot be compiled for the web, and for most of this fork's life it could not. `pub.dev` derived the platform tags from the dependency graph and reported `android, ios, linux, macos, windows` — no `web` — because a single dependency, `autotrie`, re-exported a base file whose first line was `import 'dart:io'`, and `dart:io` has no web implementation. Anything that reached the autocompleter therefore failed to compile for the web.

The resolution was to remove the reason rather than declare the platform: `autotrie` was replaced by an in-house engine at `lib/src/autocomplete/auto_complete.dart`, carrying only the in-memory surface (`AutoComplete`, `SortEngine.entriesOnly`, the trie) and dropping `fromFile` / `persist` / `changedSincePersist`, the three members that needed `dart:io` and `hive`. `hive` left the graph with it. `pubspec.yaml` now declares all six platforms explicitly, so the claim cannot silently regress the next time a dependency that reaches `dart:io` is added.

Sources: [pubspec.yaml](pubspec.yaml#L20-L30), [README.md](README.md#L58-L63), [auto_complete.dart](lib/src/autocomplete/auto_complete.dart#L1-L9), [implement.md](.specify/chores/list-web-as-supported-platform/implement.md#L10-L31)

The verification is the same tool `pub.dev` itself uses — `pana --source path . --json` — which now reports `android ios linux macos web windows`. The declaration in `pubspec.yaml` is the guard against regression; the `pana` run is the evidence that the declaration is true rather than aspirational.

Sources: [implement.md](.specify/chores/list-web-as-supported-platform/implement.md#L18-L23), [CHANGELOG.md](CHANGELOG.md#L505-L527)

## Tabs, CanvasKit and the HTML Renderer

Two separate faults travel under the "tab renders as tofu" name, and only one of them needed code. The first was a Flutter rendering bug — CanvasKit had no glyph for `\t` (flutter/flutter#79153), fixed on the master channel in September 2022, well before this fork's Flutter floor. The second is a tab reaching the text at all: upstream's mitigation was to never let one through, converting tabs to spaces on load and on Tab keypress, and this fork keeps both.

| Conversion point | Location | Trigger |
|---|---|---|
| Load / `fullText` | `_replaceTabsWithSpacesIfNeeded` | Only when a `TabModifier` is among `modifiers` |
| Normal value assignment | `value=` transform block | `_isTabReplacementEnabled` |
| IME composition branch | `value=`, composition path | `_isTabReplacementEnabled && hasTextChanged` |

The composition branch is the one that was added later and is the interesting one: that branch exists to preserve platform-provided editing state and deliberately applies no editor transforms, so a tab arriving inside a composition update (a paste into a composing region is the realistic shape) used to go straight into the document and render as tofu. The conversion now runs there too, before the hidden-ranges early return, so the platform value and the code built from it cannot disagree about tabs.

Sources: [code_controller.dart](lib/src/code_field/code_controller.dart#L1335-L1339), [code_controller.dart](lib/src/code_field/code_controller.dart#L402-L403), [code_controller.dart](lib/src/code_field/code_controller.dart#L908-L912), [code_controller.dart](lib/src/code_field/code_controller.dart#L983-L986), [fix.md](.specify/bugs/tab-tofu-canvaskit/fix.md#L16-L24)

Two supporting corrections in `tabsToSpaces` were required to make that safe: the composing range is now remapped past the tabs it spans (it was previously handed through unchanged, leaving stale offsets), and the selection is clamped to the text it points into, because a platform update can carry a selection past the end of its own text while a composition shrinks.

Sources: [text_editing_value.dart](lib/src/code_field/text_editing_value.dart#L108-L141), [fix.md](.specify/bugs/tab-tofu-canvaskit/fix.md#L53-L60)

The HTML renderer has a separate, still-open layout fault: with `--web-renderer html`, words shift chaotically (upstream #68), reproducible only when `TabModifier` is disabled. It is a renderer-layer text-layout bug, not something the editor's own code can correct.

Sources: [issue.md](.specify/bugs/html-renderer-word-shift/issue.md#L1-L24)

## What Was Removed — `webSpaceFix`

Not every web workaround survived. `CodeController` used to take a `webSpaceFix` parameter, added for flutter/flutter#77929; it was removed as a breaking change in 0.2.0, and the migration guide's first instruction for that version is to drop the argument.

Sources: [0.2.md](doc/migrating/0.2.md#L1-L5), [CHANGELOG.md](CHANGELOG.md#L995-L995)

The re_editor migration plan reached the same conclusion from the other direction: re_editor handles the web itself, and the JS workarounds were **kept anyway** on the grounds that they are harmless. That is the current posture — the shims are cheap, idempotent, and independent of which renderer is drawing the code.

Sources: [re_editor_migration_plan.md](doc/migrating/re_editor_migration_plan.md#L79-L79)

## How the Web Seams Are Tested — and What Is Not

The seams are tested at the level each one can be tested. The conditional façade is pinned by a test that calls `disableBuiltInSearchIfWeb` on the test platform and asserts it returns normally — proving the stub is compiled in and that the entry point does not touch the DOM off the web. The `RegExp` seam is pinned by the pattern-contract and determinism tests described above. The tab path is pinned by five tests covering load, a platform value update, a composition update, a composition commit, and the no-`TabModifier` opt-out.

| Seam | Test | What it actually proves |
|---|---|---|
| Conditional façade | `js_workarounds_test.dart` | Stub is compiled in; no DOM access off the web |
| `RegExp` reuse | `word_boundary_pattern_test.dart` | Seam contract + determinism (hazard itself is dart2js-only) |
| Tab conversion | `tab_tofu_canvaskit_test.dart`, `tabs_to_spaces_test.dart` | No tab survives load, platform update, or composition |
| `dart:io`-free graph | `pana` run (not CI) | Platform tags are real |

Two gaps are worth stating plainly. The CI pipeline runs `dart analyze`, `dart format`, `flutter test --coverage` and the coverage gate on `ubuntu-latest` — there is **no web build step**, so a change that breaks web compilation would not be caught by CI; the platform claim rests on the dependency graph and the `pubspec.yaml` declaration. And the web implementation file is deliberately excluded from the coverage helper (`find lib ! -name '*_web.dart'`), so the JS bodies are never executed by the suite.

Sources: [js_workarounds_test.dart](test/src/code_field/js_workarounds_test.dart#L1-L13), [tab_tofu_canvaskit_test.dart](test/src/code_field/tab_tofu_canvaskit_test.dart#L10-L60), [dart.yaml](.github/workflows/dart.yaml#L31-L75)

## Host Checklist

For an application embedding the editor on the web, the actionable surface is small:

| Symptom | Action |
|---|---|
| Browser find bar opens over the editor on Ctrl+F / F3 | Call `disableBuiltInSearchIfWeb()` once at startup (exported) |
| Red spellcheck squiggles over code | Nothing — `CodeField` installs the shim itself |
| A tab renders as a box | Confirm `TabModifier` is in `modifiers` (it is by default); do not remove it on web |
| Words shift while typing | Check the renderer; the HTML renderer has an open layout fault |
| Autocompletion suggestions wrong after repeated edits | Ensure no shared `RegExp` is handed to `String.split` in host code |

The first two rows are the only ones a host normally has to act on; the rest are properties of the package's own configuration and should be left at their defaults on the web.

Sources: [zuraffa_code_editor.dart](lib/zuraffa_code_editor.dart#L21-L22), [code_controller.dart](lib/src/code_field/code_controller.dart#L370-L378), [issue.md](.specify/bugs/html-renderer-word-shift/issue.md#L1-L24)

## Where to Go Next

The web seams sit downstream of the rendering and input pipeline, so the natural next reads are the renderer choice — [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield) — and the input path that the composition workaround protects, [Undo/Redo History & Text Editing Lifecycle](18-undo-redo-history-and-text-editing-lifecycle). For the autocompletion side of the `RegExp` seam, see [Autocompletion Engine & Custom Triggers](15-autocompletion-engine-and-custom-triggers); for the tab/`TabModifier` machinery, see [Keyboard Shortcuts & Code Modifiers](4-keyboard-shortcuts-and-code-modifiers). The verification story behind the coverage exclusions is covered in [Local CI, 100% Coverage Gate & Spec-Driven Workflow](20-local-ci-100-coverage-gate-and-spec-driven-workflow).