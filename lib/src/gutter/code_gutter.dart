import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';

import '../code_field/code_controller.dart';
import '../line_numbers/gutter_style.dart';

import 'code_gutter/render_object.dart';

export 'code_gutter/render_object.dart';

/// The gutter of the re_editor-backed code field.
///
/// The gutter is a leaf render object rather than a column of widgets: the
/// editor hands it the paragraphs it has actually laid out, which are the
/// ones on screen, so a document of any length costs the same to draw as a
/// document of one screen.
///
/// The line numbers are the document's own, not the editor's: a fold cuts
/// lines out of the text the editor renders, so the editor's line index and
/// the document's line index part company as soon as anything is folded, and
/// the gutter resolves the difference through the controller's hidden line
/// ranges.
class CodeGutter extends LeafRenderObjectWidget {
  const CodeGutter({
    super.key,
    required this.codeController,
    required this.notifier,
    required this.style,
    required this.codeTextStyle,
  });

  /// The controller that owns the document, its folds and its analysis.
  final CodeController codeController;

  /// The notifier the editor publishes its laid out paragraphs through.
  final CodeIndicatorValueNotifier notifier;

  /// The style of the gutter.
  final GutterStyle style;

  /// The style of the code the gutter labels.
  ///
  /// The gutter's rows have to be exactly as tall as the code's lines, so the
  /// numbers are drawn with the code's own metrics: the font size, the face
  /// and the line height are taken from here.
  final TextStyle codeTextStyle;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return CodeGutterRenderObject(
      codeController: codeController,
      notifier: notifier,
      style: style,
      codeTextStyle: codeTextStyle,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant CodeGutterRenderObject renderObject,
  ) {
    renderObject
      ..codeController = codeController
      ..notifier = notifier
      ..style = style
      ..codeTextStyle = codeTextStyle;
  }
}
