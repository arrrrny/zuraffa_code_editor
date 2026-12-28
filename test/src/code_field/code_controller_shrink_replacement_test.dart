import 'package:flutter_test/flutter_test.dart';
import 'package:highlight/languages/java.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';

/// #198 — a full-text replacement that shrinks the document and is not a
/// prefix of the old text must replace the whole document on the default
/// (reEditor) renderer. Before the fix the controller held the old text
/// truncated to the new length instead of the new text.
void main() {
  Future<CodeController> pumpReEditor(WidgetTester wt, String text) async {
    final controller = CodeController(text: text, language: java);
    addTearDown(controller.dispose);
    await wt.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CodeField(controller: controller)),
      ),
    );
    await wt.pumpAndSettle();
    return controller;
  }

  Future<CodeController> pumpTextField(WidgetTester wt, String text) async {
    final controller = CodeController(text: text, language: java);
    addTearDown(controller.dispose);
    await wt.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CodeField(
            controller: controller,
            renderer: CodeFieldRenderer.textField,
          ),
        ),
      ),
    );
    await wt.pumpAndSettle();
    return controller;
  }

  Future<void> replaceShorter(
    WidgetTester wt,
    CodeController controller,
    String from,
    String to,
  ) async {
    controller.value = TextEditingValue(
      text: from,
      selection: TextSelection.collapsed(offset: from.length),
    );
    await wt.pumpAndSettle();
    expect(controller.text, from);

    controller.value = TextEditingValue(
      text: to,
      selection: TextSelection.collapsed(offset: to.length),
    );
    await wt.pumpAndSettle();
    expect(controller.text, to);
  }

  testWidgets('shorter non-prefix replacement on the default reEditor renderer '
      'replaces the whole document', (wt) async {
    final controller = await pumpReEditor(wt, '');

    await replaceShorter(wt, controller, ' >> be', 'xyz');
    await replaceShorter(wt, controller, 'abc', 'be');
    await replaceShorter(wt, controller, ' >> be', '@ann');
  });

  testWidgets('incremental growing replacements on the reEditor renderer '
      'remain correct', (wt) async {
    final controller = await pumpReEditor(wt, '');

    for (final step in [' >> ', ' >> b', ' >> be', ' >> bex', ' >> bexyz']) {
      controller.value = TextEditingValue(
        text: step,
        selection: TextSelection.collapsed(offset: step.length),
      );
      await wt.pumpAndSettle();
      expect(controller.text, step);
    }
  });

  testWidgets('shorter non-prefix replacement on the textField renderer '
      'replaces the whole document', (wt) async {
    final controller = await pumpTextField(wt, '');

    await replaceShorter(wt, controller, ' >> be', 'xyz');
    await replaceShorter(wt, controller, 'abc', 'be');
    await replaceShorter(wt, controller, ' >> be', '@ann');
  });
}
