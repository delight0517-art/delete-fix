import 'package:flutter/widgets.dart';

/// One search query shared across Mac / iPhone / Android tabs and the
/// "발견된 프로젝트" panel, so switching tabs keeps the filter typed by the user.
///
/// Each tab still owns its own [TextEditingController] (so cursor / focus /
/// disposal stay local); they just mirror their text into and out of this
/// singleton via [bind].
class SharedSearchQuery extends ChangeNotifier {
  SharedSearchQuery._();
  static final SharedSearchQuery instance = SharedSearchQuery._();

  String _value = '';
  String get value => _value;

  void set(String next) {
    if (_value == next) return;
    _value = next;
    notifyListeners();
  }

  /// Wires [controller] to the shared value. Call from `initState`; the
  /// returned closure must be invoked from `dispose` to unhook listeners.
  ///
  /// [onLocalChange] runs after every local edit so the tab can recompute its
  /// filtered list (replaces the existing `setState(() => _query = ...)` body).
  VoidCallback bind(
    TextEditingController controller, {
    required VoidCallback onLocalChange,
  }) {
    if (controller.text != _value) {
      controller.text = _value;
      controller.selection = TextSelection.collapsed(offset: _value.length);
    }

    void local() {
      set(controller.text);
      onLocalChange();
    }

    void remote() {
      if (controller.text == _value) return;
      controller.text = _value;
      controller.selection = TextSelection.collapsed(offset: _value.length);
    }

    controller.addListener(local);
    addListener(remote);

    return () {
      controller.removeListener(local);
      removeListener(remote);
    };
  }
}
