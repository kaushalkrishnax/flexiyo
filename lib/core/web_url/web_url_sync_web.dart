import 'package:web/web.dart' as web;

void syncBrowserProfilePath(String username) {
  final clean = username.trim().replaceFirst(RegExp(r'^@+'), '');
  if (clean.isEmpty) return;
  final target = '/$clean';
  if (web.window.location.pathname != target) {
    web.window.history.replaceState(null, '', target);
  }
}
