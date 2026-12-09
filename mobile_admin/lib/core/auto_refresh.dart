import 'dart:async';

import 'package:flutter/material.dart';

/// Rafraîchissement automatique d'un écran de données.
///
/// - toutes les [autoRefreshInterval] tant que l'écran est visible et que
///   l'application est au premier plan ;
/// - immédiatement au retour au premier plan ;
/// - jamais pendant qu'un autre écran est affiché par-dessus ;
/// - jamais deux rafraîchissements en même temps : une requête lente ne
///   bloque pas définitivement le mécanisme, elle retarde seulement le
///   suivant.
///
/// L'implémentation de [onAutoRefresh] doit rester *silencieuse* : ne pas
/// afficher d'indicateur de chargement, ne jamais écraser une saisie en cours
/// et conserver l'écran tel quel en cas d'erreur réseau.
mixin AutoRefresh<T extends StatefulWidget> on State<T> {
  Timer? _autoRefreshTimer;
  AppLifecycleListener? _lifecycleListener;
  bool _autoRefreshing = false;

  Duration get autoRefreshInterval => const Duration(seconds: 15);

  Future<void> onAutoRefresh();

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        _tick();
        _restartTimer();
      },
      onInactive: _stopTimer,
      onHide: _stopTimer,
      onPause: _stopTimer,
    );
    _restartTimer();
  }

  void _stopTimer() => _autoRefreshTimer?.cancel();

  void _restartTimer() {
    _stopTimer();
    _autoRefreshTimer = Timer.periodic(autoRefreshInterval, (_) => _tick());
  }

  Future<void> _tick() async {
    if (!mounted || _autoRefreshing) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _autoRefreshing = true;
    try {
      await onAutoRefresh();
    } catch (_) {
      // Erreur réseau ou autre : l'écran affiché reste inchangé et le
      // prochain tick réessaiera.
    } finally {
      _autoRefreshing = false;
    }
  }

  @override
  void dispose() {
    _stopTimer();
    _lifecycleListener?.dispose();
    super.dispose();
  }
}
