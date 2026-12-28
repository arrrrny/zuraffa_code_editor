import 'package:material_ui/material_ui.dart';

import '01.minimal/main.dart' as minimal;
import '02.code_field/main.dart' as code_field;
import '03.change_language_theme/main.dart' as language_theme;
import '04.performance/web_unavailable_demo.dart'
    if (dart.library.js_interop) '04.performance/main.dart'
    as performance;

void main() {
  runApp(const ExampleHubApp());
}

/// The canonical `example/lib/main.dart` entrypoint for pub.dev.
///
/// Launches a hub that links all four sub-demos while keeping the existing
/// `01..04` entrypoints intact.
class ExampleHubApp extends StatelessWidget {
  const ExampleHubApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'zuraffa_code_editor examples',
      home: const ExampleHubScreen(),
    );
  }
}

class ExampleHubScreen extends StatelessWidget {
  const ExampleHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final demos = <_DemoEntry>[
      _DemoEntry(
        key: const ValueKey('hub-01-minimal'),
        title: '01 · Minimal',
        subtitle: 'CodeController with an ordinary TextField',
        demo: () => const minimal.CodeEditor(),
      ),
      _DemoEntry(
        key: const ValueKey('hub-02-code-field'),
        title: '02 · CodeField',
        subtitle: 'Gutter, folding, and basic autocompletion',
        demo: () => const code_field.CodeEditor(),
      ),
      _DemoEntry(
        key: const ValueKey('hub-03-language-theme'),
        title: '03 · Language & Theme',
        subtitle: 'Change language, theme, and analyzer dynamically',
        demo: () => const language_theme.MyApp(),
      ),
      _DemoEntry(
        key: const ValueKey('hub-04-performance'),
        title: '04 · Performance',
        subtitle: 'Large-document benchmark (web-oriented)',
        demo: () => const performance.CodeEditor(),
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('zuraffa_code_editor examples')),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: demos.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final demo = demos[index];
          return Card(
            child: ListTile(
              key: demo.key,
              title: Text(demo.title),
              subtitle: Text(demo.subtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        _DemoShell(title: demo.title, child: demo.demo()),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _DemoEntry {
  const _DemoEntry({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.demo,
  });

  final Key key;
  final String title;
  final String subtitle;
  final Widget Function() demo;
}

class _DemoShell extends StatelessWidget {
  const _DemoShell({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: child,
    );
  }
}
