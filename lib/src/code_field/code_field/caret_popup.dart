part of '../code_field.dart';

extension _CaretPopup on _CodeFieldState {
  /// Attaches the popup listener to the controller this field draws.
  ///
  /// The listener belongs to the text field renderer: the re_editor renderer
  /// places its own popup.
  void _attachPopupListener() {
    final popup = widget.controller.popupController;
    if (identical(_popupListenerController, popup) && _textFieldRenderer) {
      return;
    }
    _popupListenerController?.removeListener(_onPopupStateChanged);
    if (_textFieldRenderer) {
      popup.addListener(_onPopupStateChanged);
      _popupListenerController = popup;
    } else {
      _popupListenerController = null;
    }
  }

  /// Brings the renderer in line with the direction the code is laid out in.
  ///
  /// The text field renderer draws the code with the highlighted spans, so it
  /// needs the package's own highlight; the re_editor renderer highlights the
  /// code itself and does not, and the package's highlight parse is quadratic
  /// in the document's length.
  ///
  /// The highlight is switched without a notification: the build that follows
  /// this one reads the new code, and a notification would arrive while the
  /// framework is building, which it refuses.
  void _syncEffectiveRenderer() {
    final direction =
        widget.textDirection ??
        Directionality.maybeOf(context) ??
        TextDirection.ltr;
    final useTextField =
        widget.renderer == CodeFieldRenderer.textField ||
        direction == TextDirection.rtl;

    if (useTextField == _textFieldRenderer) {
      return;
    }

    _textFieldRenderer = useTextField;

    _attachPopupListener();

    widget.controller.setHighlightEnabledSilently(useTextField);
  }

  /// Reveals the caret after a value change the framework would reveal for the
  /// platform's input but not for the controller's (#149).
  ///
  /// `EditableText` runs its own reveal — `_scheduleShowCaretOnScreen` — from
  /// `userUpdateTextEditingValue`, the method every keystroke and every IME
  /// update arrives through, but deliberately not from
  /// `_didChangeTextEditingValue`, the listener a `TextEditingController`
  /// write notifies. So the same edit made by typing scrolls the caret into
  /// view and made through `CodeController.text` / `.selection` does not: the
  /// caret walks off the bottom of the viewport and the user has to find it by
  /// hand. This is that reveal, run on the controller's path.
  ///
  /// It is the framework's own reveal, not a re-measurement: the caret rect
  /// comes from the laid-out `RenderEditable` and the offset is the one
  /// `EditableText._getOffsetToRevealCaret` derives from it. Laying the text
  /// out here instead would need the field's line heights, and a second
  /// measure drifting from the render object is exactly the
  /// fighting-the-gutter problem the wrap calibration already has.
  ///
  /// Focus gates it, the same condition `EditableText._handleFocusChanged`
  /// puts on its own reveal: a host that loads a document the user has not
  /// opened yet must not have the viewport yanked to wherever the caret
  /// landed, and the reveal happens on the focus change that follows anyway.
  ///
  /// The reveal is scheduled for after the frame the new value rebuilds,
  /// because a caret rect read from the previous layout is the old caret's —
  /// and for after a microtask, because of who else reveals. The framework
  /// writes the value through `_formatAndSetValue`, which is what notifies the
  /// listener above, and only then calls `_scheduleShowCaretOnScreen`
  /// (`editable_text.dart:3726`, with a comment saying outright that
  /// programmatic changes get no reveal while user changes do). So a reveal
  /// registered from this listener is ordered *ahead* of the framework's on
  /// every keystroke, and jumping the offset it is still about to animate to
  /// would turn the typing path's animated reveal into an instant one. A
  /// microtask runs once the whole keystroke is done, which puts this reveal
  /// behind the framework's own and lets that one lead, as it does today.
  void _revealCaretOnScreen() {
    if (_focusNode!.hasFocus != true) {
      return;
    }

    scheduleMicrotask(() {
      if (!mounted) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        _revealCaret();
      });
    });
  }

  /// Moves the field's offset to the caret, and only ever to it.
  ///
  /// Everything here is a condition under which moving the offset would be
  /// wrong, and each is reachable from a host: no laid-out field, a host that
  /// made the field unscrollable, an offset already on its way somewhere, and
  /// a caret that is already in view.
  void _revealCaret() {
    final selection = widget.controller.value.selection;
    if (!selection.isValid) {
      return;
    }

    final renderEditable = _renderEditable;
    final position = _codePosition;
    if (renderEditable == null || position == null) {
      return;
    }

    // The same flag `RenderObject.showOnScreen` checks before it scrolls:
    // false while a drag or a fling owns the field, or while a host has made
    // it unscrollable, and a reveal must not take the field off the user.
    if (!position.allowImplicitScrolling) {
      return;
    }

    // An offset already on its way somewhere — the framework's reveal
    // animating the caret into view on the path that carried a keystroke, or a
    // drag the user has not let go of — is not this reveal's to move. Taking
    // it over cancels whatever was driving it, and an instant jump where the
    // framework animated one is a visible difference on the typing path.
    // `isScrollingNotifier` is the public read the framework documents for
    // "is this position running an activity", rather than the `activity` it
    // backs.
    if (position.isScrollingNotifier.value) {
      return;
    }

    final caretRect = renderEditable.getLocalRectForCaret(selection.extent);
    final target = _offsetToRevealCaret(caretRect, position);

    // A caret already in the band is the ordinary case on the framework's
    // paths, and `jumpTo` would disturb the position even to move it nowhere.
    if (target == position.pixels) {
      return;
    }

    // The field is its own vertical viewport, so the offset is driven directly
    // and `showOnScreen` is what reveals the caret sideways and on any
    // scrollable the host wrapped the field in — the two halves of the
    // framework's own reveal, in the order it makes them.
    position.jumpTo(target);
    renderEditable.showOnScreen(rect: widget.padding.inflateRect(caretRect));
  }

  /// The scroll offset that brings the caret at [caretRect] into view.
  ///
  /// Both edges of the rect are read against the visible band rather than the
  /// document: `RenderEditable.getLocalRectForCaret` hands back a rect already
  /// shifted by the current paint offset. So the caret is in view exactly when
  /// it lies inside `[0, viewportDimension]`, and revealing it is the smallest
  /// move that puts it there — down by however far its bottom edge has fallen
  /// past the band's bottom, up by however far its top has drifted past the
  /// band's top. A caret already inside moves nothing.
  ///
  /// This is `EditableText._getOffsetToRevealCaret`, which the framework runs
  /// for a keystroke and not for a controller write (#149).
  double _offsetToRevealCaret(Rect caretRect, ScrollPosition position) {
    final double delta;
    if (caretRect.bottom > position.viewportDimension) {
      delta = caretRect.bottom - position.viewportDimension;
    } else if (caretRect.top < 0) {
      delta = caretRect.top;
    } else {
      return position.pixels;
    }

    final target = position.pixels + delta;
    return min(max(target, position.minScrollExtent), position.maxScrollExtent);
  }

  /// The whole text laid out the way the field lays it out.
  ///
  /// With `wrap` set the editor reflows its text to the field's width, so the
  /// caret offsets this painter feeds to the autocomplete popup must come from
  /// a *bounded* layout too: unbounded, a long wrapped line's caret sits
  /// several visual rows away from where the field actually draws it.
  ///
  /// The direction is the one the field is rendering in. An RTL caret is a
  /// horizontal offset from the *right* edge, so measuring it as
  /// [TextDirection.ltr] would put the popup on the wrong side of the editor.
  ///
  /// Known limitation, kept from the LTR-only days: [_getPopupLeftOffset]
  /// converts the caret to a viewport x with
  /// `caret.dx + padding.left − horizontalScroll`, which assumes the
  /// paragraph's left edge sits at the viewport's left edge. That holds while
  /// the line fits — the case the popup targets. Once an RTL line overflows
  /// and the field scrolls horizontally, the line anchors at its *right* edge
  /// instead, and the scrolled popup x drifts. Fixing that needs RTL scroll
  /// semantics in the conversion; until then the unscrolled path above is the
  /// only one this painter guarantees.
  TextPainter _getTextPainter(String text) {
    final painter = TextPainter(
      textDirection: _textDirection,
      text: TextSpan(text: text, style: textStyle),
    );
    final maxWidth = _editorTextWidth;
    if (widget.wrap && maxWidth != null && maxWidth > 0) {
      painter.layout(maxWidth: maxWidth);
    } else {
      painter.layout();
    }
    return painter;
  }

  Offset _getCaretOffset(TextPainter textPainter) {
    return textPainter.getOffsetForCaret(
      widget.controller.selection.base,
      Rect.zero,
    );
  }

  double _getCaretHeight(TextPainter textPainter) {
    final double caretFullHeight = textPainter.getFullHeightForCaret(
      widget.controller.selection.base,
      Rect.zero,
    );
    return caretFullHeight;
  }

  double _getPopupLeftOffset(TextPainter textPainter) {
    return max(
      _getCaretOffset(textPainter).dx +
          widget.padding.left -
          scrollOffsetOrZero(_horizontalCodeScroll!) +
          (_editorOffset?.dx ?? 0),
      0,
    );
  }

  double _getPopupTopOffset(TextPainter textPainter, double caretHeight) {
    return max(
      _getCaretOffset(textPainter).dy +
          caretHeight +
          16 +
          widget.padding.top -
          scrollOffsetOrZero(_codeScroll!) +
          (_editorOffset?.dy ?? 0),
      0,
    );
  }

  OverlayEntry _buildSearchOverlay() {
    final colorScheme = Theme.of(context).colorScheme;
    final borderColor = _getTextColorFromTheme() ?? colorScheme.onSurface;
    return OverlayEntry(
      builder: (context) {
        return Positioned(
          bottom: 10,
          right: 10,
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              border: Border.all(color: borderColor),
              borderRadius: const BorderRadius.all(Radius.circular(5)),
            ),
            child: Material(
              child: SearchWidget(
                searchController: widget.controller.searchController,
              ),
            ),
          ),
        );
      },
    );
  }

  Color? _getTextColorFromTheme() {
    final textTheme = Theme.of(context).textTheme;

    return textTheme.bodyLarge?.color ??
        textTheme.bodyMedium?.color ??
        textTheme.bodySmall?.color ??
        textTheme.displayLarge?.color ??
        textTheme.displayMedium?.color ??
        textTheme.displaySmall?.color ??
        textTheme.headlineLarge?.color ??
        textTheme.headlineMedium?.color ??
        textTheme.headlineSmall?.color ??
        textTheme.labelLarge?.color ??
        textTheme.labelMedium?.color ??
        textTheme.labelSmall?.color ??
        textTheme.titleLarge?.color ??
        textTheme.titleMedium?.color ??
        textTheme.titleSmall?.color;
  }

  OverlayEntry _buildSuggestionOverlay() {
    return OverlayEntry(
      builder: (context) {
        return Popup(
          normalOffset: _normalPopupOffset,
          flippedOffset: _flippedPopupOffset,
          controller: widget.controller.popupController,
          editingWindowSize: windowSize!,
          style: textStyle,
          backgroundColor: _popupBackground,
          parentFocusNode: _focusNode!,
          suggestionItemBuilder: widget.suggestionItemBuilder,
        );
      },
    );
  }
}
