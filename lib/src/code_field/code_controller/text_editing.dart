part of '../code_controller.dart';

extension _CodeControllerTextEditing on CodeController {
  /// Replaces `[start, end)` by [str] and moves the caret to the end of what
  /// was written — but only when the text write was actually accepted.
  ///
  /// A read-only position refuses the text write, and a refused write must
  /// leave the caret where it was. Writing the selection after a rejected text
  /// write walks the caret one offset into the region the user may not edit
  /// (#147), which is how a refused `Enter` used to drift the caret.
  void _replaceRange(int start, int end, String str) {
    final sel = selection;
    final textBefore = text;
    final newText = text.replaceRange(start, end, str);

    text = newText;
    if (text == textBefore) {
      // The write was refused by the read-only gate in `set value`, so the
      // caret must not move either.
      return;
    }

    final len = str.length;
    selection = sel.copyWith(
      baseOffset: start + len,
      extentOffset: start + len,
    );
  }

  int? _insertedLoc(String a, String b) {
    final sel = selection;

    if (a.length + 1 != b.length || sel.start != sel.end || sel.start == -1) {
      return null;
    }

    return sel.start;
  }

  /// [newValue] as the platform would deliver it, rewritten so that a plain
  /// one-character keystroke replaces the character after the caret instead of
  /// inserting in front of it, or null when [newValue] is not such a keystroke.
  ///
  /// The rewrite is scoped to a keystroke the platform applied at the caret:
  /// [_insertedLoc] states that the text grew by exactly one at a collapsed
  /// caret, and [newValue]'s own selection has to have landed one past that
  /// insertion. Anything else — a deletion, a paste, a selection, a line
  /// break, an edit a code modifier transformed, or a caret at the end of the
  /// text — falls through to the ordinary insert.
  TextEditingValue? _overtypedValue(TextEditingValue newValue) {
    final loc = _insertedLoc(text, newValue.text);
    if (loc == null || loc >= text.length || newValue.text[loc] == '\n') {
      return null;
    }

    final newSelection = newValue.selection;
    if (!newSelection.isCollapsed || newSelection.start != loc + 1) {
      return null;
    }

    // A character outside the BMP spans two code units: replacing only the
    // lead surrogate would strand the trailing half in the document, so the
    // whole pair is consumed either way.
    final unit = text.codeUnitAt(loc);
    final end = unit >= 0xD800 && unit <= 0xDBFF && loc + 1 < text.length
        ? loc + 2
        : loc + 1;

    return TextEditingValue(
      text: text.replaceRange(loc, end, newValue.text[loc]),
      selection: TextSelection.collapsed(offset: loc + 1),
    );
  }

  /// The offset of the character a single-character deletion removed from [a],
  /// or null when [b] was not produced by exactly that.
  ///
  /// The mirror of [_insertedLoc]: there the text grew by one and the caret sat
  /// after the inserted character; here it shrank by one and the caret sits
  /// where the removed character had been. [newSel] is the selection of the
  /// value being assigned, because the field's own [selection] still reports the
  /// pre-deletion caret at this point.
  int? _deletedLoc(String a, String b, TextSelection newSel) {
    if (a.length != b.length + 1 || !newSel.isCollapsed) {
      return null;
    }

    final deleted = newSel.start;
    if (deleted < 0 || deleted >= a.length) {
      return null;
    }

    if (a.substring(0, deleted) + a.substring(deleted + 1) != b) {
      return null;
    }

    return deleted;
  }

  CodeEditResult? _getEditResultNotBreakingReadOnly(TextEditingValue newValue) {
    if (readOnly) {
      return null;
    }

    final editResult = _code.getEditResult(value.selection, newValue);
    if (!_code.isReadOnlyInLineRange(editResult.linesChanged)) {
      return editResult;
    }

    return null;
  }

  void _updateCodeIfChanged(String text, {TextRange? changedOldLines}) {
    if (text != _code.text) {
      _updateCode(text, changedOldLines: changedOldLines);
    }
  }

  void _updateCode(String text, {TextRange? changedOldLines}) {
    final newCode = _createCode(text);
    _code = newCode.foldedAs(_code, changedOldLines: changedOldLines);
  }

  Code _createCode(String text) {
    return Code(
      text: text,
      language: language,
      highlighted: _highlightEnabled
          ? highlight.parse(text, language: _languageId)
          : null,
      namedSectionParser: namedSectionParser,
      readOnlySectionNames: _readOnlySectionNames,
      visibleSectionNames: _visibleSectionNames,
    );
  }

  String _replaceTabsWithSpacesIfNeeded(String text) {
    if (modifiers.contains(const TabModifier())) {
      return text.replaceAll('\t', ' ' * params.tabSpaces);
    }
    return text;
  }
}
