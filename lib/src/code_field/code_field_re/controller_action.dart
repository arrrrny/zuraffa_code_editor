part of '../code_field_re.dart';

/// An action that runs a package-side edit.
///
/// re_editor dispatches its own intents by type, so the action has to accept
/// any intent; what it runs is fixed at construction.
class _ControllerAction extends Action<Intent> {
  final void Function() _run;

  _ControllerAction(this._run);

  @override
  Object? invoke(Intent intent) {
    _run();
    return null;
  }
}
