import 'package:material_ui/material_ui.dart';

/// Non-web stand-in for the web-only [04.performance] benchmark entrypoint.
///
/// The real demo imports `dart:js_interop` to read `flutterCanvasKit`, so the
/// unified `example/lib/main.dart` hub imports this file off the web through a
/// conditional import and keeps every platform buildable.
class CodeEditor extends StatelessWidget {
  const CodeEditor({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'The 04.performance benchmark uses dart:js_interop and runs on the '
              'web. Run it with: flutter run -d chrome -t '
              'lib/04.performance/main.dart',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
