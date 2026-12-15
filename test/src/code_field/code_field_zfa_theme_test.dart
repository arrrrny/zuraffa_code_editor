import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zuraffa_code_editor/src/wip/autocomplete/popup.dart';
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';
import 'package:zuraffa_ui/zfa.dart';

const _background = Color(0xFF00FF00);
const _foreground = Color(0xFF0000FF);
const _popover = Color(0xFFFF0000);

/// The `Container` inside [Popup] paints the suggestion popup's background.
Color? _popupBackground(WidgetTester tester) {
  final decoration =
      tester
              .widget<Container>(
                find
                    .descendant(
                      of: find.byType(Popup),
                      matching: find.byType(Container),
                    )
                    .last,
              )
              .decoration
          as BoxDecoration;

  return decoration.color;
}

ZfaThemeData _theme({ShadTextTheme? textTheme}) => ZfaThemeData(
  brightness: Brightness.light,
  colorScheme: const ShadSlateColorScheme.light(
    background: _background,
    foreground: _foreground,
    popover: _popover,
  ),
  textTheme: textTheme,
);

void main() {
  testWidgets('paints the ZfaTheme background and text colour', (tester) async {
    final controller = CodeController(text: 'void main() {}');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ZfaTheme(
        data: _theme(),
        child: MaterialApp(
          home: Scaffold(
            body: CodeField(
              controller: controller,
              renderer: CodeFieldRenderer.textField,
            ),
          ),
        ),
      ),
    );

    expect(
      find.byWidgetPredicate((w) => w is Container && w.color == _background),
      findsWidgets,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).style?.color,
      _foreground,
    );
  });

  testWidgets('prefers the ZfaTheme type scale and popover colour', (
    tester,
  ) async {
    final controller = CodeController(text: 'void main() {}');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ZfaTheme(
        data: _theme(
          textTheme: ShadTextTheme(
            p: const TextStyle(fontSize: 7.5, height: 1.25),
          ),
        ),
        child: MaterialApp(
          home: Scaffold(
            body: CodeField(
              controller: controller,
              renderer: CodeFieldRenderer.textField,
              // A decoration nulls the field colour, which is what routes the
              // popup background through the ZfaTheme popover fallback.
              decoration: const BoxDecoration(),
            ),
          ),
        ),
      ),
    );

    final style = tester.widget<TextField>(find.byType(TextField)).style;
    expect(style?.fontSize, 7.5);
    expect(style?.height, 1.25);

    // `windowSize` is filled in a post-frame callback, and the popup is only
    // built once it is non-null.
    await tester.pump();
    controller.popupController.show(const ['abc']);
    await tester.pump();
    addTearDown(controller.popupController.hide);

    expect(_popupBackground(tester), _popover);
  });
}
