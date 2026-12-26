part of '../code_controller.dart';

extension _CodeControllerSearchAnalysis on CodeController {
  /// Registers every language [language] can embed under the name it names it.
  ///
  /// `highlight` looks an embedded sub-language up **by name** in the language
  /// registry, so a mode that embeds one cannot find it unless that name is
  /// registered. Without this, `_processSubLanguage` gives up and hands the
  /// embedded fragment back as one plain node — markdown's `<b>html</b>`, dart's
  /// doc comments, erb's Ruby, and every other embedding silently lose their
  /// highlighting.
  ///
  /// The references live on child modes, not on the top one (markdown's
  /// `Mode(begin: "<", end: ">", subLanguage: ["xml"])` is one of its
  /// `contains`), so the tree is walked. The walk then follows the referenced
  /// languages' own references — dart embeds markdown, whose mode embeds xml —
  /// so a second-level embed is registered too; each name is handled once,
  /// which bounds the walk over [subLanguages] even though some modes
  /// reference each other in a cycle (xml and xquery include themselves).
  /// Only the names this mode's graph reaches are registered, so setting a
  /// language cannot make another language's embeddings worse, and a reference
  /// outside [subLanguages] stays exactly as unhighlighted as it was before.
  void _registerSubLanguages(Mode language) {
    final references = <String>{};
    _collectSubLanguageReferences(language, references, {});
    if (references.isEmpty) {
      return;
    }

    final pending = references.toList();
    final handled = <String>{};
    while (pending.isNotEmpty) {
      final name = pending.removeLast();
      if (!handled.add(name)) {
        continue;
      }

      final subLanguage = subLanguages[name];
      if (subLanguage == null) {
        continue;
      }

      highlight.registerLanguage(name, subLanguage);
      final nested = <String>{};
      _collectSubLanguageReferences(subLanguage, nested, {});
      pending.addAll(nested);
    }
  }

  /// Gathers every sub-language name reachable from [mode], following
  /// `contains`, `variants`, `starts` and `refs` the way the highlighter's
  /// own compiler does, and skipping modes already [seen] so a self- or
  /// cross-referencing mode cannot loop.
  void _collectSubLanguageReferences(
    Mode mode,
    Set<String> into,
    Set<Mode> seen,
  ) {
    if (!seen.add(mode)) {
      return;
    }

    into.addAll(mode.subLanguage ?? const []);

    for (final child in mode.contains ?? const <Mode?>[]) {
      if (child != null) {
        _collectSubLanguageReferences(child, into, seen);
      }
    }
    for (final variant in mode.variants ?? const <Mode?>[]) {
      if (variant != null) {
        _collectSubLanguageReferences(variant, into, seen);
      }
    }
    final starts = mode.starts;
    if (starts != null) {
      _collectSubLanguageReferences(starts, into, seen);
    }
    for (final ref in mode.refs?.values ?? const <Mode>[]) {
      _collectSubLanguageReferences(ref, into, seen);
    }
  }

  void _showSuggestionsOrHide(List<String> suggestions) {
    if (suggestions.isNotEmpty) {
      popupController.show(suggestions);
    } else {
      popupController.hide();
    }
  }

  /// The custom trigger armed at the caret, and where the prefix it was handed
  /// starts in [text].
  ///
  /// The scan covers the caret's own line only, and takes the **last**
  /// occurrence of [CustomAutocompleteTrigger.trigger] in it. Both halves matter:
  /// the last occurrence is what makes the prefix mean "the text typed after the
  /// trigger" rather than "everything since it was first typed", and the line
  /// bound is what keeps a prefix from swallowing the lines below a trigger typed
  /// long ago. First registered trigger wins.
  ({CustomAutocompleteTrigger trigger, int prefixStart})?
  _armedCustomTrigger() {
    final caret = selection.start;
    if (caret < 0) {
      // The field's first value round-trip carries a caret of -1.
      return null;
    }

    // `caret - 1` is -1 at the start of the document, and `lastIndexOf`
    // refuses that, so the line start is 0 rather than a scan back from it.
    final lineStart = caret == 0 ? 0 : text.lastIndexOf('\n', caret - 1) + 1;
    final lineBeforeCaret = text.substring(lineStart, caret);
    for (final trigger in customAutocompleteTriggers) {
      final prefixStart = lineBeforeCaret.lastIndexOf(trigger.trigger);
      if (prefixStart < 0) {
        continue;
      }

      return (
        trigger: trigger,
        prefixStart: lineStart + prefixStart + trigger.trigger.length,
      );
    }

    return null;
  }

  void _dismissSuggestions() {
    if (popupController.enabled) {
      popupController.hide();
    }
  }

  void _dismissSearch() {
    searchController.hideSearch(returnFocusToCodeField: true);
  }
}
