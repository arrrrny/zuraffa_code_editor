import 'package:material_ui/material_ui.dart';
import 'package:zuraffa_code_editor/zuraffa_code_editor.dart';

import '../common/snippets.dart';
import '../common/themes.dart';
import 'constants.dart';
import 'widgets/dropdown_selector.dart';

const _defaultLanguage = 'dart';
const _defaultTheme = 'monokai-sublime';

const _defaultAnalyzer = DefaultLocalAnalyzer();
final _dartAnalyzer = DartPadAnalyzer();

const toggleButtonColor = Color.fromARGB(124, 255, 255, 255);
const toggleButtonActiveColor = Colors.white;

final _analyzers = [_defaultAnalyzer, _dartAnalyzer];

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _language = _defaultLanguage;
  String _theme = _defaultTheme;
  AbstractAnalyzer _analyzer = _defaultAnalyzer;

  bool _showNumbers = true;
  bool _showErrors = true;
  bool _showFoldingHandles = true;

  final _codeFieldFocusNode = FocusNode();
  late final _codeController = CodeController(
    language: builtinLanguages[_language],
    namedSectionParser: const BracketsStartEndNamedSectionParser(),
    text: dartSnippet,
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: themes[_theme]?['root']?.backgroundColor,
      appBar: AppBar(
        title: const Text('Code Editor'),
        actions: [
          const SizedBox(width: 12),
          DropdownSelector(
            onChanged: _setLanguage,
            icon: Icons.code,
            value: _language,
            values: languageList,
          ),
          const SizedBox(width: 12),
          DropdownSelector<AbstractAnalyzer>(
            onChanged: _setAnalyzer,
            icon: Icons.bug_report,
            value: _analyzer,
            values: _analyzers,
            itemToString: (item) => item.runtimeType.toString(),
          ),
          const SizedBox(width: 12),
          DropdownSelector(
            onChanged: _setTheme,
            icon: Icons.color_lens,
            value: _theme,
            values: themeList,
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  color: _showNumbers
                      ? toggleButtonActiveColor
                      : toggleButtonColor,
                  onPressed: () => setState(() {
                    _showNumbers = !_showNumbers;
                  }),
                  icon: const Icon(Icons.numbers),
                ),
                const SizedBox(width: 8),
                IconButton(
                  color: _showErrors
                      ? toggleButtonActiveColor
                      : toggleButtonColor,
                  onPressed: () => setState(() {
                    _showErrors = !_showErrors;
                  }),
                  icon: const Icon(Icons.cancel),
                ),
                const SizedBox(width: 8),
                IconButton(
                  color: _showFoldingHandles
                      ? toggleButtonActiveColor
                      : toggleButtonColor,
                  onPressed: () => setState(() {
                    _showFoldingHandles = !_showFoldingHandles;
                  }),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              // A ListView would give CodeField unbounded height; the default
              // reEditor renderer needs a bounded viewport.
              child: CodeTheme(
                data: CodeThemeData(styles: themes[_theme]),
                child: CodeField(
                  focusNode: _codeFieldFocusNode,
                  controller: _codeController,
                  textStyle: const TextStyle(fontFamily: 'SourceCode'),
                  gutterStyle: GutterStyle(
                    textStyle: const TextStyle(color: Colors.purple),
                    showLineNumbers: _showNumbers,
                    showErrors: _showErrors,
                    showFoldingHandles: _showFoldingHandles,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _codeController.dispose();
    _codeFieldFocusNode.dispose();

    for (final analyzer in _analyzers) {
      analyzer.dispose();
    }

    super.dispose();
  }

  void _setLanguage(String value) {
    setState(() {
      _language = value;
      _codeController.language = builtinLanguages[value];
      _analyzer = _defaultAnalyzer;
      // `setLanguage` early-returns when the new mode is identical to the
      // current one (`html` and `xml` share a single `Mode`), so assign the
      // analyzer explicitly to keep the controller in step with the dropdown.
      _codeController.analyzer = _defaultAnalyzer;

      _codeFieldFocusNode.requestFocus();
    });
  }

  void _setAnalyzer(AbstractAnalyzer value) {
    setState(() {
      _codeController.analyzer = value;
      _analyzer = value;
    });
  }

  void _setTheme(String value) {
    setState(() {
      _theme = value;
      _codeFieldFocusNode.requestFocus();
    });
  }
}
