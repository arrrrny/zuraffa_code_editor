part of '../code.dart';

/// Marks every line in [lines] read-only.
void _makeCodeReadonly({required List<CodeLine> lines}) {
  for (int i = 0; i < lines.length; i++) {
    lines[i] = lines[i].copyWith(isReadOnly: true);
  }
}

/// Marks every line of each named section in [sections] that appears in
/// [readOnlySectionNames] as read-only, in place.
void _applyNamedSectionsToLines({
  required List<CodeLine> lines,
  required Map<String, NamedSection> sections,
  required Set<String> readOnlySectionNames,
}) {
  for (final name in readOnlySectionNames) {
    final section = sections[name];

    if (section == null) {
      continue;
    }

    final lastLineIndex = section.lastLine ?? lines.length - 1;

    for (int i = section.firstLine; i <= lastLineIndex; i++) {
      lines[i] = lines[i].copyWith(isReadOnly: true);
    }
  }
}

/// Assumes that there is only one visible section.
///If there are more than one, the first one will be used,
///and the rest will be ignored.
Map<String, HiddenRange> _visibleSectionsToHiddenRanges(
  Set<String> names,
  Map<String, NamedSection> namedSections,
  CodeLines lines,
) {
  final section = namedSections.getByKeys(names).firstOrNull;

  final result = <String, HiddenRange>{};

  if (section == null) {
    if (lines.lines.last.textRange.end > 0 && names.isNotEmpty) {
      result['beginning'] = HiddenRange(
        0,
        lines.lines.last.textRange.end,
        firstLine: 0,
        lastLine: lines.lines.length - 1,
        wholeFirstLine: true,
      );
    }
    return result;
  }

  final startLine = lines.lines[section.firstLine];
  if (startLine.textRange.start > 0) {
    result['beginning'] = HiddenRange(
      0,
      startLine.textRange.start,
      firstLine: 0,
      lastLine: section.firstLine - 1,
      wholeFirstLine: true,
    );
  }
  final lastLine = section.lastLine;
  if (lastLine != null && lastLine < lines.lines.length - 1) {
    final start = lines.lines[lastLine].textRange.end;
    final end = lines.lines.last.textRange.end;

    // Can be equal if the last line has no \n.
    if (end > start) {
      result['ending'] = HiddenRange(
        start,
        end,
        firstLine: lastLine,
        lastLine: lines.lines.length - 1,
        wholeFirstLine: false,
      );
    }
  }
  return result;
}

/// Hidden ranges for the comments, keyed by each comment's offset.
///
/// A service comment hides its own text. In visible-section presentation
/// mode, the visible section's two tag lines are scaffolding rather than
/// content: when a tag line carries nothing but the comment, the whole
/// line — the whitespace before the comment and the line break after it —
/// is hidden, so the presented section renders flush with its contents.
/// A tag that shares its line with code keeps the line: the code before
/// the comment belongs to the section.
Map<int, HiddenRange> _commentsToHiddenRanges(
  Iterable<SingleLineComment> comments, {
  required NamedSection? visibleSection,
  required String text,
  required CodeLines lines,
}) {
  final result = <int, HiddenRange>{};

  for (final comment in comments) {
    result[comment.characterIndex] = _commentHiddenRange(
      comment,
      visibleSection: visibleSection,
      text: text,
      lines: lines,
    );
  }

  return result;
}

HiddenRange _commentHiddenRange(
  SingleLineComment comment, {
  required NamedSection? visibleSection,
  required String text,
  required CodeLines lines,
}) {
  final commentStart = comment.characterIndex;
  final commentEnd = commentStart + comment.outerContent.length;

  final hidesOnlyItself =
      visibleSection == null ||
      !_isVisibleSectionTagLine(comment, visibleSection) ||
      !_lineCarriesOnlyTheComment(comment, text: text, lines: lines) ||
      // A last line with no trailing line break has no line break to cut.
      commentEnd >= text.length ||
      text[commentEnd] != '\n';

  return HiddenRange(
    hidesOnlyItself
        ? commentStart
        : lines.lines[comment.lineIndex].textRange.start,
    hidesOnlyItself ? commentEnd : commentEnd + 1,
    firstLine: comment.lineIndex,
    lastLine: comment.lineIndex,
    wholeFirstLine: !hidesOnlyItself,
  );
}

/// Whether [comment] is one of the visible [section]'s own tag comments.
///
/// A section with no ending tag only ever has its start tag cut, and a
/// start and an end tag on the same line describe an empty section whose
/// single line is left alone.
///
/// The tag is recognized by the same patterns that define the section, not
/// by the line it sits on: a service comment that is not this section's tag
/// — `// readonly`, another section's tag, prose containing the tag's words
/// — keeps its remnants even when it sits alone on the section's first
/// line, which a section with no start tag has at line 0.
bool _isVisibleSectionTagLine(SingleLineComment comment, NamedSection section) {
  if (section.lastLine == section.firstLine) {
    return false;
  }

  final isStartLine =
      comment.lineIndex == section.firstLine &&
      BracketsStartEndNamedSectionParser.startRe
          .allMatches(comment.innerContent)
          .any((match) => match.group(3) == section.name);

  final isEndLine =
      comment.lineIndex == section.lastLine &&
      BracketsStartEndNamedSectionParser.endRe
          .allMatches(comment.innerContent)
          .any((match) => match.group(3) == section.name);

  return isStartLine || isEndLine;
}

/// Whether the comment is the only thing on its line.
bool _lineCarriesOnlyTheComment(
  SingleLineComment comment, {
  required String text,
  required CodeLines lines,
}) {
  final lineStart = lines.lines[comment.lineIndex].textRange.start;

  return text.substring(lineStart, comment.characterIndex).trim().isEmpty;
}

/// The hidden range end upstream uses: the end of [line] excluding its
/// trailing newline.
int _upstreamEndOfRange(CodeLine line) {
  var end = line.textRange.end - 1;
  if (line.text[line.text.length - 1] != '\n') {
    end++;
  }
  return end;
}

/// Affinity with which the start of the replaced range is recovered for an
/// edit that removes the first visible character after a hidden range.
///
/// [visibleAfter] is the value being applied and [visibleRangeAfter] the
/// changed range in the old visible text. An edit whose first removed
/// character is the first visible character after a hidden range owned by
/// a folded block recovers with [TextAffinity.upstream] so the block's
/// content is not swallowed by the replacement. The guard is keyed on
/// what the edit removes, not on the direction the visible text's length
/// moved, so replacing the closer with longer text is protected like a
/// deletion is. A pure insertion at that point removes nothing and keeps
/// [TextAffinity.downstream], as does any edit at a hidden range no
/// folded block owns — a named section's marker comment.
TextAffinity _editStartAffinity(
  Code code,
  TextEditingValue visibleAfter,
  TextRange visibleRangeAfter,
) {
  // The replaced range in the old visible text ends here; an empty one
  // means the edit removed nothing — a pure insertion — and keeps the
  // downstream recovery.
  final removedEnd =
      code.visibleText.length -
      visibleAfter.text.length +
      visibleRangeAfter.end;
  if (removedEnd <= visibleRangeAfter.start) {
    return TextAffinity.downstream;
  }

  final recoveredStart = code.hiddenRanges.recoverPosition(
    visibleRangeAfter.start,
    placeHiddenRanges: TextAffinity.downstream,
  );
  final range = code.hiddenRanges.ranges.firstWhereOrNull(
    (range) =>
        range.start == recoveredStart &&
        code.foldedBlocks.any(
          (block) =>
              block.firstLine == range.firstLine &&
              block.lastLine == range.lastLine,
        ),
  );

  return range == null ? TextAffinity.downstream : TextAffinity.upstream;
}

/// Whether a foldable block other than [block] starts on the very line
/// [block] ends on.
///
/// This is the "another block at the end of the first" case: the last line
/// closes this block and opens the next one at the same time.
bool _startsAnotherFoldableBlock(Code code, FoldableBlock block) =>
    code.foldableBlocks.any(
      (other) => !other.isSameLines(block) && other.firstLine == block.lastLine,
    );

/// Looks up the block starting on [line], preferring an already folded block
/// so a stale foldable block never shadows the folded one.
FoldableBlock? _getFoldableBlockByStartLine(Code code, int line) {
  // It is important that we try to take a block from folded blocks first
  // and only then from foldable blocks.
  return code.foldedBlocks.firstWhereOrNull(
        (block) => block.firstLine == line,
      ) ??
      code.foldableBlocks.firstWhereOrNull((block) => block.firstLine == line);
}

/// Clamps a selection's offsets to [textLength], keeping negatives at 0 and
/// overshooting offsets at the end.
TextSelection _clampSelection(TextSelection selection, int textLength) {
  int clampOffset(int offset) {
    if (offset < 0) {
      return 0;
    }
    if (offset > textLength) {
      return textLength;
    }
    return offset;
  }

  return selection.copyWith(
    baseOffset: clampOffset(selection.baseOffset),
    extentOffset: clampOffset(selection.extentOffset),
  );
}

/// Folds this code at the same blocks as the [oldCode] is.
/// Re-folds [oldCode]'s blocks in this code.
///
/// [changedOldLines] is the range of lines the edit that produced this code
/// replaced in [oldCode], when the caller knows it. See
/// [FoldableBlockMatcher.changedOldLines].
Code _copyWithFolding(
  Code code, {
  required Set<FoldableBlock> foldedBlocks,
  required HiddenRangesBuilder hiddenRangesBuilder,
}) {
  final hiddenRanges = hiddenRangesBuilder.ranges;

  final hiddenLineRangesBuilder = HiddenLineRangesBuilder(
    codeLines: code.lines,
    hiddenRanges: hiddenRanges,
  );

  // Folding that hides exactly what was already hidden leaves the visible text
  // and its highlighting alone, and the visible highlight depends on nothing
  // else. This is the case on every edit of a document with nothing folded:
  // `foldedAs` reassembles the code, matches no blocks, and would otherwise
  // cut and re-split the whole highlight tree a second time per keystroke.
  final visibleUnchanged = hiddenRanges == code.hiddenRanges;

  return Code._(
    text: code.text,
    foldableBlocks: code.foldableBlocks,
    foldedBlocks: foldedBlocks,
    hiddenLineRanges: hiddenLineRangesBuilder.hiddenLineRanges,
    hiddenRanges: hiddenRanges,
    hiddenRangesBuilder: hiddenRangesBuilder,
    highlighted: code.highlighted,
    invalidBlocks: code.invalidBlocks,
    lines: code.lines,
    namedSections: code.namedSections,
    visibleHighlighted: visibleUnchanged
        ? code.visibleHighlighted
        : hiddenRanges.cutHighlighted(code.highlighted)?.splitLines(),
    visibleText: visibleUnchanged
        ? code.visibleText
        : hiddenRanges.cutString(code.text),
    visibleSectionNames: code.visibleSectionNames,
  );
}
