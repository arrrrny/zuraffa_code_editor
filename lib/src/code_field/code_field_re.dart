import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:highlight/highlight_core.dart' as hl;
import 'package:re_editor/re_editor.dart';

import '../code_theme/code_theme_data.dart';
import '../code_theme/re_highlight_theme.dart';
import '../gutter/code_gutter.dart';
import '../line_numbers/gutter_style.dart';
import '../sizes.dart';
import '../wip/autocomplete/popup.dart';
import 'code_controller.dart';
import 'line_position_mapper.dart';
import 're_editor_controller.dart';
import 'shortcuts.dart';

part 'code_field_re/state.dart';
part 'code_field_re/controller_action.dart';

/// The font size re_editor falls back to when no style is given.
const double _kDefaultFontSize = 13.0;

/// The line height multiplier re_editor falls back to when no style is given.
const double _kDefaultFontHeight = 1.4;

/// re_editor-backed code field.
///
/// Renders the controller's *visible* text (the text with folded blocks cut
/// out) through re_editor's line-virtualized [CodeEditor], and writes the
/// user's edits back into the [CodeController], which owns folding, the full
/// text, autocomplete and history.
///
/// The bridge is text-based: re_editor reports the new visible text, and the
/// controller's own diff maps that back onto the full text, so a fold's
/// hidden lines survive an edit.
class CodeFieldRe extends StatefulWidget {
  const CodeFieldRe({
    super.key,
    required this.controller,
    this.lineController,
    this.onChanged,
    this.language,
    this.theme,
    this.gutterStyle,
    this.textStyle,
    this.background,
    this.padding,
    this.cursorColor,
    this.readOnly = false,
    this.wordWrap = false,
    this.focusNode,
    this.onTap,
    this.enabled = true,
    this.autofocus = false,
  });

  /// The controller that owns the document, its folds and its history.
  final CodeController controller;

  /// The re_editor-side controller. Created from [controller]'s text when null.
  final ReEditorCodeController? lineController;

  /// Called after the document text changes.
  final ValueChanged<String>? onChanged;

  /// The language the code is highlighted with.
  ///
  /// Null highlights the code as plain text.
  final hl.Mode? language;

  /// The theme the highlighted code is styled with.
  final CodeThemeData? theme;

  /// The style of the gutter.
  ///
  /// Null shows no gutter at all.
  final GutterStyle? gutterStyle;

  /// The style of the code.
  ///
  /// The font family, the font size, the line height and the color are taken
  /// from it; the rest of the style has no counterpart in the editor.
  final TextStyle? textStyle;

  /// The background of the editor.
  final Color? background;

  /// The padding around the code.
  final EdgeInsetsGeometry? padding;

  /// The color of the caret.
  final Color? cursorColor;

  /// Whether the code can be edited.
  final bool readOnly;

  /// Whether a long line wraps instead of scrolling sideways.
  final bool wordWrap;

  /// The focus node of the editor.
  final FocusNode? focusNode;

  /// Called when the user touches the editor.
  final VoidCallback? onTap;

  /// Whether the editor takes input.
  final bool enabled;

  /// Whether the editor takes the focus when it is mounted.
  ///
  /// Off by default, like the text field renderer. re_editor focuses the
  /// editor on mount otherwise, which starts the cursor blink — and on mobile
  /// platforms that blink leaves a one-shot timer behind that outlives the
  /// widget, which fails any test that tears the editor down without
  /// advancing the clock.
  final bool autofocus;

  @override
  State<CodeFieldRe> createState() => _CodeFieldReState();
}
