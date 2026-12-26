part of '../code_controller.dart';

extension _CodeControllerLinesSpansKeys on CodeController {
  bool _anySelectedLineUncommented() {
    return _anySelectedLine((line) {
      final commentTypes =
          SingleLineComments.byMode[language] ?? const <String>[];
      for (final commentType in commentTypes) {
        if (line.trimLeft().startsWith(commentType) ||
            line.hasOnlyWhitespaces()) {
          return false;
        }
      }
      return true;
    });
  }

  /// Whether any of the selected lines meets the condition in the callback.
  bool _anySelectedLine(bool Function(String line) callback) {
    if (selection.start == -1 || selection.end == -1) {
      return false;
    }

    final selectedLinesRange = getSelectedLineRange();

    for (int i = selectedLinesRange.start; i < selectedLinesRange.end; i++) {
      final currentLineMatchesCondition = callback(_code.lines.lines[i].text);
      if (currentLineMatchesCondition) {
        return true;
      }
    }

    return false;
  }

  void _commentOutSelectedLines() {
    final sequence = SingleLineComments.byMode[language]?.first;
    if (sequence == null) {
      return;
    }

    modifySelectedLines((line) {
      if (line.hasOnlyWhitespaces()) {
        return line;
      }

      return line.replaceRange(0, 0, '$sequence ');
    });
  }

  void _uncommentSelectedLines() {
    modifySelectedLines((line) {
      if (line.hasOnlyWhitespaces()) {
        return line;
      }

      for (final sequence
          in SingleLineComments.byMode[language] ?? <String>[]) {
        // If there is a space after a sequence
        // we should remove it with the sequence.
        if (line.trim().startsWith('$sequence ')) {
          return line.replaceFirst('$sequence ', '');
        }
        // If there is no space after a sequence
        // we should remove the sequence.
        if (line.trim().startsWith(sequence)) {
          return line.replaceFirst(sequence, '');
        }
      }

      // If line is not commented just return it.
      return line;
    });
  }

  /// The value with [newCode] preserving the current selection.
  ///
  /// The selection lives in the visible text, so a fold that hides the range
  /// the selection sits in truncates it to the fold marker — and the visible
  /// text alone cannot say what was truncated. Keeping the lifted selection
  /// alongside it makes folding and unfolding inverse operations on the
  /// selection, which is what routing both through here promises.
  TextEditingValue _getValueWithCode(Code newCode) {
    final fullSelection =
        _selectionHiddenByFold ??
        _code.hiddenRanges.recoverSelection(value.selection);
    final cutSelection = newCode.hiddenRanges.cutSelection(fullSelection);

    // The fold lost part of the selection exactly when lifting the truncated
    // selection back through the new ranges does not return it. Anything
    // else — a selection the fold left alone, or one the field has since
    // moved — is not remembered.
    _selectionHiddenByFold =
        newCode.hiddenRanges.recoverSelection(cutSelection) == fullSelection
        ? null
        : fullSelection;

    return TextEditingValue(text: newCode.visibleText, selection: cutSelection);
  }

  TextSpan _createTextSpan({
    required BuildContext context,
    TextStyle? style,
    bool withFoldEllipsis = true,
  }) {
    // Return parsing
    if (_language != null) {
      return SpanBuilder(
        code: _code,
        theme: _getTheme(context),
        rootStyle: style,
        withFoldEllipsis: withFoldEllipsis,
      ).build();
    }

    return TextSpan(text: text, style: style);
  }

  CodeThemeData _getTheme(BuildContext context) {
    return CodeTheme.of(context) ?? CodeThemeData();
  }

  KeyEventResult _onKeyDownRepeat(KeyEvent event) {
    if (event.isCtrlF(HardwareKeyboard.instance.logicalKeysPressed)) {
      this.showSearch();
      return KeyEventResult.handled;
    }

    if (popupController.shouldShow) {
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        popupController.scrollByArrow(ScrollDirection.up);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        popupController.scrollByArrow(ScrollDirection.down);
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored; // The framework will handle.
  }
}
