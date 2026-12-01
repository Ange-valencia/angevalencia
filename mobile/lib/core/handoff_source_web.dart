import 'dart:js_interop';

@JS('window.history.replaceState')
external void _replaceState(JSAny? data, JSAny? unused, JSString url);

/// Lit le code de transfert placé dans le fragment d'URL par le shell natif :
/// `https://…/web/client/…#handoff=CODE`.
///
/// Le fragment n'est jamais envoyé au serveur ni journalisé par le proxy.
String? readHandoffCode() {
  final fragment = Uri.base.fragment;
  if (fragment.isEmpty) return null;
  final code = Uri.splitQueryString(fragment)['handoff']?.trim();
  return (code == null || code.isEmpty) ? null : code;
}

/// Retire le code de l'URL après échange, pour éviter qu'il reste visible
/// dans l'historique ou soit réutilisé.
void clearHandoffFromUrl() {
  try {
    final uri = Uri.base;
    if (uri.fragment.isEmpty) return;
    final clean = Uri.parse(
      '${uri.scheme}://${uri.authority}${uri.path}'
      '${uri.hasQuery ? '?${uri.query}' : ''}',
    );
    _replaceState(null, ''.toJS, clean.toString().toJS);
  } catch (_) {}
}
