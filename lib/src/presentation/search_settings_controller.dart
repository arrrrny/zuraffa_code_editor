import 'package:flutter/widgets.dart';

import '../search/settings.dart';
import '../search/widget/search_settings_widget.dart';

/// Controller that is responsible for storing [SearchSettings]
/// and notifying the listeners whenever the [value] changes.
///
/// Primary use is to manage [SearchSettingsWidget].
class SearchSettingsController extends ValueNotifier<SearchSettings> {
  SearchSettingsController() : super(SearchSettings.empty) {
    patternController.addListener(_onPatternControllerChanged);
  }

  final patternController = TextEditingController();

  void toggleCaseSensitivity() {
    value = value.copyWith(isCaseSensitive: !value.isCaseSensitive);
  }

  void toggleIsRegExp() {
    value = value.copyWith(isRegExp: !value.isRegExp);
  }

  void _onPatternControllerChanged() {
    value = value.copyWith(pattern: patternController.text);
  }

  @override
  void dispose() {
    patternController.dispose();
    super.dispose();
  }
}
