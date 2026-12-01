import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('window')
external JSObject get _window;

/// Dans une WebView, la navigation est interceptée par le shell Android
/// (`NavigationDelegate`) qui ouvre le lien dans l'application externe.
/// Dans un navigateur classique, le lien s'ouvre normalement.
Future<bool> openExternal(String url) async {
  try {
    final location = _window.getProperty('location'.toJS) as JSObject;
    location.setProperty('href'.toJS, url.toJS);
    return true;
  } catch (_) {
    return false;
  }
}
