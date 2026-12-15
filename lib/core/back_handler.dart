import 'package:flutter/foundation.dart';

class BackDismissRegistry extends ChangeNotifier {
  BackDismissRegistry._();

  static final BackDismissRegistry instance = BackDismissRegistry._();

  final List<({Object key, VoidCallback onDismiss})> _stack = [];

  bool get hasActive => _stack.isNotEmpty;

  void register(Object key, VoidCallback onDismiss) {
    _stack.removeWhere((entry) => identical(entry.key, key));
    _stack.add((key: key, onDismiss: onDismiss));
    notifyListeners();
  }

  void unregister(Object key) {
    final before = _stack.length;
    _stack.removeWhere((entry) => identical(entry.key, key));
    if (_stack.length != before) {
      notifyListeners();
    }
  }

  bool tryDismissTop() {
    if (_stack.isEmpty) return false;
    final top = _stack.removeLast();
    notifyListeners();
    top.onDismiss();
    return true;
  }
}
