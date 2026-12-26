part of '../code_field.dart';

extension _TextWrap on _CodeFieldState {
  // Wrap the codeField in a horizontal scrollView
  Widget _wrapInScrollView(
    Widget codeField,
    TextStyle textStyle,
    double minWidth,
    double maxHeight,
  ) {
    if (widget.wrap) {
      // Soft wrapping needs the field to be width-bounded: an `IntrinsicWidth`
      // (below) sizes the field to its longest line instead, so the text never
      // reflows and just scrolls horizontally, whatever the flag says.
      return Padding(
        padding: EdgeInsets.only(right: widget.padding.right),
        child: widget.expands
            ? codeField
            : ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: codeField,
              ),
      );
    }

    final intrinsic = IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: 0, minWidth: minWidth),
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Text(longestLine, style: textStyle),
            ), // Add extra padding
          ),
          // The field must know how tall the viewport is: a TextField with
          // maxLines: null grows to its content height, so left unbounded the
          // column overflows instead of scrolling and the caret scrolls out
          // of view. Bounding it by the editor box height keeps the field's
          // own vertical scrollable (and the linked gutter) in charge, which
          // also restores Flutter's auto-reveal-the-caret-while-typing.
          widget.expands
              ? Expanded(child: codeField)
              : ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: codeField,
                ),
        ],
      ),
    );

    // A thumb with `thumbVisibility: true` paints even when there is nothing to
    // scroll, so the thumb is only asked for when the code area actually has
    // horizontal reach: a full-width bar on a short file is a lie about what it
    // can do, and it squats on the bottom edge of every narrow document.
    //
    // The bar itself is never mounted conditionally. Inserting a widget above
    // the scroll view rebuilds the `SingleChildScrollView` at a different depth,
    // which unmounts its `Scrollable` and takes the scroll offset with it — that
    // reset lands on the caret reveal that Flutter's `EditableText` schedules
    // while typing, and the code jumps back to the left edge after every width
    // change. A stable tree with a hidden thumb has no such fault.
    //
    // The reach is measured rather than asked of the scroll position, and the
    // measurement is the one the IntrinsicWidth column below already performs —
    // its width is `Text(longestLine)` plus the 16px padding the trick adds,
    // clamped from below by the viewport width — so the two cannot disagree.
    // Listening for the answer would not help: a controller announces offset
    // changes, and a ScrollMetricsNotification forces this field through a
    // second build pass, which per-line background builders are sensitive to.
    final linePainter = TextPainter(
      text: TextSpan(text: longestLine, style: textStyle),
      textDirection: _textDirection,
    )..layout();
    final contentWidth = linePainter.width + 16;
    linePainter.dispose();

    return Scrollbar(
      controller: _horizontalCodeScroll,
      thumbVisibility: contentWidth > minWidth - widget.padding.right,
      // Interactive regardless of platform: on the touch platforms Flutter
      // defaults `interactive` to false, which would leave the thumb a
      // decoration that cannot be dragged. With no thumb painted the
      // recognizers find no thumb to grab, so a hidden bar stays inert.
      interactive: true,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(right: widget.padding.right),
        scrollDirection: Axis.horizontal,
        controller: _horizontalCodeScroll,
        child: intrinsic,
      ),
    );
  }

  /// The code field drawn by re_editor.
  ///
  /// The gutter is part of the editor here: re_editor hands the field the
  /// paragraphs it has laid out, so the gutter draws the rows that are on
  /// screen and needs no scroll synchronisation of its own.
  Widget _buildReEditor(BuildContext context, TextStyle textStyle) {
    return Container(
      decoration: widget.decoration,
      color: _backgroundCol,
      padding: const EdgeInsets.only(left: 8),
      child: CodeFieldRe(
        controller: widget.controller,
        language: widget.controller.language,
        theme: CodeTheme.of(context),
        gutterStyle: widget.gutterStyle,
        textStyle: textStyle,
        padding: EdgeInsets.only(
          top: codeFieldVerticalPadding + widget.padding.top,
          left: widget.padding.left,
          right: widget.padding.right,
          bottom: widget.padding.bottom,
        ),
        cursorColor: widget.cursorColor ?? textStyle.color,
        readOnly: widget.readOnly,
        wordWrap: widget.wrap,
        focusNode: widget.focusNode,
        onChanged: widget.onChanged,
        onTap: widget.onTap,
        enabled: widget.enabled ?? true,
        autofocus: widget.autofocus,
      ),
    );
  }

  Widget _buildGutter() {
    final lineNumberSize = textStyle.fontSize;
    final lineNumberColor =
        widget.gutterStyle.textStyle?.color ??
        textStyle.color?.withValues(alpha: .5);

    final lineNumberTextStyle = (widget.gutterStyle.textStyle ?? textStyle)
        .copyWith(
          color: lineNumberColor,
          fontFamily: textStyle.fontFamily,
          fontSize: lineNumberSize,
          // The gutter's line boxes must be exactly as tall as the code's.
          // fontSize/fontFamily are already overridden for that reason, but
          // without height each gutter row falls back to the font's own metrics
          // and so has a different height than the text line it labels. The two
          // grids then drift apart by that difference on every line, which is
          // catastrophic once a few blocks are collapsed.
          height: textStyle.height,
        );

    final gutterStyle = widget.gutterStyle.copyWith(
      textStyle: lineNumberTextStyle,
      errorPopupTextStyle:
          widget.gutterStyle.errorPopupTextStyle ??
          CodeTheme.of(context)?.styles['root'] ??
          textStyle.copyWith(
            fontSize: DefaultStyles.errorPopupTextSize,
            backgroundColor: DefaultStyles.backgroundColor,
            fontStyle: DefaultStyles.fontStyle,
          ),
    );

    return GutterWidget(
      codeController: widget.controller,
      style: gutterStyle,
      scrollController: _numberScroll,
      rowHeights: _wrappedRowHeights(textStyle),
    );
  }

  /// Height each visible code line renders at, or null when the editor does
  /// not wrap (where every row is one line high and the shared style already
  /// pins it).
  ///
  /// Wrapping is the one case the gutter has to be told about: a wrapped
  /// logical line occupies several visual rows, so with the rows left at
  /// one line high the gutter's scroll extent stops matching the code's and
  /// the numbers drift off their lines. The width comes from the editor's own
  /// `LayoutBuilder`, so the measurement mirrors the field's layout.
  /// The result is memoised on (controller text, width) — see
  /// [_rowHeightsForText] — because this runs from `build()` and re-measuring
  /// every line of the file on every rebuild is the wrap path's dominant cost.
  List<double>? _wrappedRowHeights(TextStyle codeTextStyle) {
    final textWidth = _editorTextWidth;
    if (!widget.wrap || textWidth == null) {
      return null;
    }

    final text = widget.controller.text;
    if (_rowHeightsForText == text && _rowHeightsForWidth == textWidth) {
      return _cachedRowHeights;
    }

    final rows = _measureWrappedRows(codeTextStyle, textWidth);
    final code = _codePosition;
    if (code == null || !code.hasContentDimensions) {
      // The editor has no measurable extent yet (mid-frame, or its very first
      // layout): return the plain measurement but leave the cache unset, so
      // the calibration still gets its chance on the following build rather
      // than being frozen out of the first frame's result.
      return rows;
    }

    var best = rows;
    final excess = _gutterRowExcess(rows);

    if (excess.abs() >= 0.5) {
      // The editor reserves a few logical pixels of its own insets that the
      // `LayoutBuilder` width knows nothing about, so the measured rows can
      // fall either side of the field's real wrapping and the two scroll views
      // disagree about how long the content is. Search the adjacent widths —
      // the gutter is fixed width, so this never feeds back into the layout —
      // and keep the set of rows that makes the heights agree again.
      //
      // LIMITATION: the objective is the *sum* of the measured rows against
      // the editor's own extent, not each line's start. Two lines that err in
      // opposite directions cancel in that sum, so the search can settle on a
      // width whose totals match while individual numbers are still off by a
      // row. Comparing per-line would need the editor's own caret origins,
      // which only its `RenderEditable` exposes and which lag a frame behind
      // this build-time measurement, so the sum is what the width search has;
      // `wrap_true_test.dart`'s per-line alignment test pins the property the
      // gutter actually relies on.
      var bestExcess = excess;
      var low = textWidth - 24;
      var high = textWidth;

      for (var attempt = 0; attempt < 8; attempt++) {
        final mid = (low + high) / 2;
        if (mid <= 0) {
          break;
        }
        final candidate = _measureWrappedRows(codeTextStyle, mid);
        final delta = _gutterRowExcess(candidate);
        if (delta.abs() < bestExcess.abs()) {
          best = candidate;
          bestExcess = delta;
        }
        if (delta.abs() < 0.5) {
          break;
        }
        if (delta.sign == excess.sign) {
          high = mid;
        } else {
          low = mid;
        }
      }
    }

    _rowHeightsForText = text;
    _rowHeightsForWidth = textWidth;
    return _cachedRowHeights = best;
  }

  /// Height of each visible line's row for the per-line background layer.
  ///
  /// What the gutter is told: the wrapped rows when the editor wraps, one line
  /// high for every row when it does not. The layer then lands a tint on the
  /// same row the gutter labels with the same line number.
  List<double> _visibleRowHeights(TextStyle codeTextStyle) {
    final wrapped = _wrappedRowHeights(codeTextStyle);
    if (wrapped != null) {
      return wrapped;
    }

    final visibleLineCount =
        widget.controller.code.hiddenLineRanges.visibleLineNumbers.length;

    return List<double>.filled(
      visibleLineCount,
      _singleLineHeight(codeTextStyle),
    );
  }

  /// How much taller (positive) or shorter (negative) the visible rows are
  /// than the editor's own text.
  ///
  /// Both scroll views carry `_contentInsets` of vertical padding (the
  /// editor's `contentPadding`, the gutter's outer `Padding`) read from
  /// [codeFieldVerticalPadding], so those cancel and only the rows are left to
  /// disagree.
  double _gutterRowExcess(List<double> rows) {
    final code = _codePosition;
    if (code == null || !code.hasContentDimensions) {
      return 0;
    }

    final rowSum = rows.fold<double>(0, (sum, row) => sum + row);
    final codeTextHeight =
        code.maxScrollExtent + code.viewportDimension - _contentInsets;

    return rowSum - codeTextHeight;
  }

  List<double> _measureWrappedRows(TextStyle style, double textWidth) {
    final visibleLines = widget
        .controller
        .code
        .hiddenLineRanges
        .visibleLineNumbers
        .toList();
    // A degenerate style can lay a line out at zero height; the row must
    // never collapse below a real line or the gutter would grind against it.
    final minRowHeight = _singleLineHeight(style);

    return List.generate(visibleLines.length, (row) {
      final line = _withoutLineBreak(
        widget.controller.code.lines[visibleLines[row]].text,
      );
      final measured = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(text: line, style: style),
      )..layout(maxWidth: textWidth);

      final height = measured.height;
      measured.dispose();
      return max(height, minRowHeight);
    });
  }

  /// [CodeLine.text] keeps its trailing line break; measuring one with it
  /// laid out as a paragraph yields two rows for every line.
  String _withoutLineBreak(String line) {
    if (line.endsWith('\n')) {
      line = line.substring(0, line.length - 1);
    }
    if (line.endsWith('\r')) {
      line = line.substring(0, line.length - 1);
    }
    return line;
  }

  double _singleLineHeight(TextStyle style) {
    final measured = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(text: '', style: style),
    )..layout();
    final height = measured.height;
    measured.dispose();
    return height;
  }
}
