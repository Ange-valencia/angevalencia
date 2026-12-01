import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('window')
external JSObject get _window;

/// Publie le token de session pour le shell Android qui héberge la WebView.
///
/// Une chaîne vide signale une déconnexion explicite. Le shell ne lit la
/// valeur qu'une fois définie : l'absence de propriété (avant restauration)
/// ne doit pas déconnecter la session native.
void publishNativeSessionToken(String? token) {
  _window.setProperty('avSessionToken'.toJS, (token ?? '').toJS);
}
