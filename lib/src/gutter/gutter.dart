import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../code_field/code_controller.dart';
import '../line_numbers/gutter_style.dart';
import '../sizes.dart';
import 'error.dart';
import 'fold_toggle.dart';

const _issueColumnWidth = 16.0;
const _foldingColumnWidth = 16.0;

const _lineNumberColumn = 0;
const _issueColumn = 1;
const _foldingColumn = 2;

class GutterWidget extends StatelessWidget {
  const GutterWidget({
    super.key,
    required this.codeController,
    required this.style,
    required this.scrollController,
    this.rowHeights,
  });

  final CodeController codeController;
  final GutterStyle style;
  final ScrollController? scrollController;

  /// Rendered height of every visible row, indexed by row (not by line).
  ///
  /// Null when the editor does not wrap: there every row is exactly one text
  /// line high, which the shared text style already pins. When the editor
  /// wraps, a logical line occupies several visual rows, so the gutter rows
  /// must follow or the gutter's scroll extent no longer matches the code's
  /// and the numbers drift off their lines.
  final List<double>? rowHeights;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: codeFieldVerticalPadding),
      child: Padding(
        // User escape hatch for fine gutter alignment: applied outside the
        // columns so the whole number/error/folding grid shifts by exactly
        // these insets. Zero by default — renders like no padding at all.
        padding: style.padding,
        child: SingleChildScrollView(
          controller: scrollController,
          child: AnimatedBuilder(
            animation: codeController,
            builder: _buildOnChange,
          ),
        ),
      ),
    );
  }

  Widget _buildOnChange(BuildContext context, Widget? child) {
    final code = codeController.code;

    final iconSize = _iconSize;

    final issueColumnWidth = style.showErrors ? _issueColumnWidth : 0.0;
    final foldingColumnWidth = style.showFoldingHandles
        ? _foldingColumnWidth
        : 0.0;

    // The numbers are a flex column, so they take whatever the requested width
    // leaves after the fixed columns and the margin to the code — and never
    // less than the widest visible number needs to render on one line. The
    // fixed columns are subtracted at their full width, not just the visible
    // ones: hiding a column frees its width for the code area — the container
    // below shrinks by it — without ever narrowing the numbers, which is the
    // geometry this gutter has always had. A number that does not fit wraps,
    // and a wrapped number is twice as tall as the line it labels: every row
    // past it doubles in pitch, the gutter's scroll extent stops matching the
    // code's, and the rows on screen end up with no number over them (#18).
    final numberColumnWidth = math.max(
      style.width - _issueColumnWidth - _foldingColumnWidth - style.margin,
      _widestNumberWidth(),
    );

    final tableRows = List.generate(
      code.hiddenLineRanges.visibleLineNumbers.length,
      (i) => TableRow(
        // ignore: prefer_const_literals_to_create_immutables
        children: [
          _sized(const SizedBox(), i),
          _sized(const SizedBox(), i),
          _sized(const SizedBox(), i),
        ],
      ),
    );

    _fillLineNumbers(tableRows);

    if (style.showErrors) {
      _fillIssues(tableRows, iconSize);
    }
    if (style.showFoldingHandles) {
      _fillFoldToggles(tableRows, iconSize);
    }

    return Container(
      padding: EdgeInsets.only(right: style.margin),
      width: style.showLineNumbers
          ? issueColumnWidth +
                foldingColumnWidth +
                style.margin +
                numberColumnWidth
          : null,
      child: Table(
        columnWidths: {
          _lineNumberColumn: const FlexColumnWidth(),
          _issueColumn: FixedColumnWidth(issueColumnWidth),
          _foldingColumn: FixedColumnWidth(foldingColumnWidth),
        },
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: tableRows,
      ),
    );
  }

  /// Width the widest visible line number needs to render on a single line.
  ///
  /// Zero when the numbers are hidden, or when there is nothing to number, so
  /// the requested width is left untouched in both cases.
  ///
  /// The widest number is the largest one: [visibleLineNumbers] is built in
  /// ascending order, so `.last` is the maximum, and a decimal string only
  /// grows with its digit count. That last step assumes the digits are the same
  /// width — true for the monospace font a code editor renders with, since the
  /// number style inherits the code's `fontFamily` (see `_buildGutter` in
  /// `code_field.dart`). Under a proportional font a shorter number could be
  /// wider; the number's `softWrap: false, maxLines: 1` (see
  /// [_fillLineNumbers]) still keeps every row one line tall, so that case
  /// clips a digit rather than reintroducing the #18 desync.
  double _widestNumberWidth() {
    if (!style.showLineNumbers) {
      return 0.0;
    }

    final numbers = codeController.code.hiddenLineRanges.visibleLineNumbers;
    if (numbers.isEmpty) {
      return 0.0;
    }

    final painter = TextPainter(
      text: TextSpan(text: '${numbers.last + 1}', style: style.textStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// Glyph size for the fixed icon columns.
  ///
  /// The columns themselves stay [_issueColumnWidth] /
  /// [_foldingColumnWidth] wide — narrowing one would change the gutter's
  /// geometry and the code's start offset. But a glyph taller than the code
  /// line box sets the [Table] row's height to its own, and the row pitch then
  /// exceeds the code's line height by the overshoot: every row below it drifts
  /// off its line by that much again (#107).
  ///
  /// So the glyph is clamped to the line. Above a 16px line box that clamp is
  /// a no-op and the icons render exactly at their column width as before;
  /// below it the icons shrink with the font instead of dragging the whole
  /// gutter off grid.
  double get _iconSize =>
      math.min(math.max(_issueColumnWidth, _foldingColumnWidth), _rowHeight());

  double _rowHeight() {
    final style = this.style.textStyle;
    if (style == null) {
      return _issueColumnWidth;
    }
    final measured = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(text: '', style: style),
    )..layout();
    final height = measured.height;
    measured.dispose();
    return height > 0 ? height : _issueColumnWidth;
  }

  void _fillLineNumbers(List<TableRow> tableRows) {
    final code = codeController.code;

    for (final i in code.hiddenLineRanges.visibleLineNumbers) {
      final lineIndex = _lineIndexToTableRowIndex(i);

      if (lineIndex == null) {
        continue;
      }

      tableRows[lineIndex].children[_lineNumberColumn] = _sized(
        Text(
          style.showLineNumbers ? '${i + 1}' : ' ',
          style: style.textStyle,
          textAlign: style.textAlign,
          // A single line, always: a wrapped number is twice as tall as the
          // line it labels, which is the #18 desync. The column is sized to
          // fit the widest number, so this never clips in practice.
          softWrap: false,
          maxLines: 1,
        ),
        lineIndex,
      );
    }
  }

  void _fillIssues(List<TableRow> tableRows, double iconSize) {
    for (final issue in codeController.analysisResult.issues) {
      if (issue.line >= codeController.code.lines.length) {
        continue;
      }

      final lineIndex = _lineIndexToTableRowIndex(issue.line);
      if (lineIndex == null || lineIndex >= tableRows.length) {
        continue;
      }
      final popupTextStyle =
          style.errorPopupTextStyle ??
          (throw Exception('Error popup style should never be null'));
      tableRows[lineIndex].children[_issueColumn] = _sized(
        style.errorPopupBuilder?.call(
              issue,
              popupTextStyle,
              style.errorPopupDecoration,
            ) ??
            GutterErrorWidget(
              issue,
              popupTextStyle,
              // Resolved per issue from the style, not once for the gutter: two
              // issues of different types on different lines can carry different
              // glyphs.
              icon: Icon(
                style.issueIcon(issue.type),
                color: Colors.red,
                size: iconSize,
              ),
              popupDecoration: style.errorPopupDecoration,
            ),
        lineIndex,
      );
    }
  }

  void _fillFoldToggles(List<TableRow> tableRows, double iconSize) {
    final code = codeController.code;

    for (final block in code.foldableBlocks) {
      final lineIndex = _lineIndexToTableRowIndex(block.firstLine);
      if (lineIndex == null) {
        continue;
      }

      final isFolded = code.foldedBlocks.contains(block);

      tableRows[lineIndex].children[_foldingColumn] = _sized(
        FoldToggle(
          color: style.textStyle?.color,
          isFolded: isFolded,
          onTap: isFolded
              ? () => codeController.unfoldAt(block.firstLine)
              : () => codeController.foldAt(block.firstLine),
          iconSize: iconSize,
        ),
        lineIndex,
      );
    }

    // Add folded blocks that are not considered as a valid foldable block,
    // but should be folded because they were folded before becoming invalid.
    for (final block in code.foldedBlocks) {
      final lineIndex = _lineIndexToTableRowIndex(block.firstLine);
      if (lineIndex == null || lineIndex >= tableRows.length) {
        continue;
      }

      tableRows[lineIndex].children[_foldingColumn] = _sized(
        FoldToggle(
          color: style.textStyle?.color,
          isFolded: true,
          onTap: () => codeController.unfoldAt(block.firstLine),
          iconSize: iconSize,
        ),
        lineIndex,
      );
    }
  }

  int? _lineIndexToTableRowIndex(int line) {
    return codeController.code.hiddenLineRanges.cutLineIndexIfVisible(line);
  }

  /// Pins [child]'s row to the height its code line renders at.
  ///
  /// A no-op unless wrapping row heights were handed in, so the unwrapped
  /// layout — and every snapshot of it in the tests — is untouched.
  Widget _sized(Widget child, int rowIndex) {
    final height = rowHeights?.elementAtOrNull(rowIndex);
    if (height == null) {
      return child;
    }
    return SizedBox(height: height, width: double.infinity, child: child);
  }
}
