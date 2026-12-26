import 'dart:math';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:highlight/highlight_core.dart';

import '../../src/highlight/result.dart';
import '../code_field/text_editing_value.dart';
import '../folding/foldable_block.dart';
import '../folding/foldable_block_matcher.dart';
import '../folding/invalid_foldable_block.dart';
import '../folding/parsers/parser_factory.dart';
import '../hidden_ranges/hidden_line_ranges.dart';
import '../hidden_ranges/hidden_line_ranges_builder.dart';
import '../hidden_ranges/hidden_range.dart';
import '../hidden_ranges/hidden_ranges.dart';
import '../hidden_ranges/hidden_ranges_builder.dart';
import '../named_sections/named_section.dart';
import '../named_sections/parsers/abstract.dart';
import '../named_sections/parsers/brackets_start_end.dart';
import '../service_comment_filter/service_comment_filter.dart';
import '../single_line_comments/parser/single_line_comment_parser.dart';
import '../single_line_comments/parser/single_line_comments.dart';
import '../single_line_comments/single_line_comment.dart';
import 'code_edit_result.dart';
import 'code_line.dart';
import 'code_lines.dart';
import 'code_lines_builder.dart';
import 'map.dart';
import 'string.dart';
import 'text_range.dart';

part 'code/helpers.dart';

class Code {
  final String text;
  final List<FoldableBlock> foldableBlocks;
  final Set<FoldableBlock> foldedBlocks;
  final HiddenLineRanges hiddenLineRanges;
  final HiddenRanges hiddenRanges;
  final Result? highlighted;
  final List<InvalidFoldableBlock> invalidBlocks;
  final CodeLines lines;
  final Map<String, NamedSection> namedSections;
  final Result? visibleHighlighted;
  final String visibleText;
  final Set<String> visibleSectionNames;

  final HiddenRangesBuilder _hiddenRangesBuilder;

  factory Code({
    required String text,
    Result? highlighted,
    Mode? language,
    AbstractNamedSectionParser? namedSectionParser,
    Set<String> readOnlySectionNames = const {},
    Set<String> visibleSectionNames = const {},
  }) {
    final sequences = SingleLineComments.byMode[language] ?? [];

    final commentParser = SingleLineCommentParser.parseHighlighted(
      text: text,
      highlighted: highlighted,
      singleLineCommentSequences: sequences,
    );

    final serviceComments = ServiceCommentFilter.filter(
      commentParser.comments,
      namedSectionParser: namedSectionParser,
    );

    final serviceCommentsNodesSet = serviceComments.sources;

    final List<FoldableBlock> foldableBlocks;
    var invalidBlocks = List<InvalidFoldableBlock>.empty();

    final lines = CodeLinesBuilder.textToCodeLines(
      text: text,
      readonlyCommentsByLine: commentParser.getIfReadonlyCommentByLine(),
    );

    if (language == null) {
      foldableBlocks = const [];
    } else if (highlighted == null) {
      // No highlight to read the structure from, so the blocks are found in
      // the text itself. The parsers that need a node tree cannot run here.
      final parser = FoldableBlockParserFactory.provideTextParser(language);

      parser.parse(
        highlighted: Result(relevance: 0, nodes: [Node(value: text)]),
        serviceCommentsSources: serviceCommentsNodesSet,
        lines: lines,
      );

      foldableBlocks = parser.blocks;
      invalidBlocks = parser.invalidBlocks;
    } else {
      final parser = FoldableBlockParserFactory.provideParser(language);

      parser.parse(
        highlighted: highlighted,
        serviceCommentsSources: serviceCommentsNodesSet,
        lines: lines,
      );

      foldableBlocks = parser.blocks;
      invalidBlocks = parser.invalidBlocks;
    }

    final sections =
        namedSectionParser?.parse(singleLineComments: commentParser.comments) ??
        const [];
    final sectionsMap = {for (final s in sections) s.name: s};

    final isCodeReadonly = visibleSectionNames.isNotEmpty;
    if (isCodeReadonly) {
      _makeCodeReadonly(lines: lines.lines);
    } else {
      _applyNamedSectionsToLines(
        lines: lines.lines,
        sections: sectionsMap,
        readOnlySectionNames: readOnlySectionNames,
      );
    }

    final visibleSection = sectionsMap
        .getByKeys(visibleSectionNames)
        .firstOrNull;

    final visibleSectionsHiddenRanges = _visibleSectionsToHiddenRanges(
      visibleSectionNames,
      sectionsMap,
      lines,
    );

    final commentsHiddenRanges = _commentsToHiddenRanges(
      serviceComments,
      visibleSection: visibleSection,
      text: text,
      lines: lines,
    );

    final hiddenRangesBuilder = HiddenRangesBuilder.fromMaps({
      String: visibleSectionsHiddenRanges,
      int: commentsHiddenRanges,
    }, textLength: text.length);
    final hiddenRanges = hiddenRangesBuilder.ranges;

    final hiddenLineRangesBuilder = HiddenLineRangesBuilder(
      codeLines: lines,
      hiddenRanges: hiddenRanges,
    );

    return Code._(
      text: text,
      foldableBlocks: foldableBlocks,
      foldedBlocks: {},
      hiddenLineRanges: hiddenLineRangesBuilder.hiddenLineRanges,
      hiddenRanges: hiddenRanges,
      hiddenRangesBuilder: hiddenRangesBuilder,
      highlighted: highlighted,
      invalidBlocks: invalidBlocks,
      lines: lines,
      namedSections: sectionsMap,
      visibleHighlighted: hiddenRanges
          .cutHighlighted(highlighted)
          ?.splitLines(),
      visibleText: hiddenRanges.cutString(text),
      visibleSectionNames: visibleSectionNames,
    );
  }

  const Code._({
    required this.text,
    required this.foldableBlocks,
    required this.foldedBlocks,
    required this.hiddenLineRanges,
    required this.hiddenRanges,
    required this._hiddenRangesBuilder,
    required this.highlighted,
    this.invalidBlocks = const [],
    required this.lines,
    required this.namedSections,
    required this.visibleHighlighted,
    required this.visibleText,
    required this.visibleSectionNames,
  });

  static const empty = Code._(
    text: '',
    foldableBlocks: [],
    foldedBlocks: {},
    hiddenLineRanges: HiddenLineRanges.empty,
    hiddenRanges: HiddenRanges.empty,
    hiddenRangesBuilder: HiddenRangesBuilder.empty,
    highlighted: null,
    lines: CodeLines.empty,
    namedSections: {},
    visibleHighlighted: null,
    visibleText: '',
    visibleSectionNames: {},
  );

  /// Returns whether the current selection has any read-only part.
  bool isReadOnlySelected(TextRange range) {
    if (range.start == -1 && range.end == -1) {
      return false; // Empty selection.
    }

    final startChar = range.normalized.start;
    final endChar = range.normalized.end;

    return isReadOnlyInLineRange(
      TextRange(
        start: lines.characterIndexToLineIndex(startChar),
        end: lines.characterIndexToLineIndex(endChar),
      ),
    );
  }

  /// Returns whether any of the lines of this range is read-only.
  bool isReadOnlyInLineRange(TextRange lineRange) {
    for (int line = lineRange.start; line <= lineRange.end; line++) {
      if (lines.lines[line].isReadOnly) {
        return true;
      }
    }

    return false;
  }

  /// Returns the resulting full text if a given visible text edit is applied.
  ///
  /// The text in [visibleAfter] should be different from the [visibleText]
  /// otherwise the selected text is still considered to change.
  /// This is for the purpose of speed because this method is only supposed
  /// to be called during a change.
  ///
  /// [oldSelection] is the [TextSelection] before the edit.
  /// It is considered in a few special cases if the edit is around
  /// the selection. This is required to disambiguate
  /// edits that can otherwise lead to erroneous actions on hidden ranges.
  ///
  /// Outside of those special cases the [visibleAfter] is just diffed
  /// against [visibleText]. This changed region may be ambiguous.
  /// In this case the change is attributed upstream meaning the first
  /// possible region is considered to hold the change.
  CodeEditResult getEditResult(
    TextSelection oldSelection,
    TextEditingValue visibleAfter,
  ) {
    // An IME may report selections that are out of range for the text
    // they are applied to while a composition is being replaced.
    final clampedOldSelection = _clampSelection(
      oldSelection,
      visibleText.length,
    );
    final clampedVisibleAfter = visibleAfter.copyWith(
      selection: _clampSelection(
        visibleAfter.selection,
        visibleAfter.text.length,
      ),
    );

    final visibleRangeAfter =
        clampedVisibleAfter.getChangedRange(
          TextEditingValue(text: visibleText, selection: clampedOldSelection),
        ) ??
        clampedVisibleAfter.text.getChangedRange(
          visibleText,
          attributeChangeTo: TextAffinity.upstream,
        );

    if (visibleRangeAfter.start == -1 && visibleRangeAfter.end == -1) {
      return CodeEditResult(fullTextAfter: text, linesChanged: TextRange.empty);
    }

    // Recover what exactly was the full old text that was replaced
    // with the new one. For this, inspect the start and end points
    // of the changed part in the old visibleText.
    // If any hidden ranges are collapsed at those points,
    // the trick is to correctly replace them or to correctly preserve them.
    final rangeBefore = TextRange(
      // `end` is responsible for deciding between these two cases when the user
      // entered some text at the point with a hidden range:
      //     text we are adding at the beginning of this line// [START section1]
      //     // [START section1]text we are adding at the beginning of this line
      // We do not want to add that text to the comment and its hidden range.
      // So we must place all hidden ranges collapsed at the end of the diff
      // *after* that diff:
      end: hiddenRanges.recoverPosition(
        visibleText.length - visibleAfter.text.length + visibleRangeAfter.end,
        placeHiddenRanges: TextAffinity.downstream,
      ),

      // If the edit is a pure insertion (the old changed part is empty),
      // then using the same `placeHiddenRanges` is straightforward.
      //
      // An edit whose first removed character is the first visible
      // character after a hidden range recovers its start to that range's
      // start, which puts the whole range inside the replacement and
      // silently deletes it. For the range a folded block owns that content
      // is the block's body and the first visible character is the block's
      // closer, so the body must survive the edit: such an edit — a
      // deletion or a replacement that grows the text, e.g. typing
      // `} else {` over the closer — recovers with upstream affinity and
      // starts after the content. A pure insertion at that point and edits
      // at a hidden range no folded block owns — a named section's marker
      // comment, where deleting the marker instead of the adjacent
      // character is the documented behaviour — keep downstream.
      start: hiddenRanges.recoverPosition(
        visibleRangeAfter.start,
        placeHiddenRanges: _editStartAffinity(
          this,
          clampedVisibleAfter,
          visibleRangeAfter,
        ),
      ),
    );

    final firstChangedLine = lines.characterIndexToLineIndex(rangeBefore.start);
    final lastChangedLine = lines.characterIndexToLineIndex(rangeBefore.end);

    // If there is any folded block that is going to be removed
    // because of `backspace` or `delete`, return unchanged text.
    if (oldSelection.isCollapsed &&
        visibleAfter.text.length == visibleText.length - 1 &&
        foldableBlocks.any(
          (block) =>
              block.lastLine >= firstChangedLine &&
              block.lastLine < lastChangedLine,
        )) {
      return CodeEditResult(
        fullTextAfter: text,
        linesChanged: const TextRange(start: 0, end: 0),
      );
    }

    final fullTextAfter =
        rangeBefore.textBefore(text) +
        visibleRangeAfter.textInside(clampedVisibleAfter.text) +
        rangeBefore.textAfter(text);

    // The line at [start] has changed for sure.
    // The line at [end - 1] has changed if [end > start].
    // Additionally, the line at [end] has changed if two strings were glued:
    //  - (1) The last old char was '\n' AND
    //  - (2) The char before [start] is not '\n'.
    // We don't need to check (1) because otherwise [end] and [end - 1]
    // are on the same line.
    final lastChar =
        rangeBefore.end -
        ((rangeBefore.start == 0 || text[rangeBefore.start - 1] == '\n')
            ? 1
            : 0);

    final linesChanged = TextRange(
      start: lines.characterIndexToLineIndex(rangeBefore.start),
      end: lines.characterIndexToLineIndex(max(lastChar, rangeBefore.start)),
    );

    return CodeEditResult(
      fullTextAfter: fullTextAfter,
      linesChanged: linesChanged,
    );
  }

  Code foldedAt(int line) {
    final block = _getFoldableBlockByStartLine(this, line);
    return block == null ? this : foldedBlock(block);
  }

  /// Folds [block] unless it is already folded or the current code no longer
  /// holds it.
  ///
  /// Unlike [foldedAt] this takes the block itself, so a caller holding
  /// blocks from an older parse cannot silently fold a different block that
  /// happens to start on the same line — a stale block is skipped.
  Code foldedBlock(FoldableBlock block) {
    if (foldedBlocks.contains(block) || !foldableBlocks.contains(block)) {
      return this;
    }

    final hiddenRange = foldableBlockToHiddenRange(block);
    final newHiddenRangesBuilder = _hiddenRangesBuilder.copyWithRange(
      block,
      hiddenRange,
    );

    return _copyWithFolding(
      this,
      foldedBlocks: {...foldedBlocks, block},
      hiddenRangesBuilder: newHiddenRangesBuilder,
    );
  }

  Code unfoldedAt(int line) {
    final block = _getFoldableBlockByStartLine(this, line);
    if (block == null || !foldedBlocks.contains(block)) {
      return this;
    }

    return _copyWithFolding(
      this,
      foldedBlocks: {...foldedBlocks}..remove(block),
      hiddenRangesBuilder: _hiddenRangesBuilder.copyWithoutRange(block),
    );
  }

  HiddenRange foldableBlockToHiddenRange(FoldableBlock block) {
    final firstLine = lines.lines[block.firstLine + 1]; //Keep 1st line visible.
    final lastLine = lines.lines[block.lastLine];

    // Includes '\n' before.
    final startOfRange = firstLine.textRange.start - 1;

    // Ends at the START of the block's last line when that line is a closing
    // line, so the closer stays visible when folded. Hiding through the end
    // of the last line made `parsers: [` fold to a lone opening bracket with
    // no matching closer, which reads as broken code. Ending at the start
    // still resolves — via `characterIndexToLineIndex` — to `block.lastLine`,
    // exactly as the end does, so the derived `LineNumberingBreakpoint`s, the
    // gutter numbering and the fold-toggle rows are bit-for-bit unchanged.
    //
    // A content line (the tail of a `//` comment block, a continued argument)
    // must be hidden whole, as upstream does. Stopping at its start would
    // delete only the preceding newline and glue it onto the line above:
    // `// first// second`.
    var endOfRange = lastLine.isClosingLine
        ? lastLine.textRange.start
        : _upstreamEndOfRange(lastLine);

    if (endOfRange <= startOfRange) {
      // Degenerate block (lastLine == firstLine, so there is nothing between
      // the kept line and the closing line). Fall back to hiding the closing
      // line entirely, exactly as upstream does, to avoid an empty range.
      endOfRange = _upstreamEndOfRange(lastLine);
    }

    // Normally the closer shares a row with the opener, exactly as upstream
    // does: `parsers: [` folds to `parsers: [  ],`. That is fine while the
    // closing line only closes this block.
    //
    // But when the closing line also opens the following foldable block —
    // `}void main(){` closes `factorial` and opens `main` on the same line —
    // the closer needs a row of its own. That row is where the following
    // block hangs its fold toggle, and it is the only row that can carry the
    // line number of the block's own start. Gluing the two rows together
    // loses both, so folding the block above hides the start of the one below
    // it (akvelon/flutter-code-editor#213).
    //
    // Ending the range just before the closing line still leaves the closer's
    // text on screen: the newline that ended the previous content line falls
    // outside the range and becomes the row break the closer needs.
    //
    // The closer need not be the line's first token: in a multi-line condition
    // (`if (a &&` / `b &&` / `c) {`) the shared line is `c) {`, which closes
    // the parentheses block and opens the braces block. The helper below is
    // already narrow enough on its own, so it is the whole test — gating it on
    // `isClosingLine` missed that shape.
    if (_startsAnotherFoldableBlock(this, block)) {
      final closerOnItsOwnRow = lastLine.textRange.start - 1;
      if (closerOnItsOwnRow > startOfRange) {
        endOfRange = closerOnItsOwnRow;
      } else if (closerOnItsOwnRow == startOfRange) {
        // Two-line touching block (`if (a &&` / `b) {`): the closer is the
        // block's only content line, so there is no preceding row to preserve
        // and the guard above is inert. Hiding through the end of the line
        // then takes the shared line — and with it the following block's
        // start, line number and fold toggle — off the screen
        // (akvelon/flutter-code-editor#213). Ending at the line's start
        // instead hides only the newline that ends the opener, which glues
        // the shared line onto the opener's row: the same shape
        // `isClosingLine` already produces for a leading closer, and the
        // most a two-line fold can offer, since a [HiddenRange] cannot be
        // empty. The equality is what keeps this narrow — a block whose last
        // line is a later line has `closerOnItsOwnRow > startOfRange`, and
        // the degenerate single-line block has it *before* `startOfRange`, so
        // neither reaches this branch.
        endOfRange = lastLine.textRange.start;
      }
    }

    return HiddenRange(
      startOfRange,
      endOfRange,
      firstLine: block.firstLine,
      lastLine: block.lastLine,
      wholeFirstLine: false, // Some characters of the first line are visible.
    );
  }

  /// Folds this code at the same blocks as the [oldCode] is.
  /// Re-folds [oldCode]'s blocks in this code.
  ///
  /// [changedOldLines] is the range of lines the edit that produced this code
  /// replaced in [oldCode], when the caller knows it. See
  /// [FoldableBlockMatcher.changedOldLines].
  Code foldedAs(Code oldCode, {TextRange? changedOldLines}) {
    final matcher = FoldableBlockMatcher(
      oldLines: oldCode.lines.lines,
      newBlocks: foldableBlocks,
      newLines: lines.lines,
      oldFoldedBlocks: oldCode.foldedBlocks,
      changedOldLines: changedOldLines,
    );

    final newHiddenRangesBuilder = _hiddenRangesBuilder.copyMergingSourceMap({
      FoldableBlock: {
        for (final block in matcher.newFoldedBlocks)
          block: foldableBlockToHiddenRange(block),
      },
    });

    return _copyWithFolding(
      this,
      foldedBlocks: matcher.newFoldedBlocks,
      hiddenRangesBuilder: newHiddenRangesBuilder,
    );
  }
}
