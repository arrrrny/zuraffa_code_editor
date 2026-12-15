import 'package:material_ui/material_ui.dart';
import 'package:highlight/languages/java.dart';
import 'package:zuraffa_code_editor/src/gutter/fold_toggle.dart';
import 'package:zuraffa_code_editor/src/gutter/gutter.dart';
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression test for the upstream issue
/// <https://github.com/akvelon/flutter-code-editor/issues/213>:
///
/// "Foldable block doesn't fold correctly when there is another foldable
/// block at the end of the first."
///
/// The reporter's code has `}void main(){` on one line — the closing brace of
/// `factorial` and the opening brace of `main` share a line. Folding
/// `factorial` made the start of the following block (`}void main(){`)
/// disappear: no row in the gutter, no fold toggle, and its line number gone.
void main() {
  // 0-based lines:
  //  0  // Calculates the factorial of the number.
  //  1  // The number must be >= 0.
  //  2  int factorial(int n){
  //  3    if(n == 0){
  //  4      return 0;
  //  5    }
  //  6
  //  7    return n * factorial(n - 1);
  //  8  }void main(){
  //  9    int num = 5;
  // 10    print('Factorial of $num is ${factorial(num)}');
  // 11  }
  const source =
      '// Calculates the factorial of the number.\n'
      '// The number must be >= 0.\n'
      'int factorial(int n){\n'
      '  if(n == 0){\n'
      '    return 0;\n'
      '  }\n'
      '\n'
      '  return n * factorial(n - 1);\n'
      '}void main(){\n'
      '  int num = 5;\n'
      '  print(\'Factorial of \$num is \${factorial(num)}\');\n'
      '}\n';

  const foldedFactorialText = '''
// Calculates the factorial of the number.
// The number must be >= 0.
int factorial(int n){
}void main(){
  int num = 5;
  print('Factorial of \$num is \${factorial(num)}');
}
''';

  const foldedMainText = '''
// Calculates the factorial of the number.
// The number must be >= 0.
int factorial(int n){
  if(n == 0){
    return 0;
  }

  return n * factorial(n - 1);
}void main(){}
''';
  CodeController createController() =>
      CodeController(text: source, language: java);

  group('A block that follows another one on its closing line.', () {
    test('is a foldable block of its own', () {
      final code = createController().code;

      expect(
        code.foldableBlocks.map((b) => '${b.firstLine}..${b.lastLine}'),
        containsAllInOrder(<String>['0..1', '2..8', '3..5', '8..11']),
      );
    });

    test('keeps its start visible when the block above it is folded', () {
      final controller = createController();

      controller.foldAt(2); // `int factorial(int n){`

      expect(controller.text, foldedFactorialText);
      expect(
        controller.code.hiddenLineRanges.visibleLineNumbers.toList(),
        <int>[0, 1, 2, 8, 9, 10, 11, 12],
      );

      // The following block's first line keeps a row of its own.
      expect(controller.code.hiddenLineRanges.cutLineIndexIfVisible(8), 3);
    });

    test('keeps the gutter and the editor in agreement on the row count', () {
      final controller = createController();

      controller.foldAt(2);

      // Every visible line has a gutter row, and every row of the visible
      // text has a line number. A mismatch here is what makes code scroll
      // out of sync with the line numbers.
      expect(
        controller.code.hiddenLineRanges.visibleLineNumbers.length,
        controller.code.visibleText.split('\n').length,
      );
    });

    test('can be folded on its own', () {
      final controller = createController();

      controller.foldAt(8); // `}void main(){`

      expect(controller.text, foldedMainText);
      expect(
        controller.code.hiddenLineRanges.cutLineIndexIfVisible(8),
        isNotNull,
      );
    });

    test('folding the outer block swallows the inner one, losslessly', () {
      final controller = createController();

      controller.foldAt(2); // `int factorial(int n){` folds 2..8
      controller.foldAt(3); // `  if(n == 0){` folds 3..5

      expect(controller.text, foldedFactorialText);
      expect(controller.code.text, source, reason: 'the full text survives');

      controller.unfoldAt(3);
      controller.unfoldAt(2);
      expect(controller.text, source);
      expect(controller.code.foldedBlocks, isEmpty);
    });
  });

  group('A shared closer that does not begin the line.', () {
    //  0  void f() {
    //  1    int value = 1;
    //  2    if (a &&
    //  3        b &&
    //  4        c) {   <- closes the parentheses block, opens the braces block
    //  5      g();
    //  6    }
    //  7  }
    //
    // `isClosingLine` accepted only a line that *starts* with the closer, so
    // the guard missed this shape and folding the condition hid `c) {` whole —
    // the issue #25 failure mode with a non-leading closer.
    const source =
        'void f() {\n'
        '  int value = 1;\n'
        '  if (a &&\n'
        '      b &&\n'
        '      c) {\n'
        '    g();\n'
        '  }\n'
        '}\n';

    test('is a foldable block of its own', () {
      final code = CodeController(text: source, language: java).code;

      expect(
        code.foldableBlocks.map((b) => '${b.firstLine}..${b.lastLine}'),
        containsAllInOrder(<String>['2..4', '4..6']),
      );
    });

    test('keeps the next block start visible when the condition is folded', () {
      final controller = CodeController(text: source, language: java);

      controller.foldAt(2); // `if (a &&`

      expect(
        controller.code.hiddenLineRanges.cutLineIndexIfVisible(4),
        isNotNull,
        reason:
            '`c) {` closes the condition and opens the next block, so it must '
            'keep a row of its own',
      );
    });
  });

  group('The gutter still offers a fold toggle for the following block.', () {
    testWidgets('The toggle for `main` is rendered', (wt) async {
      wt.view.physicalSize = const Size(800, 1000);
      wt.view.devicePixelRatio = 1.0;
      addTearDown(wt.view.reset);

      final controller = createController();
      addTearDown(controller.dispose);

      controller.foldAt(2); // `int factorial(int n){`
      await wt.pump();

      await wt.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CodeField(
              renderer: CodeFieldRenderer.textField,
              controller: controller,
              gutterStyle: const GutterStyle(showFoldingHandles: true),
            ),
          ),
        ),
      );
      await wt.pumpAndSettle();

      expect(find.byType(GutterWidget), findsOneWidget);

      // The comment block, the folded `factorial` block and the `main` block
      // that starts on the closing line. The `if` block is folded away with
      // its parent, so it has no row to hang a toggle on.
      expect(find.byType(FoldToggle), findsNWidgets(3));
    });
  });

  group('A two-line block that also starts the next one.', () {
    //  0  void f() {
    //  1    int value = 1;
    //  2    if (a &&
    //  3        b) {   <- closes the parentheses block (2..3), opens the braces block (3..5)
    //  4      g();
    //  5    }
    //  6  }
    //
    // The multi-line shape above keeps the closer's own row. Here the block is
    // only two lines long, so there is no content row between the opener and
    // the closer and the two positions coincide: folding the condition hid
    // the shared line whole, which is the reported symptom (akvelon#213).
    const source =
        'void f() {\n'
        '  int value = 1;\n'
        '  if (a &&\n'
        '      b) {\n'
        '    g();\n'
        '  }\n'
        '}\n';

    // The shared line cannot keep a row of its own — a two-line fold always
    // shares one, exactly as upstream glues `method(){}` — so it is glued onto
    // the opener's row, the shape a leading closer already folds to.
    const foldedText = '''
void f() {
  int value = 1;
  if (a &&      b) {
    g();
  }
}
''';

    test('is a foldable block of its own', () {
      final code = CodeController(text: source, language: java).code;

      expect(
        code.foldableBlocks.map((b) => '${b.firstLine}..${b.lastLine}'),
        containsAllInOrder(<String>['2..3', '3..5']),
      );
    });

    test('keeps the shared line on screen when the block above it is folded', () {
      final controller = CodeController(text: source, language: java);

      controller.foldAt(2); // `if (a &&`

      expect(
        controller.text,
        foldedText,
        reason:
            '`b) {` closes the condition and opens the next block, so its text '
            'must survive the fold',
      );
      expect(controller.text, contains('b) {'));
    });

    test('keeps the gutter and the editor in agreement on the row count', () {
      final controller = CodeController(text: source, language: java);

      controller.foldAt(2);

      expect(
        controller.code.hiddenLineRanges.visibleLineNumbers.length,
        controller.code.visibleText.split('\n').length,
      );
    });

    test('round-trips losslessly', () {
      final controller = CodeController(text: source, language: java);

      controller.foldAt(2);
      expect(controller.code.text, source, reason: 'the full text survives');

      controller.unfoldAt(2);
      expect(controller.text, source);
      expect(controller.code.foldedBlocks, isEmpty);
    });

    // Folding both foldable blocks at once — the condition (2..3) and the
    // braces block (3..5) it shares its closer with. Their hidden ranges are
    // disjoint, so the pin exists to catch any future change that makes the
    // two folds disturb one another.
    test('pins the two folds combined, not just one at a time', () {
      final controller = CodeController(text: source, language: java);

      controller.foldAt(2); // `if (a &&` folds 2..3
      controller.foldAt(3); // `    b) {` folds 3..5

      expect(
        controller.text,
        '''
void f() {
  int value = 1;
  if (a &&      b) {  }
}
''',
        reason:
            'each shared line keeps its text on screen; the braces closer '
            'glues onto the shared line\'s row, as any folded closer does',
      );
      expect(
        controller.code.hiddenLineRanges.visibleLineNumbers.toList(),
        <int>[0, 1, 2, 6, 7],
        reason: 'the shared line 3 serves line 5\'s glued `}` on the same row',
      );
      expect(controller.code.text, source, reason: 'the full text survives');

      controller.unfoldAt(3);
      controller.unfoldAt(2);
      expect(controller.text, source);
      expect(controller.code.foldedBlocks, isEmpty);
    });

    test('glues the leading-closer two-line shape as before', () {
      // 0  int factorial(int n){
      // 1  }void main(){
      // 2    int num = 5;
      // 3  }
      //
      // The shared line starts with the closer, so `isClosingLine` already
      // ends the range at its start and the fold glues the two rows. This pins
      // that the new path produces the same shape rather than a different one.
      const leadingCloser =
          'int factorial(int n){\n'
          '}void main(){\n'
          '  int num = 5;\n'
          '}\n';
      final controller = CodeController(text: leadingCloser, language: java);

      controller.foldAt(0);

      expect(
        controller.text,
        'int factorial(int n){}void main(){\n'
        '  int num = 5;\n'
        '}\n',
      );
    });
  });
}
