import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:highlight/highlight_core.dart';
import 'package:meta/meta.dart';

import '../../zuraffa_code_editor.dart';
import '../autocomplete/autocompleter.dart';
import '../code/code_edit_result.dart';
import '../code/key_event.dart';
import '../code_modifiers/insertion.dart';
import '../highlight/mode_patches.dart';
import '../highlight/sub_languages.dart';
import '../history/code_history_controller.dart';
import '../history/code_history_record.dart';
import '../presentation/code_search_controller.dart';
import '../search/result.dart';
import '../presentation/search_navigation_controller.dart';
import '../presentation/search_settings_controller.dart';
import '../single_line_comments/parser/single_line_comments.dart';
import '../util/string_util.dart';
import '../presentation/popup_controller.dart';
import 'actions/comment_uncomment.dart';
import 'actions/copy.dart';
import 'actions/dismiss.dart';
import 'actions/enter_key.dart';
import 'actions/indent.dart';
import 'actions/outdent.dart';
import 'actions/overtype.dart';
import 'actions/redo.dart';
import 'actions/search.dart';
import 'actions/tab.dart';
import 'actions/undo.dart';
import 'search_result_highlighted_builder.dart';
import 'span_builder.dart';

part 'code_controller/text_editing.dart';
part 'code_controller/search_analysis.dart';
part 'code_controller/lines_spans_keys.dart';

/// Everything [CodeController.buildTextSpan] reads, in one value.
///
/// A record rather than a class so the comparison is the language's own
/// structural `==`, which is exactly the semantics this key needs:
/// [TextStyle], [SearchResult] and the navigation index implement value
/// equality, and the three components that do not — [Code], [CodeThemeData]
/// and [Mode] — compare by identity. Picking that per component by hand is how
/// a cache key gets one of them wrong, and a key that is wrong is not a slower
/// version of this feature: `RenderParagraph` trusts an identical span
/// unconditionally (`rendering/paragraph.dart`,
/// `case RenderComparison.identical: return;`), so a hit on an unchanged key
/// paints a stale tree.
///
/// A component missing from here is a stale render; a component here that never
/// changes is only a missed cache hit. So the list is every input the build
/// reads, and the tests assert each one is load-bearing.
typedef _SpanCacheKey = ({
  Code code,
  TextStyle? style,
  CodeThemeData? theme,
  Mode? language,
  SearchResult searchResult,
  int? currentMatchIndex,
});

class CodeController extends TextEditingController {
  Mode? _language;

  /// A highlight language to parse the text with
  ///
  /// Setting a language will change the analyzer to [DefaultLocalAnalyzer].
  ///
  /// Any [Mode] works, including one this package does not ship: the controller
  /// registers the mode it is handed under a key of its own and parses with that
  /// key, so an unlisted language highlights without any extra call. Do
  /// **not** call `highlight.registerLanguage` yourself — the name you pick is
  /// not the key the controller parses with, so that registration is either
  /// unused or, if you happened to collide with the controller's synthetic key,
  /// actively harmful. Hand your mode straight to `language` and it is used.
  Mode? get language => _language;

  set language(Mode? language) {
    setLanguage(language, analyzer: const DefaultLocalAnalyzer());
  }

  /// Whether the document is parsed for syntax highlighting.
  ///
  /// Off by default, and the default is what makes a large document usable.
  /// The parse is quadratic in the document's length — the highlighter merges
  /// the text of a whole unmatched stretch into one node, and every merge
  /// copies the string merged so far — so a fifty thousand line file takes
  /// the better part of a minute to open, and every keystroke pays it again.
  ///
  /// Nothing needs it: the re_editor renderer highlights the code itself, and
  /// the folding and the service comments are found in the raw text when
  /// there is no highlight to read them from. The text field renderer does
  /// need it, because it draws the code with the highlighted spans, so it
  /// turns the flag on while it is mounted.
  bool get highlightEnabled => _highlightEnabled;

  bool _highlightEnabled;

  set highlightEnabled(bool enabled) {
    if (enabled == _highlightEnabled) {
      return;
    }

    _highlightEnabled = enabled;
    _updateCode(_code.text);
    notifyListeners();
  }

  /// Turns the package's own highlight on or off without notifying anybody.
  ///
  /// A field that changes the flag while the framework is building — before
  /// its first build, or in a dependency change — uses this. The build that
  /// follows reads the new code, so there is nothing to notify, and a
  /// notification would arrive while the framework is building, which it
  /// refuses with "setState() or markNeedsBuild() called during build".
  void setHighlightEnabledSilently(bool enabled) {
    if (enabled == _highlightEnabled) {
      return;
    }

    _highlightEnabled = enabled;
    _updateCode(_code.text);
  }

  /// `CodeController` uses [analyzer] to generate issues
  /// that are displayed in gutter widget.
  ///
  /// Calls [AbstractAnalyzer.analyze] after change with 500ms debounce.
  AbstractAnalyzer get analyzer => _analyzer;
  AbstractAnalyzer _analyzer;

  set analyzer(AbstractAnalyzer analyzer) {
    if (_analyzer == analyzer) {
      return;
    }

    _analyzer = analyzer;
    unawaited(analyzeCode());
  }

  AnalysisResult analysisResult;
  String _lastAnalyzedText = '';
  Timer? _debounce;

  final AbstractNamedSectionParser? namedSectionParser;
  Set<String> _readOnlySectionNames;

  /// A map of specific regexes to style
  final Map<String, TextStyle>? patternMap;

  /// Common editor params such as the size of a tab in spaces
  ///
  /// Will be exposed to all [modifiers]
  final EditorParams params;

  /// A list of code modifiers
  /// to dynamically update the code upon certain keystrokes.
  final List<CodeModifier> modifiers;

  final bool _isTabReplacementEnabled;

  /* Computed members */
  String _languageId = '';

  ///Contains names of named sections, those will be visible for user.
  ///If it is not empty, all another code except specified will be hidden.
  Set<String> _visibleSectionNames = {};

  /// Makes the text un-editable, but allows to set the full text.
  /// Focusing and moving the selection inside of a [CodeField] will
  /// still be possible.
  final bool readOnly;

  String get languageId => _languageId;

  Code _code;

  /// The selection a fold truncated, kept in full-text coordinates.
  ///
  /// Set by [_getValueWithCode] and cleared by anything that re-establishes
  /// the selection in the visible text: a change from the field, or an edit
  /// of its own. See [_getValueWithCode].
  TextSelection? _selectionHiddenByFold;

  final _styleList = <TextStyle>[];
  final _modifierMap = <String, CodeModifier>{};

  /// Modifiers that react to a character being removed, keyed by that character
  /// — the deletion counterpart of [_modifierMap]. See
  /// [CodeModifier.deletesChar].
  final _deletionModifierMap = <String, CodeModifier>{};

  /// Commands the suggestion popup.
  ///
  /// The popup is a *view of state this controller owns* — which completions
  /// exist, whether they are showing, which one is selected — so every move it
  /// makes is driven from here rather than from the widget that paints it.
  /// The call sites, and why each exists:
  ///
  /// - [_onKeyDownRepeat] — arrow keys move the selection;
  /// - [onEnterKeyAction] and [onTabKeyAction] — enter/tab commit the selected
  ///   completion, which reads as inserting a word here;
  /// - [insertSelectedWord] — hides the popup once the word is in;
  /// - `set value` — a selection change or the end of an IME composition
  ///   dismisses suggestions, because the text they were computed from moved;
  /// - [generateSuggestions] — shows or hides after recomputing;
  /// - [_dismissSuggestions] — honours the popup's own `enabled` gate.
  ///
  /// The popup is wired to the field by `CodeField`, which listens for changes
  /// here to insert or remove its overlay. A host does not need to touch this
  /// to theme the popup: `CodeField.suggestionItemBuilder` builds its rows and
  /// `CodeField.autocompleteBackground` sets its background, both without
  /// reaching into this controller.
  late PopupController popupController;
  final autocompleter = Autocompleter();

  /// Autocomplete triggers a host registers to be asked for suggestions when
  /// their [CustomAutocompleteTrigger.trigger] is typed on the caret's own line
  /// (#88).
  ///
  /// An armed trigger replaces the keyword completer for that evaluation. The
  /// list is read on every evaluation, so replacing it — or mutating it in
  /// place — takes effect on the next keystroke. Empty by default, which leaves
  /// the keyword completer's behaviour untouched.
  List<CustomAutocompleteTrigger> customAutocompleteTriggers = const [];

  /// Set when a suggestion from a custom trigger is committed, and consumed by
  /// the [generateSuggestions] call that commit's own write makes.
  ///
  /// The set and the consume happen in one call stack — [insertSelectedWord]
  /// sets it immediately before its value write, and `set value` calls
  /// `generateSuggestions` synchronously up to its first `await`, which is past
  /// both the read and the clear. So the flag is never still set once control
  /// returns: a host that moves the caret and types again re-arms as normal, and
  /// no second clearing site is needed.
  bool _acceptedFromCustomTrigger = false;
  late final historyController = CodeHistoryController(codeController: this);

  @internal
  late final searchController = CodeSearchController(codeController: this);

  SearchSettingsController get _searchSettingsController =>
      searchController.settingsController;

  SearchNavigationController get _searchNavigationController =>
      searchController.navigationController;

  @internal
  SearchResult fullSearchResult = SearchResult.empty;

  /// The last [TextSpan] returned from [buildTextSpan].
  ///
  /// This can be used in tests to make sure that the updated text  was actually
  /// requested by the widget and thus notifications are done right.
  ///
  /// Note that with the span cache in [buildTextSpan], a non-changing call does
  /// not request the text at all — it returns the cached span. So this field
  /// says which span was last *served*, not which was last *built*.
  @visibleForTesting
  TextSpan? lastTextSpan;

  /// What [_cachedTextSpan] was built from, and the span itself.
  ///
  /// One entry, replaced on the first call whose inputs differ. See
  /// [_SpanCacheKey].
  _SpanCacheKey? _spanCacheKey;
  TextSpan? _cachedTextSpan;

  /// Tints the background of individual lines.
  ///
  /// Called once per rendered line with the line's index in the full, unfolded
  /// buffer — 0-based, the same coordinate space as [Issue.line] and
  /// [FoldableBlock.firstLine]. Return the colour to tint that line's row with,
  /// or null to leave it untinted.
  ///
  /// The tint covers the full width of the line's row, including the stretch
  /// past the last character, and it sits behind the editor's search-match
  /// highlighting, which still wins on a matched run. Lines inside a folded
  /// block or a hidden section are not rendered, so the builder is not called
  /// for them.
  ///
  /// Left null, the editor renders exactly as it does without this field: the
  /// background layer is not built at all. Reassign it and notify listeners to
  /// re-render.
  ///
  /// A line index is not a character offset, so following the cursor means
  /// converting the caret's offset first. [currentLineColor] does that
  /// conversion and is the easier way to write this:
  ///
  /// ```dart
  /// controller.currentLineColor = Colors.yellow.withValues(alpha: 0.1);
  /// ```
  Color? Function(int lineIndex)? lineBackgroundBuilder;

  /// Tints the background of the line the caret is on, across the full width of
  /// that line's row — VSCode's `editor.renderLineHighlight: all`.
  ///
  /// The tint follows the caret as it moves, by whatever moves it: typing,
  /// tapping, arrow keys, or assigning a new selection to this controller.
  /// "The line the caret is on" is the line of [TextSelection.extentOffset] —
  /// the end that moves, so a shift-arrow from line 2 down to line 10
  /// highlights line 10, the caret, and not line 2, the anchor. With a
  /// collapsed caret — the common case — the two are the same line. A selection
  /// spanning several lines is tinted on the caret's line only, never across
  /// the whole selection.
  ///
  /// The offset-to-line conversion is the editor's job, not a host's: it uses
  /// `Code.lines.characterIndexToLineIndex`, which maps a character offset onto
  /// the line's index in the full, unfolded buffer. A caret at the very end of
  /// the text counts as being on the last line. A caret with no selection at
  /// all — the `-1` offset an untouched [TextEditingValue] carries — and a
  /// caret whose offset is past the text while the code catches up with an
  /// edit both tint nothing.
  ///
  /// Composes with [lineBackgroundBuilder], and the builder wins: for each line
  /// the builder's answer is used when it returns one, and this colour fills in
  /// only the lines the builder leaves null. A host that already tints specific
  /// lines therefore keeps that behaviour and gains a cursor follower underneath
  /// it.
  ///
  /// Left null — and with [lineBackgroundBuilder] also null — the editor
  /// renders exactly as it does without either field: the background layer is
  /// not built at all.
  Color? currentLineColor;

  bool _disposed = false;

  /// Whether [dispose] has already run.
  ///
  /// A widget that changes the controller's settings after the frame it
  /// scheduled them in must check this: the controller may have been disposed
  /// in between, and it is the widget that owns the controller who disposes
  /// it.
  bool get isDisposed => _disposed;

  /// Whether typing replaces the character after the caret (overtype) instead
  /// of inserting in front of it.
  ///
  /// Starts false: the editor inserts. The Insert key toggles it while the
  /// field is focused, and the host can read or set it directly.
  ///
  /// Only a plain one-character keystroke at a collapsed caret replaces: an
  /// edit a code modifier transforms (auto-pairing, smart indent), a deletion,
  /// a paste, or a caret at the end of the text all behave as they do in
  /// insert mode.
  bool isOvertypeMode = false;

  /// Flips [isOvertypeMode]. Wired to the Insert key by
  /// `ToggleOvertypeAction`.
  void toggleOvertypeMode() {
    isOvertypeMode = !isOvertypeMode;
  }

  late final actions = <Type, Action<Intent>>{
    CommentUncommentIntent: CommentUncommentAction(controller: this),
    CopySelectionTextIntent: CopyAction(controller: this),
    IndentIntent: IndentIntentAction(controller: this),
    OutdentIntent: OutdentIntentAction(controller: this),
    RedoTextIntent: RedoAction(controller: this),
    UndoTextIntent: UndoAction(controller: this),
    SearchIntent: SearchAction(controller: this),
    DismissIntent: CustomDismissAction(controller: this),
    EnterKeyIntent: EnterKeyAction(controller: this),
    TabKeyIntent: TabKeyAction(controller: this),
    ToggleOvertypeIntent: ToggleOvertypeAction(controller: this),
  };

  static const defaultCodeModifiers = [
    IndentModifier(),
    CloseBlockModifier(),
    TabModifier(),
    OutdentModifier(),
    InsertionCodeModifier.backticks,
    InsertionCodeModifier.braces,
    InsertionCodeModifier.brackets,
    InsertionCodeModifier.doubleQuotes,
    InsertionCodeModifier.parentheses,
    InsertionCodeModifier.singleQuotes,
  ];

  CodeController({
    String? text,
    Mode? language,
    AbstractAnalyzer analyzer = const DefaultLocalAnalyzer(),
    this.namedSectionParser,
    this._readOnlySectionNames = const {},
    Set<String> visibleSectionNames = const {},
    this.analysisResult = const AnalysisResult(issues: []),
    this.patternMap,
    this.readOnly = false,
    this.params = const EditorParams(),
    this.modifiers = defaultCodeModifiers,
    this._highlightEnabled = false,
  }) : _analyzer = analyzer,
       _code = Code.empty,
       _isTabReplacementEnabled = modifiers.any((e) => e is TabModifier) {
    setLanguage(language, analyzer: analyzer);
    this.visibleSectionNames = visibleSectionNames;
    _code = _createCode(text ?? '');
    fullText = text ?? '';

    addListener(_scheduleAnalysis);
    addListener(_updateSearchResult);
    _searchSettingsController.addListener(_updateSearchResult);
    // This listener is called when search controller notifies about
    // showing or hiding the search popup.
    searchController.addListener(_updateSearchResult);

    // Create modifier map
    for (final el in modifiers) {
      final deletesChar = el.deletesChar;

      if (deletesChar != null) {
        _deletionModifierMap[deletesChar] = el;
      } else {
        _modifierMap[el.char] = el;
      }
    }

    // Build styleRegExp
    final patternList = <String>[];
    if (patternMap != null) {
      patternList.addAll(patternMap!.keys.map((e) => '($e)'));
      _styleList.addAll(patternMap!.values);
    }

    popupController = PopupController(onCompletionSelected: insertSelectedWord);

    unawaited(analyzeCode());
  }

  void _updateSearchResult() {
    final result = searchController.search(
      code,
      settings: _searchSettingsController.value,
    );

    if (result == fullSearchResult) {
      return;
    }

    fullSearchResult = result;
    notifyListeners();
  }

  void _scheduleAnalysis() {
    _debounce?.cancel();

    if (_lastAnalyzedText == _code.text) {
      // If the last analyzed code is the same as current code
      // we don't need to analyze it again.
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 500), () async {
      await analyzeCode();
    });
  }

  Future<void> analyzeCode() async {
    final codeSentToAnalysis = _code;
    final AnalysisResult result;
    try {
      result = await _analyzer.analyze(codeSentToAnalysis);
    } on Exception {
      // Analysis is best effort: a DartPad outage or stall keeps the last
      // good result instead of surfacing an unhandled async error from the
      // unawaited callers.
      return;
    }

    if (_code.text != codeSentToAnalysis.text) {
      // If the code has been changed before we got analysis result, discard it.
      // This happens on request race condition.
      return;
    }

    if (_disposed) {
      return;
    }

    analysisResult = result;
    _lastAnalyzedText = codeSentToAnalysis.text;
    notifyListeners();
  }

  void setLanguage(Mode? language, {required AbstractAnalyzer analyzer}) {
    if (language == _language) {
      return;
    }

    if (language != null) {
      _languageId = language.hashCode.toString();
      highlight.registerLanguage(_languageId, modeToRegister(language));
      _registerSubLanguages(language);
    }

    _language = language;
    autocompleter.mode = language;
    _updateCode(_code.text);
    this.analyzer = analyzer;
    notifyListeners();
  }

  /// Sets a specific cursor position in the text
  void setCursor(int offset) {
    selection = TextSelection.collapsed(offset: offset);
  }

  /// Replaces the current [selection] by [str]
  void insertStr(String str) {
    _replaceRange(selection.start, selection.end, str);
  }

  /// Remove the char just before the cursor or the selection
  void removeChar() {
    if (selection.start < 1) {
      return;
    }

    _replaceRange(selection.start - 1, selection.start, '');
  }

  /// Remove the selected text
  void removeSelection() {
    _replaceRange(selection.start, selection.end, '');
  }

  /// Remove the selection or last char if the selection is empty
  void backspace() {
    if (selection.start < selection.end) {
      removeSelection();
    } else {
      removeChar();
    }
  }

  KeyEventResult onKey(KeyEvent event) {
    if (hasActiveComposition) {
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      return _onKeyDownRepeat(event);
    }

    return KeyEventResult.ignored; // The framework will handle.
  }

  /// Whether the platform reports an in-progress IME composition,
  /// e.g. Chinese pinyin or Japanese kana input.
  ///
  /// While composing, the code text and the selection are owned by the
  /// platform: applying diff-based transforms or shortcuts on top of it
  /// corrupts the composition commit.
  static bool _hasActiveComposing(TextRange composing) {
    return composing.isValid && !composing.isCollapsed;
  }

  bool get hasActiveComposition {
    return _hasActiveComposing(value.composing);
  }

  void onEnterKeyAction() {
    if (hasActiveComposition) {
      return;
    }

    if (popupController.shouldShow) {
      insertSelectedWord();
      return;
    }

    final currentMatchIndex =
        _searchNavigationController.value.currentMatchIndex;

    if (searchController.shouldShow && currentMatchIndex != null) {
      final fullSelection = code.hiddenRanges.recoverSelection(selection);
      final currentMatch = fullSearchResult.matches[currentMatchIndex];

      if (fullSelection.start == currentMatch.start &&
          fullSelection.end == currentMatch.end) {
        _searchNavigationController.moveNext();
        return;
      }
    }

    insertStr('\n');
  }

  void onTabKeyAction() {
    if (hasActiveComposition) {
      return;
    }

    if (popupController.shouldShow) {
      insertSelectedWord();
      return;
    }

    insertStr(' ' * params.tabSpaces);
  }

  /// Copies the selection to the clipboard.
  ///
  /// The lines a fold hides are copied with it: the selection is recovered
  /// over the hidden ranges first, so what lands on the clipboard is what
  /// the document holds and not what is on the screen.
  Future<void> copySelection() =>
      CopyAction(controller: this).invoke(CopySelectionTextIntent.copy);

  /// Copies the selection to the clipboard and removes it from the document.
  ///
  /// The lines a fold hides are removed with it, for the same reason they
  /// are copied with it.
  Future<void> cutSelection() => CopyAction(
    controller: this,
  ).invoke(const CopySelectionTextIntent.cut(SelectionChangedCause.keyboard));

  /// Inserts the word selected from the list of completions
  void insertSelectedWord() {
    final previousSelection = selection;
    final selectedWord = popupController.getSelectedWord();
    final armedTrigger = _armedCustomTrigger();
    final startPosition = armedTrigger?.prefixStart ?? value.wordAtCursorStart;
    final currentWord = armedTrigger == null
        ? value.wordAtCursor
        : text.substring(armedTrigger.prefixStart, selection.start);

    if (startPosition == null || currentWord == null) {
      popupController.hide();
      return;
    }

    final endReplacingPosition = startPosition + currentWord.length;
    final endSelectionPosition = startPosition + selectedWord.length;

    var additionalSpaceIfEnd = '';
    var offsetIfEndsWithSpace = 1;
    if (text.length < endReplacingPosition + 1) {
      additionalSpaceIfEnd = ' ';
    } else {
      final charAfterText = text[endReplacingPosition];
      if (charAfterText != ' ' &&
          !StringUtil.isDigit(charAfterText) &&
          !StringUtil.isLetterEng(charAfterText)) {
        // ex. case ';' or other finalizer, or symbol
        offsetIfEndsWithSpace = 0;
      }
    }

    final replacedText = text.replaceRange(
      startPosition,
      endReplacingPosition,
      '$selectedWord$additionalSpaceIfEnd',
    );

    final adjustedSelection = previousSelection.copyWith(
      baseOffset: endSelectionPosition + offsetIfEndsWithSpace,
      extentOffset: endSelectionPosition + offsetIfEndsWithSpace,
    );

    // The write below puts the chosen word into the prefix the trigger matched
    // and leaves the trigger itself in the text, so this commit's own value
    // change would re-arm that trigger and put the popup straight back up. The
    // one-shot is set *before* the write so that the commit's own
    // `generateSuggestions` call is the one that consumes it.
    if (armedTrigger != null) {
      _acceptedFromCustomTrigger = true;
    }

    value = TextEditingValue(text: replacedText, selection: adjustedSelection);

    popupController.hide();
  }

  String get fullText => _code.text;

  set fullText(String fullText) {
    _updateCodeIfChanged(_replaceTabsWithSpacesIfNeeded(fullText));
    // The new text carries a selection of its own, so any selection a fold
    // truncated from the previous document is superseded by it.
    _selectionHiddenByFold = null;
    super.value = TextEditingValue(text: _code.visibleText);
  }

  @override
  set value(TextEditingValue newValue) {
    final hadActiveCompositionInOldValue = hasActiveComposition;
    final hasTextChanged = newValue.text != super.value.text;
    final hasSelectionChanged = newValue.selection != super.value.selection;
    final hasComposingChanged = newValue.composing != super.value.composing;
    final hasActiveComposingInNewValue = _hasActiveComposing(
      newValue.composing,
    );

    if (!hasTextChanged && !hasSelectionChanged && !hasComposingChanged) {
      return;
    }

    // A change from the field re-establishes the selection in the visible
    // text, so whatever a fold had truncated is no longer what the user is
    // pointing at.
    _selectionHiddenByFold = null;

    if (hasActiveComposingInNewValue || hadActiveCompositionInOldValue) {
      if (readOnly && hasTextChanged) {
        return;
      }

      // A tab is not an editor transform: it is a character no font the editor
      // can rely on draws (flutter/flutter#79153), so it is converted here too,
      // where the rest of the value setter converts it. This must precede the
      // hidden-ranges early return below, which would otherwise pass a raw tab
      // straight through whenever a block is folded.
      if (_isTabReplacementEnabled && hasTextChanged) {
        newValue = newValue.tabsToSpaces(params.tabSpaces);
      }

      // Rebuilding the full text from the visible text would silently drop
      // folded content; the diff path maps the edit into the full text.
      if (hasTextChanged && code.hiddenRanges.ranges.isNotEmpty) {
        historyController.beforeCodeControllerValueChanged(
          code: _code,
          selection: newValue.selection,
          isTextChanging: true,
        );
        super.value = newValue;
        return;
      }

      // During IME composition, preserve platform-provided editing state
      // and avoid applying editor transforms that may break composition commit.
      // Keep internal code state in sync so highlighted rendering doesn't drift.
      if (hasTextChanged) {
        _updateCodeIfChanged(newValue.text);
      }

      // The update that ends a composition is a commit: the popup's
      // suggestions were computed from the pre-composition text and must
      // not survive it.
      if (hadActiveCompositionInOldValue && !hasActiveComposingInNewValue) {
        popupController.hide();
      }

      super.value = newValue;
      return;
    }

    if (hasTextChanged) {
      final loc = _insertedLoc(text, newValue.text);

      if (loc != null) {
        final char = newValue.text[loc];
        final modifier = _modifierMap[char];
        final val = modifier?.updateString(text, selection, params);

        if (val != null) {
          // Update newValue
          newValue = newValue.copyWith(
            text: val.text,
            selection: val.selection,
          );
        }
      } else {
        // A deletion removes a character instead of inserting one, so there is
        // no typed character to key the dispatch on. The character that was
        // removed stands in for it — see CodeModifier.deletesChar.
        final newSel = newValue.selection;
        final candidate = newSel.isCollapsed ? newSel.start : -1;
        final modifier = candidate >= 0 && candidate < text.length
            ? _deletionModifierMap[text[candidate]]
            : null;

        // The probe above uses the unverified index; _deletedLoc still
        // confirms the deletion before updateString runs.
        if (modifier != null &&
            _deletedLoc(text, newValue.text, newSel) != null) {
          final val = modifier.updateString(text, selection, params);

          if (val != null) {
            newValue = newValue.copyWith(
              text: val.text,
              selection: val.selection,
            );
          }
        }
      }

      if (_isTabReplacementEnabled) {
        newValue = newValue.tabsToSpaces(params.tabSpaces);
      }

      if (isOvertypeMode && !readOnly) {
        newValue = _overtypedValue(newValue) ?? newValue;
      }

      final editResult = _getEditResultNotBreakingReadOnly(newValue);

      if (editResult == null) {
        return;
      }

      final selectionSnapshot = code.hiddenRanges.recoverSelection(
        newValue.selection,
      );
      _updateCodeIfChanged(
        editResult.fullTextAfter,
        changedOldLines: editResult.linesChanged,
      );

      if (newValue.text != _code.visibleText) {
        if (!newValue.selection.isCollapsed &&
            newValue.text.length > _code.visibleText.length) {
          // Manually typed in a text that has become a hidden range.
          newValue = newValue.replacedText(_code.visibleText);
        } else {
          // A paste, or a folded block is unfolded: the framework's caret
          // offset is meaningful in the full text — keep it.
          newValue = TextEditingValue(
            text: _code.visibleText,
            selection: _code.hiddenRanges.cutSelection(selectionSnapshot),
          );
        }
      }

      // Uncomment this to see the hidden text in the console
      // as you change the visible text.
      //print('\n\n${_code.text}');
    }

    historyController.beforeCodeControllerValueChanged(
      code: _code,
      selection: newValue.selection,
      isTextChanging: hasTextChanged,
    );

    super.value = newValue;

    if (hasTextChanged) {
      autocompleter.blacklist = [newValue.wordAtCursor ?? ''];
      autocompleter.setText(this, text);
      unawaited(generateSuggestions());
    } else if (hasSelectionChanged) {
      popupController.hide();
    }
  }

  void applyHistoryRecord(CodeHistoryRecord record) {
    _code = record.code.foldedAs(_code);
    final fullSelection = record.code.hiddenRanges.recoverSelection(
      record.selection,
    );
    final cutSelection = _code.hiddenRanges.cutSelection(fullSelection);

    // The record carries its own selection, so any selection a fold truncated
    // is superseded by it.
    _selectionHiddenByFold = null;

    super.value = TextEditingValue(
      text: code.visibleText,
      selection: cutSelection,
    );
  }

  void outdentSelection() {
    final tabSpaces = params.tabSpaces;
    if (selection.start == -1 || selection.end == -1) {
      return;
    }

    modifySelectedLines((line) {
      if (line == '\n') {
        return line;
      }

      if (line.length < tabSpaces) {
        return line.trimLeft();
      }

      final subStr = line.substring(0, tabSpaces);
      if (subStr == ' ' * tabSpaces) {
        return line.substring(tabSpaces, line.length);
      }
      return line.trimLeft();
    });
  }

  void indentSelection() {
    final tabSpaces = params.tabSpaces;
    final tab = ' ' * tabSpaces;
    final lines = _code.lines.lines;
    if (selection.start == -1 || selection.end == -1) {
      return;
    }

    if (selection.isCollapsed) {
      final fullPosition = _code.hiddenRanges.recoverPosition(
        selection.start,
        placeHiddenRanges: TextAffinity.downstream,
      );
      final lineIndex = _code.lines.characterIndexToLineIndex(fullPosition);
      final columnIndex = fullPosition - lines[lineIndex].textRange.start;
      final insert = ' ' * (tabSpaces - (columnIndex % tabSpaces));
      value = value.replaced(selection, insert);
      return;
    }

    modifySelectedLines((line) {
      if (line == '\n') {
        return line;
      }
      return tab + line;
    });
  }

  /// Comments out or uncomments the currently selected lines.
  ///
  /// Doesn't affect empty lines.
  ///
  /// If any of the selected lines is not a single line comment:
  /// adds one level of single line comment to every selected line.
  ///
  /// If all of the selected lines are single line comments:
  /// removes one level of single line comment from every selected line.
  ///
  /// When commenting out, adds `// ` or `# ` (or another symbol depending on a language) with a space after.
  /// Removes these spaces on uncommenting.
  /// (if there are no spaces just removes the comments)
  ///
  /// The method doesn't account for multiline comments
  /// and treats them as a normal text (not a comment).
  void commentOutOrUncommentSelection() {
    if (_anySelectedLineUncommented()) {
      _commentOutSelectedLines();
    } else {
      _uncommentSelectedLines();
    }
  }

  /// Filters the lines that have at least one character selected.
  ///
  /// IMPORTANT: this method also changes the selection to be:
  /// start: start of the first selected line
  /// end: end of the last line
  ///
  /// Folded blocks are considered to be selected
  /// if they are located between start and end of a selection.
  ///
  /// [modifierCallback] - transformation function that modifies the line.
  /// `line` in the callback contains '\n' symbol at the end, except for the last line of the document.
  // TODO(yescorp): need to preserve folding..
  void modifySelectedLines(String Function(String line) modifierCallback) {
    if (readOnly) {
      return;
    }

    if (selection.start == -1 || selection.end == -1) {
      return;
    }

    final lineRange = getSelectedLineRange();

    // Apply modification to the selected lines.
    final modifiedLinesBuffer = StringBuffer();
    for (int i = lineRange.start; i < lineRange.end; i++) {
      // Cancel modification entirely if any of the lines is readOnly.
      if (_code.lines.lines[i].isReadOnly) {
        return;
      }
      final modifiedString = modifierCallback(_code.lines.lines[i].text);
      modifiedLinesBuffer.write(modifiedString);
    }

    final modifiedLinesString = modifiedLinesBuffer.toString();

    final firstLineStart = _code.lines.lines[lineRange.start].textRange.start;
    final lastLineEnd = _code.lines.lines[lineRange.end - 1].textRange.end;

    // Replace selected lines with modified ones.
    final finalFullText = _code.text.replaceRange(
      firstLineStart,
      lastLineEnd,
      modifiedLinesString,
    );

    _updateCodeIfChanged(finalFullText);

    final finalFullSelection = TextSelection(
      baseOffset: firstLineStart,
      extentOffset: firstLineStart + modifiedLinesString.length,
    );
    final finalVisibleSelection = _code.hiddenRanges.cutSelection(
      finalFullSelection,
    );

    // TODO(yescorp): move to the listener both here and in `set value`
    //  or come up with a different approach
    historyController.beforeCodeControllerValueChanged(
      code: _code,
      selection: finalVisibleSelection,
      isTextChanging: true,
    );

    // The edit selects the modified lines, so any selection a fold truncated
    // is superseded by that new selection.
    _selectionHiddenByFold = null;

    super.value = TextEditingValue(
      text: _code.visibleText,
      selection: finalVisibleSelection,
    );
  }

  TextRange getSelectedLineRange() {
    final firstChar = _code.hiddenRanges.recoverPosition(
      selection.start,
      placeHiddenRanges: TextAffinity.downstream,
    );
    final lastChar = _code.hiddenRanges.recoverPosition(
      // To avoid including the next line if `\n` is selected.
      selection.isCollapsed ? selection.end : selection.end - 1,
      placeHiddenRanges: TextAffinity.downstream,
    );

    final firstLineIndex = _code.lines.characterIndexToLineIndex(firstChar);
    final lastLineIndex = _code.lines.characterIndexToLineIndex(lastChar);

    return TextRange(start: firstLineIndex, end: lastLineIndex + 1);
  }

  Code get code => _code;

  /// Shows or hides the suggestion popup for the text under the caret.
  ///
  /// A registered [customAutocompleteTriggers] entry whose [trigger] appears on
  /// the caret's own line takes precedence over the keyword completer: its
  /// callback owns the list, and the blacklist is not applied to it — the
  /// blacklist is the keyword path's `wordAtCursor` concern. With no trigger
  /// armed, the keyword completer runs exactly as it did before triggers
  /// existed, including hiding the popup on an empty result.
  Future<void> generateSuggestions() async {
    final armedTrigger = _acceptedFromCustomTrigger
        ? null
        : _armedCustomTrigger();
    _acceptedFromCustomTrigger = false;

    if (armedTrigger != null) {
      final suggestions = <String>[];
      try {
        suggestions.addAll(
          await armedTrigger.trigger.getSuggestions(
            text.substring(armedTrigger.prefixStart, selection.start),
          ),
        );
      } on Exception {
        // A misbehaving host callback must not crash the editor.
      }
      _showSuggestionsOrHide(suggestions);
      return;
    }

    final prefix = value.wordToCursor;
    if (prefix == null) {
      popupController.hide();
      return;
    }

    _showSuggestionsOrHide(
      (await autocompleter.getSuggestions(prefix)).toList(growable: false),
    );
  }

  void foldAt(int line) {
    final newCode = _code.foldedAt(line);
    super.value = _getValueWithCode(newCode);

    _code = newCode;
  }

  void unfoldAt(int line) {
    final newCode = _code.unfoldedAt(line);
    super.value = _getValueWithCode(newCode);

    _code = newCode;
  }

  /// Folds [blocks] in one pass: one new [Code], one value assignment and
  /// one listener notification, regardless of how many blocks are folded.
  ///
  /// A block that is already folded, or that the current code no longer
  /// holds, is skipped. When nothing remains to fold, no value is assigned.
  void foldBlocks(Iterable<FoldableBlock> blocks) {
    var newCode = _code;

    for (final block in blocks) {
      newCode = newCode.foldedBlock(block);
    }

    if (identical(newCode, _code)) {
      return;
    }

    super.value = _getValueWithCode(newCode);

    _code = newCode;
  }

  Set<String> get readOnlySectionNames => _readOnlySectionNames;

  set readOnlySectionNames(Set<String> newValue) {
    _readOnlySectionNames = newValue;
    _updateCode(_code.text);

    notifyListeners();
  }

  Set<String> get visibleSectionNames => _visibleSectionNames;

  set visibleSectionNames(Set<String> sectionNames) {
    _visibleSectionNames = sectionNames;
    _updateCode(_code.text);

    super.value = _getValueWithCode(_code);
  }

  void foldCommentAtLineZero() {
    final block = _code.foldableBlocks.firstOrNull;

    if (block == null || !block.isComment || block.firstLine != 0) {
      return;
    }

    foldAt(0);
  }

  void foldImports() {
    foldBlocks(_code.foldableBlocks.where((block) => block.isImports));
  }

  /// Folds blocks that are outside all of the [names] sections.
  ///
  /// For a block to be not folded, it must overlap any of the given sections
  /// in any way.
  void foldOutsideSections(Iterable<String> names) {
    final foldLines = {..._code.foldableBlocks.map((b) => b.firstLine)};
    final sections = names
        .map((s) => _code.namedSections[s])
        .whereType<NamedSection>();

    for (final block in _code.foldableBlocks) {
      for (final section in sections) {
        if (block.overlaps(section)) {
          foldLines.remove(block.firstLine);
          break;
        }
      }
    }

    foldBlocks(
      foldLines
          .map(
            (line) => _code.foldableBlocks.firstWhereOrNull(
              (block) => block.firstLine == line,
            ),
          )
          .whereType<FoldableBlock>(),
    );
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    bool? withComposing,
  }) {
    // IME composition (e.g. pinyin) depends on composing-aware rendering.
    // When composing is active, delegate to Flutter's default implementation
    // so the composing range is preserved and rendered correctly.
    if (hasActiveComposition) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing ?? true,
      );
    }

    final visibleSearchResult = _code.hiddenRanges.cutSearchResult(
      fullSearchResult,
    );

    // The theme is keyed as `CodeTheme.of(context)`, not as `_getTheme(context)`.
    // The latter fabricates a fresh `CodeThemeData` when no `CodeTheme` is in
    // scope, and that class implements no `==`, so keying on the fabricated
    // object would make every such call a miss — and a cache that never hits is
    // indistinguishable from no cache by anything observable.
    //
    // Navigation is keyed by `currentMatchIndex` rather than by the
    // `SearchNavigationState` object: the state implements no `==`, while the
    // controller hands out a new instance on every search-result change and on
    // every move, so identity would invalidate on things the tree never shows —
    // the total match count, the index of a match that is not current — and the
    // highlight builder reads nothing but the current index.
    final spanCacheKey = (
      code: _code,
      style: style,
      theme: CodeTheme.of(context),
      language: _language,
      searchResult: visibleSearchResult,
      currentMatchIndex: _searchNavigationController.value.currentMatchIndex,
    );

    if (spanCacheKey == _spanCacheKey) {
      return lastTextSpan = _cachedTextSpan!;
    }

    final span = SearchResultHighlightedBuilder(
      searchResult: visibleSearchResult,
      rootStyle: style,
      // Match offsets are cut against `Code.visibleText`, which carries no fold
      // marker, so the tree must not carry one either while they are being
      // sliced out of it: every marker would shift each match that follows it
      // off its own text. The panel is transient, and the marker returns the
      // moment the pattern is cleared.
      textSpan: _createTextSpan(
        context: context,
        style: style,
        withFoldEllipsis: visibleSearchResult.matches.isEmpty,
      ),
      searchNavigationState: _searchNavigationController.value,
    ).build();

    _spanCacheKey = spanCacheKey;
    _cachedTextSpan = span;
    return lastTextSpan = span;
  }

  void dismiss() {
    _dismissSuggestions();
    _dismissSearch();
  }

  void showSearch() {
    searchController.showSearch();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    historyController.dispose();
    searchController.dispose();

    super.dispose();
  }
}
