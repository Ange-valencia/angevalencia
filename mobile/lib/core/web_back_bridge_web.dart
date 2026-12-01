import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';

import 'navigation.dart';

@JS('window')
external JSObject get _window;

/// Expose deux fonctions au shell Android :
/// — `window.avCanGoBack()` : vrai si un écran Flutter peut être dépilé ;
/// — `window.avGoBack()` : dépile l'écran courant.
///
/// Le bouton retour matériel du téléphone est ainsi traité par le Navigator
/// Flutter de l'UI web, sans dépendre de l'historique du navigateur.
void installWebBackBridge() {
  _window.setProperty(
    'avCanGoBack'.toJS,
    (() => appNavigatorKey.currentState?.canPop() ?? false).toJS,
  );
  _window.setProperty(
    'avGoBack'.toJS,
    (() {
      appNavigatorKey.currentState?.maybePop();
    }).toJS,
  );
  // Handshake avec le shell Android : confirme que la première frame Flutter
  // est bien affichée (détection d'écran blanc).
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _window.setProperty('avReady'.toJS, true.toJS);
  });
}
