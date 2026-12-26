part of '../code_field.dart';

class _CodeFieldState extends State<CodeField> {
  // Add a controller
  LinkedScrollControllerGroup? _controllers;
  ScrollController? _numberScroll;
  ScrollController? _codeScroll;
  ScrollController? _horizontalCodeScroll;

  /// Keeps the per-line background layer aligned with the text, the same way
  /// `_numberScroll` keeps the gutter aligned.
  ScrollController? _backgroundScroll;
  final _codeFieldKey = GlobalKey();

  OverlayEntry? _suggestionsPopup;
  OverlayEntry? _searchPopup;
  Offset _normalPopupOffset = Offset.zero;
  Offset _flippedPopupOffset = Offset.zero;
  double painterWidth = 0;
  double painterHeight = 0;

  FocusNode? _focusNode;
  String? lines;
  String longestLine = '';

  /// The window size the suggestion popup is bounded by.
  ///
  /// The popup is inserted into the root overlay, so it is placed at window
  /// coordinates and has to stay inside the window — not inside this field's
  /// render box, which is the smaller rectangle whenever the editor is
  /// narrower than the window.
  Size? windowSize;
  late TextStyle textStyle;
  Color? _backgroundCol;

  /// The direction the field is laid out in, resolved in `build` from
  /// [CodeField.textDirection] or, when that is null, the ambient
  /// [Directionality].
  ///
  /// Only the caret measurement needs it: a caret's horizontal offset — and so
  /// the autocomplete popup that hangs off it — depends on which way the
  /// paragraph runs, while a line's height does not. That is why the row-height
  /// painters below keep laying out as [TextDirection.ltr].
  TextDirection _textDirection = TextDirection.ltr;

  /// Resolved background of the suggestion popup, recomputed in `build` from
  /// [CodeField.autocompleteBackground], then `_backgroundCol`, then the
  /// theme's card colour. Unlike `_backgroundCol` it is never null, so the
  /// popup stays opaque while the field itself is painted by a decoration.
  late Color _popupBackground;

  final _editorKey = GlobalKey();
  Offset? _editorOffset;

  /// Width the editor's text is laid out at, taken from its own
  /// `LayoutBuilder`. Only used to measure wrapped gutter rows.
  double? _editorTextWidth;

  /// The last wrapped-row measurement and the inputs it came from.
  ///
  /// Measuring the whole document is the costly half of the wrap path (one
  /// `TextPainter` per line, up to nine times with the calibration) and
  /// `_buildGutter` asks for it on every `build()`. The rows are a pure
  /// function of the controller's text and the measured width, so a rebuild
  /// that changes neither — every `setState` except a keystroke — reuses the
  /// cached list instead of re-measuring the file.
  String? _rowHeightsForText;
  double? _rowHeightsForWidth;
  List<double>? _cachedRowHeights;

  /// The controller value [_onTextChanged] last saw.
  ///
  /// The controller notifies for more than a value change — an analysis result,
  /// a search result, the suggestion popup — and only a value change can move
  /// the caret somewhere the viewport does not show, so the reveal below is
  /// driven off the comparison rather than off every notification.
  TextEditingValue _lastValue = const TextEditingValue();

  /// The text [_onTextChanged] last saw, used to skip the O(n) whole-document
  /// split and longest-line scan when only the analysis result or selection
  /// changed (no text change).
  String _lastText = '';

  /// Last text/selection seen by [_updatePopupOffset], to skip the whole-text
  /// TextPainter relayout when neither moved.
  String _lastPopupText = '';
  TextSelection _lastPopupSelection = const TextSelection.collapsed(offset: -1);
  TextDirection _lastPopupDirection = TextDirection.ltr;

  @override
  void initState() {
    super.initState();
    _controllers = LinkedScrollControllerGroup();
    _numberScroll = _controllers?.addAndGet();
    _codeScroll = _controllers?.addAndGet();
    _backgroundScroll = _controllers?.addAndGet();

    // The renderer the field was asked for, before the ambient direction is
    // known: the direction can only be read in a dependency change, and the
    // first build that follows it corrects this.
    _textFieldRenderer = widget.renderer == CodeFieldRenderer.textField;
    _attachPopupListener();
    widget.controller.setHighlightEnabledSilently(_textFieldRenderer);

    widget.controller.addListener(_onTextChanged);
    widget.controller.addListener(_updatePopupOffset);
    widget.controller.searchController.addListener(_onSearchControllerChange);
    _horizontalCodeScroll = ScrollController();
    _focusNode = widget.focusNode ?? FocusNode();
    _focusNode!.attach(context, onKeyEvent: _onKeyEvent);

    widget.controller.searchController.codeFieldFocusNode = _focusNode;

    // Workaround for disabling spellchecks in FireFox
    // https://github.com/akvelon/flutter-code-editor/issues/197
    disableSpellCheckIfWeb();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      // The popup is inserted into the root overlay, so its bounds are the
      // window's — not this field's render box, which is often the smaller
      // rectangle (a narrow editor, a gutter, an inset pane) and would push
      // the popup off the edge.
      windowSize = MediaQuery.maybeOf(context)?.size;
    });
    _onTextChanged();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    return widget.controller.onKey(event);
  }

  /// Whether the code is drawn with the text field renderer.
  ///
  /// Not the same as the renderer's own setting: the re_editor renderer lays
  /// the code out left to right only — it hardcodes the direction in the
  /// paragraph it builds and in the painter it measures the caret with, and
  /// it has no parameter to change that — so a right to left field is drawn
  /// with the text field renderer, which lays the paragraph out in the
  /// direction it is given.
  bool _textFieldRenderer = false;

  /// The popup controller whose listener is attached.
  ///
  /// The field follows the controller it is given, and a host may hand it a
  /// new one: the listener has to move with it, or the popup is never
  /// positioned — the offsets it is positioned with are computed when the
  /// popup's state changes.
  PopupController? _popupListenerController;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncEffectiveRenderer();
  }

  @override
  void dispose() {
    widget.controller.searchController.codeFieldFocusNode = null;
    widget.controller.removeListener(_onTextChanged);
    widget.controller.removeListener(_updatePopupOffset);
    widget.controller.popupController.removeListener(_onPopupStateChanged);
    _popupListenerController = null;
    if (_textFieldRenderer) {
      widget.controller.setHighlightEnabledSilently(false);
    }
    _suggestionsPopup?.remove();
    widget.controller.searchController.removeListener(
      _onSearchControllerChange,
    );
    _searchPopup?.remove();
    _searchPopup = null;
    _numberScroll?.dispose();
    _codeScroll?.dispose();
    _backgroundScroll?.dispose();
    _horizontalCodeScroll?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CodeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    oldWidget.controller.removeListener(_onTextChanged);
    oldWidget.controller.removeListener(_updatePopupOffset);
    oldWidget.controller.popupController.removeListener(_onPopupStateChanged);
    oldWidget.controller.searchController.removeListener(
      _onSearchControllerChange,
    );
    if (identical(
      _popupListenerController,
      oldWidget.controller.popupController,
    )) {
      _popupListenerController = null;
    }

    widget.controller.searchController.codeFieldFocusNode = _focusNode;
    widget.controller.addListener(_onTextChanged);
    widget.controller.addListener(_updatePopupOffset);
    widget.controller.searchController.addListener(_onSearchControllerChange);
    _syncEffectiveRenderer();
    _attachPopupListener();
  }

  /// The old `_codeScroll != null` half of this guard was dead weight:
  /// `_codeScroll` and `_horizontalCodeScroll` are assigned unconditionally in
  /// [initState] and only listeners attached after that can fire, so a
  /// laid-out editor box implies both are non-null for the `!` unwraps in
  /// `_onTextChanged`, `_getPopupLeftOffset` and `_getPopupTopOffset`.
  bool get _isEditorBoxLaidOut {
    final box = _editorKey.currentContext?.findRenderObject() as RenderBox?;
    return box != null && box.hasSize;
  }

  void rebuild() {
    setState(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        // Same reason as the initState callback: the popup lives in the root
        // overlay and is bounded by the window.
        windowSize = MediaQuery.maybeOf(context)?.size;
      });
    });
  }

  void _onTextChanged() {
    final value = widget.controller.value;
    final valueChanged = value != _lastValue;
    final textChanged = value.text != _lastText;
    _lastValue = value;
    _lastText = value.text;

    // Rebuild longest line only when the document text actually changed.
    // Analysis-result and search-result notifications carry the same text and
    // must not trigger an O(n) whole-document split on every notification.
    if (textChanged && !widget.wrap) {
      longestLine = '';
      for (final line in value.text.split('\n')) {
        if (line.length > longestLine.length) longestLine = line;
      }
    }

    // The offset read is cheap; keep it on every notification so popup
    // positioning and text-direction tests stay correct. Only the O(n)
    // longest-line scan above is gated on a real text change.
    if (_isEditorBoxLaidOut) {
      final box = _editorKey.currentContext!.findRenderObject() as RenderBox;
      _editorOffset = box.localToGlobal(Offset.zero);
      if (_editorOffset != null) {
        var fixedOffset = _editorOffset!;
        fixedOffset += Offset(0, scrollOffsetOrZero(_codeScroll!));
        _editorOffset = fixedOffset;
      }

      // While the editor box has no size the frame is still being built or
      // laid out (e.g. an analyzeCode() notification landing there): both the
      // offset read above and setState below would throw.
      rebuild();
    }

    if (valueChanged) {
      _revealCaretOnScreen();
    }
  }

  /// The [RenderEditable] the field's text is painted by, or null while the
  /// field is not laid out.
  ///
  /// No key in this package reaches it. `EditableText` builds its render object
  /// several proxies below the editor box — the field's own `Scrollable`, the
  /// semantics and mouse regions around the text — and none of those proxies
  /// is a widget this package supplies, so the editor box is searched for it
  /// instead. The search is bounded by the field's subtree and the field holds
  /// exactly one `TextField`, so the first match is the field's own.
  RenderEditable? get _renderEditable {
    final root = _editorKey.currentContext?.findRenderObject();
    return root == null ? null : _findRenderEditable(root);
  }

  static RenderEditable? _findRenderEditable(RenderObject root) {
    RenderEditable? found;
    root.visitChildren((child) {
      if (child is RenderEditable) {
        found ??= child;
      } else {
        found ??= _findRenderEditable(child);
      }
    });
    return found;
  }

  @override
  Widget build(BuildContext context) {
    // Default color scheme
    const rootKey = 'root';

    final themeData = Theme.of(context);
    // The skin lane's theme is the editor's preferred palette: a field dropped
    // into a ZuraffaApp reads the same colors and type scale the surrounding
    // components do. Material's theme is the fallback for hosts that never
    // mounted one.
    final zfaTheme = ZfaTheme.maybeOf(context);
    final zfaColorScheme = zfaTheme?.colorScheme;
    final zfaTextTheme = zfaTheme?.textTheme;
    final styles = CodeTheme.of(context)?.styles;
    _backgroundCol =
        widget.background ??
        styles?[rootKey]?.backgroundColor ??
        zfaColorScheme?.background ??
        DefaultStyles.backgroundColor;

    if (widget.decoration != null) {
      _backgroundCol = null;
    }

    // Resolved after the nulling above on purpose: `_backgroundCol` is
    // non-null until then, so resolving earlier would strand the popup on
    // `DefaultStyles.backgroundColor` and never reach the card colour.
    _popupBackground =
        widget.autocompleteBackground ??
        _backgroundCol ??
        zfaColorScheme?.popover ??
        themeData.cardColor;

    final defaultTextStyle = TextStyle(
      color:
          styles?[rootKey]?.color ??
          zfaColorScheme?.foreground ??
          DefaultStyles.textColor,
      fontSize:
          zfaTextTheme?.p.fontSize ?? themeData.textTheme.titleMedium?.fontSize,
      height: zfaTextTheme?.p.height ?? themeData.textTheme.titleMedium?.height,
    );

    textStyle = defaultTextStyle.merge(widget.textStyle);

    _textDirection = widget.textDirection ?? Directionality.of(context);

    if (!_textFieldRenderer) {
      return _buildReEditor(context, textStyle);
    }

    final isComposingText = widget.controller.hasActiveComposition;
    final shortcuts = {
      ...codeFieldShortcuts,
      if (!isComposingText) ...codeFieldShortcutsIgnoringComposition,
    };

    final codeField = TextField(
      focusNode: _focusNode,
      scrollPadding: widget.padding,
      style: textStyle,
      textDirection: _textDirection,
      smartDashesType: widget.smartDashesType,
      smartQuotesType: widget.smartQuotesType,
      controller: widget.controller,
      undoController: widget.undoController,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      expands: widget.expands,
      scrollController: _codeScroll,
      decoration: const InputDecoration(
        isCollapsed: true,
        contentPadding: EdgeInsets.symmetric(
          vertical: codeFieldVerticalPadding,
        ),
        disabledBorder: InputBorder.none,
        border: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
      cursorColor: widget.cursorColor ?? defaultTextStyle.color,
      autocorrect: false,
      enableSuggestions: false,
      enabled: widget.enabled,
      onChanged: widget.onChanged,
      onTap: widget.onTap,
      readOnly: widget.readOnly,
      // Never forward a *null* builder here. `TextField` gives
      // `contextMenuBuilder` the private `_defaultContextMenuBuilder`, and
      // that default is only reachable by leaving the argument out: an
      // explicit null disables the selection toolbar outright, so Copy /
      // Select All silently disappear from every `CodeField`. Falling back to
      // the same widget `TextField` would have built keeps the platform menu.
      contextMenuBuilder:
          widget.contextMenuBuilder ?? _defaultContextMenuBuilder,
    );

    final editingText = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // The gutter is laid out before the editor in the same build pass,
        // so it can only see a width measured in an earlier frame. Keep the
        // measured one and rebuild after this frame so the gutter's wrapped
        // rows follow the field's real width.
        final textWidth = constraints.maxWidth - widget.padding.right;
        if (widget.wrap && textWidth > 0 && textWidth != _editorTextWidth) {
          _editorTextWidth = textWidth;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && textWidth == _editorTextWidth) {
              setState(() {});
            }
          });
        }

        // Control horizontal scrolling
        return _wrapInScrollView(
          codeField,
          textStyle,
          constraints.maxWidth,
          constraints.maxHeight,
        );
      },
    );

    final editingField = Theme(
      data: Theme.of(context)
          .copyWith(textSelectionTheme: widget.textSelectionTheme),
      // The tint layer is only in the tree when a host asked for one, so a
      // field with neither lineBackgroundBuilder nor currentLineColor keeps its
      // exact widget tree.
      child:
          widget.controller.lineBackgroundBuilder == null &&
              widget.controller.currentLineColor == null
          ? editingText
          : Stack(
              children: [
                Positioned.fill(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    controller: _backgroundScroll,
                    child: LineBackgroundLayer(
                      controller: widget.controller,
                      rowHeights: _visibleRowHeights(textStyle),
                    ),
                  ),
                ),
                editingText,
              ],
            ),
    );

    final actions = <Type, Action<Intent>>{
      ...widget.controller.actions,
      // Scrolling is a view concern, so this one is wired by the state —
      // the action needs the field's own scroll controller, which lives
      // here rather than on the controller.
      PageScrollIntent: PageScrollAction(scrollController: _codeScroll),
    };

    return FocusableActionDetector(
      actions: actions,
      shortcuts: shortcuts,
      child: Container(
        decoration: widget.decoration,
        color: _backgroundCol,
        key: _codeFieldKey,
        padding: const EdgeInsets.only(left: 8),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The gutter and the code area share the row, and each needs
                // the other to keep its width: the code area is `Expanded`, so
                // it takes exactly the width the gutter leaves. The gutter is
                // therefore bounded rather than given a flex share — a flex
                // allocation is never handed back when a child takes less than
                // it, so `Flexible` here would shrink the code area by the
                // gutter's slack at every field width.
                //
                // Unbounded, a `Row` lays a non-flex child out at its own
                // requested size, so a field narrower than the gutter got a
                // gutter wider than the field: `A RenderFlex overflowed by N
                // pixels`, numbers painted past the widget's edge, and a
                // `TextField` laid out out of sight beside them (#259). The
                // gutter is the party that gives way, because it is the one
                // whose advertised width is a preference. An unbounded row —
                // the field inside a scroll view — bounds nothing.
                if (widget.gutterStyle.showGutter)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                    child: _buildGutter(),
                  ),
                Expanded(key: _editorKey, child: editingField),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The code scrollable's position, when exactly one is attached.
  ScrollPosition? get _codePosition {
    if (_codeScroll == null || _codeScroll!.positions.length != 1) {
      return null;
    }
    return _codeScroll!.position;
  }

  void _updatePopupOffset() {
    // Skip the whole-text TextPainter relayout when neither the text nor the
    // selection moved — e.g. an analysis result or search result notification.
    // Those carry the same caret and document, so recomputing the popup offset
    // is pure waste on large documents.
    final value = widget.controller.value;
    if (value.text == _lastPopupText &&
        value.selection == _lastPopupSelection &&
        _textDirection == _lastPopupDirection) {
      return;
    }
    if (!_isEditorBoxLaidOut) {
      // Same mid-frame window as in _onTextChanged: without a laid-out editor
      // box the offsets cannot be positioned and setState would throw.
      return;
    }

    _lastPopupText = value.text;
    _lastPopupSelection = value.selection;
    _lastPopupDirection = _textDirection;

    final textPainter = _getTextPainter(widget.controller.text);
    final caretHeight = _getCaretHeight(textPainter);

    final leftOffset = _getPopupLeftOffset(textPainter);
    final normalTopOffset = _getPopupTopOffset(textPainter, caretHeight);
    final flippedTopOffset =
        normalTopOffset -
        (Sizes.autocompletePopupMaxHeight + caretHeight + Sizes.caretPadding);

    setState(() {
      _normalPopupOffset = Offset(leftOffset, normalTopOffset);
      _flippedPopupOffset = Offset(leftOffset, flippedTopOffset);
    });
  }

  void _onPopupStateChanged() {
    final shouldShow =
        widget.controller.popupController.shouldShow && windowSize != null;
    if (!shouldShow) {
      _suggestionsPopup?.remove();
      _suggestionsPopup = null;
      return;
    }

    if (_suggestionsPopup == null) {
      _suggestionsPopup = _buildSuggestionOverlay();
      Overlay.of(context).insert(_suggestionsPopup!);
    }

    _suggestionsPopup!.markNeedsBuild();
  }

  void _onSearchControllerChange() {
    final shouldShow = widget.controller.searchController.shouldShow;

    if (!shouldShow) {
      _searchPopup?.remove();
      _searchPopup = null;
      return;
    }

    if (_searchPopup == null) {
      _searchPopup = _buildSearchOverlay();
      Overlay.of(context).insert(_searchPopup!);
    }
  }
}
