import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:linked_scroll_controller/linked_scroll_controller.dart';
import 'package:zuraffa_ui/zuraffa_ui.dart';

import '../code_theme/code_theme.dart';
import '../gutter/gutter.dart';
import '../line_numbers/gutter_style.dart';
import '../search/widget/search_widget.dart';
import '../sizes.dart';
import '../wip/autocomplete/popup.dart';
import '../presentation/popup_controller.dart';
import 'actions/page_scroll.dart';
import 'code_controller.dart';
import 'code_field_re.dart';
import 'code_field_renderer.dart';
import 'shortcuts.dart';
import 'default_styles.dart';
import 'js_workarounds/js_workarounds.dart';
import 'line_background.dart';

part 'code_field/state.dart';
part 'code_field/caret_popup.dart';
part 'code_field/text_wrap.dart';

/// The vertical insets both the editor's `TextField` (`contentPadding`, set
/// below) and the gutter's outer `Padding` carry — two edges of
/// [codeFieldVerticalPadding]. Reading both paddings from that one constant
/// keeps them from drifting apart, which would leave the gutter comparison in
/// `_CodeFieldState._gutterRowExcess` unable to ever match.
const _contentInsets = 2 * codeFieldVerticalPadding;

/// What the toolbar looks like when the app set no `contextMenuBuilder`.
///
/// `TextField` declares the parameter nullable but defaults it to a private
/// `_defaultContextMenuBuilder`, and that default is reachable only by leaving
/// the argument out: an explicit null disables the selection toolbar outright,
/// so Copy / Select All would vanish from every `CodeField`. Reading the
/// default off a bare `TextField` gets the real one — including its
/// `SystemContextMenu` branch on iOS — without forking Flutter's logic.
final _defaultContextMenuBuilder = const TextField().contextMenuBuilder;

class CodeField extends StatefulWidget {
  /// {@macro flutter.widgets.textField.minLines}
  final int? minLines;

  /// {@macro flutter.widgets.textField.maxLInes}
  final int? maxLines;

  /// {@macro flutter.widgets.textField.expands}
  final bool expands;

  /// Whether overflowing lines should wrap around
  /// or make the field scrollable horizontally.
  final bool wrap;

  /// A CodeController instance to apply
  /// language highlight, themeing and modifiers.
  final CodeController controller;

  /// An UndoHistoryController instance
  /// to control TextField history.
  final UndoHistoryController? undoController;

  @Deprecated('Use gutterStyle instead')
  final GutterStyle lineNumberStyle;

  /// {@macro flutter.widgets.textField.cursorColor}
  final Color? cursorColor;

  /// {@macro flutter.widgets.textField.textStyle}
  final TextStyle? textStyle;

  /// {@macro flutter.widgets.textField.smartDashesType}
  final SmartDashesType smartDashesType;

  /// {@macro flutter.widgets.textField.smartQuotesType}
  final SmartQuotesType smartQuotesType;

  /// A way to replace specific line numbers by a custom TextSpan
  final TextSpan Function(int, TextStyle?)? lineNumberBuilder;

  /// {@macro flutter.widgets.EditableText.contextMenuBuilder}
  ///
  /// The selection toolbar only: the editor's own actions (search, comment,
  /// indent) stay wired through [FocusableActionDetector] either way, so this
  /// changes what the menu looks like, not what the keyboard does.
  ///
  /// Leave it null to keep the platform default menu, or return an empty widget
  /// (for example `SizedBox.shrink()`) to suppress the menu entirely.
  final EditableTextContextMenuBuilder? contextMenuBuilder;

  /// The direction the editor's text is laid out and measured in.
  ///
  /// Left null the field reads the ambient [Directionality], which is what an
  /// RTL locale already installs, so Arabic text lays out right to left with no
  /// configuration at all. Set it to force one direction regardless of locale —
  /// for example to render a right-to-left snippet inside a left-to-right app.
  ///
  /// Everything the editor measures with a [TextPainter] follows the direction
  /// resolved here, not a hardcoded [TextDirection.ltr]: the caret measurement
  /// that positions the autocomplete popup would otherwise be taken against the
  /// wrong layout and place the popup on the far side of the field.
  final TextDirection? textDirection;

  /// {@macro flutter.widgets.textField.enabled}
  final bool? enabled;

  /// {@macro flutter.widgets.editableText.onChanged}
  final void Function(String)? onChanged;

  /// Called when the user taps the editor, after the field has handled the tap.
  ///
  /// This is the hook for "the user touched the code" — focus the field, hide an
  /// overlay, log an analytics event. Wrapping the editor in a
  /// [GestureDetector] instead does **not** work and is not a substitute: the
  /// detector competes with `TextField`'s own tap recognizers, which are
  /// further down the tree, and those win the arena. The wrapper is then handed
  /// nothing at all — no error, no callback, nothing to debug.
  ///
  /// Forwarded to the field as is, so the gesture that fires this is the same
  /// one that places the caret: a tap both notifies the host and leaves the
  /// caret where it belongs. Leave it null for the default behaviour.
  final VoidCallback? onTap;

  /// {@macro flutter.widgets.editableText.readOnly}
  ///
  /// This is just passed as a parameter to a [TextField].
  /// See also [CodeController.readOnly].
  final bool readOnly;

  final Color? background;
  final EdgeInsets padding;
  final Decoration? decoration;
  final TextSelectionThemeData? textSelectionTheme;
  final FocusNode? focusNode;

  /// The background colour of the autocomplete suggestion popup.
  ///
  /// Defaults to [background] (the editor's own background) when no
  /// [decoration] is given, and to the theme's card colour otherwise, so the
  /// popup is never transparent just because the field is decorated.
  final Color? autocompleteBackground;

  /// Builds one row of the autocomplete suggestion popup.
  ///
  /// When null the popup renders its built-in row. When set, it is called once
  /// per suggestion with the suggestion's text, whether that row is the
  /// selected one, and a callback that commits it — the same tap behaviour the
  /// built-in row has, including returning focus to the editor.
  ///
  /// This is the hook a host needs to put an icon, a second line or its own
  /// selection affordance on a suggestion; the popup's own placement, flip and
  /// clamping stay the package's, because that is the part positioning tests
  /// pin.
  ///
  /// The one thing the hook cannot change is **the row's height**: the popup
  /// measures each suggestion as the built-in row's single line — the ambient
  /// `bodyMedium` style merged with `style` — and decides the flip and the
  /// clamp on that. A builder that returns a taller row is laid out at its own
  /// height, so a list of them can be taller than the space the flip reserved
  /// for it and overflow either edge of the window. Keep a built row to one
  /// line, or give it the same height as one, if it has to fit.
  final Widget Function(
    BuildContext context,
    String suggestion,
    bool isSelected,
    VoidCallback onSelect,
  )?
  suggestionItemBuilder;

  @Deprecated('Use gutterStyle instead')
  final bool? lineNumbers;

  final GutterStyle gutterStyle;

  /// The renderer the code is drawn with.
  ///
  /// The re_editor renderer lays out only the lines that are on screen, so a
  /// document of any length costs the same to draw as a document of one
  /// screen. The text field renderer lays the whole document out on every
  /// change, which is what a long document is slow on.
  final CodeFieldRenderer renderer;

  /// Whether the field takes the focus when it is mounted.
  ///
  /// Off by default. Only the re_editor renderer can honour it; the text
  /// field renderer never focuses itself.
  final bool autofocus;

  const CodeField({
    super.key,
    required this.controller,
    this.undoController,
    this.minLines,
    this.maxLines,
    this.expands = false,
    this.wrap = false,
    this.background,
    this.decoration,
    this.autocompleteBackground,
    this.suggestionItemBuilder,
    this.textStyle,
    this.smartDashesType = SmartDashesType.disabled,
    this.smartQuotesType = SmartQuotesType.disabled,
    this.padding = EdgeInsets.zero,
    GutterStyle? gutterStyle,
    this.enabled,
    this.readOnly = false,
    this.cursorColor,
    this.textSelectionTheme,
    this.lineNumberBuilder,
    this.contextMenuBuilder,
    this.focusNode,
    this.onChanged,
    this.onTap,
    this.textDirection,
    this.renderer = CodeFieldRenderer.reEditor,
    this.autofocus = false,
    @Deprecated('Use gutterStyle instead') this.lineNumbers,
    @Deprecated('Use gutterStyle instead')
    this.lineNumberStyle = const GutterStyle(),
  }) : assert(
         gutterStyle == null || lineNumbers == null,
         'Can not provide gutterStyle and lineNumbers at the same time. '
         'Please use gutterStyle and provide necessary columns to show/hide',
       ),
       gutterStyle =
           gutterStyle ??
           ((lineNumbers == false) ? GutterStyle.none : lineNumberStyle);

  @override
  State<CodeField> createState() => _CodeFieldState();
}

/// Reads [controller.offset] but tolerates a controller that cannot answer
/// it: returns 0 unless exactly one scroll position is attached.
///
/// `ScrollController.offset` throws `ScrollController not attached to any
/// scroll views` while the field's scroll views have no position — a state the
/// popup-offset updates can observe, because
/// `CodeController.analyzeCode()` notifies from a later microtask. Upstream
/// akvelon/flutter-code-editor#275 is a crash report from exactly that path.
/// With multiple positions attached it throws
/// `offset cannot be used when multiple ScrollPositions are attached`
/// instead; this widget's controllers each wrap exactly one scroll view, and
/// any other count degrades to 0 rather than crashing the notification path.
@visibleForTesting
double scrollOffsetOrZero(ScrollController controller) {
  if (controller.positions.length != 1) {
    return 0;
  }
  return controller.offset;
}
