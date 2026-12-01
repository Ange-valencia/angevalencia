import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_service.dart';

/// Demande l'autorisation Android après l'ouverture de session.
///
/// Le canal de notification est créé dès le démarrage par le service. Ce
/// dialogue explique pourquoi l'autorisation est utile, déclenche la vraie
/// demande système, puis propose d'ouvrir les paramètres Android si
/// l'utilisateur a refusé définitivement.
class NotificationPermissionGate extends StatefulWidget {
  const NotificationPermissionGate({
    super.key,
    required this.hasSession,
    required this.storageKey,
    required this.title,
    required this.message,
    required this.settingsMessage,
    required this.child,
  });

  final bool hasSession;
  final String storageKey;
  final String title;
  final String message;
  final String settingsMessage;
  final Widget child;

  @override
  State<NotificationPermissionGate> createState() =>
      _NotificationPermissionGateState();
}

class _NotificationPermissionGateState extends State<NotificationPermissionGate>
    with WidgetsBindingObserver {
  /// Délai avant de reproposer l'écran des paramètres à un utilisateur qui a
  /// déjà été guidé et qui laisse encore les notifications désactivées.
  static const Duration _guideCooldown = Duration(days: 7);

  bool _checking = false;
  bool _scheduled = false;

  String get _lastGuideKey => '${widget.storageKey}_last_guide';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant NotificationPermissionGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.hasSession && widget.hasSession) {
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Au retour des paramètres Android, on vérifie immédiatement si
    // l'utilisateur a activé les notifications.
    if (state == AppLifecycleState.resumed) {
      unawaited(_check(fromResume: true));
    }
  }

  void _schedule() {
    if (!widget.hasSession || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      unawaited(_check());
    });
  }

  Future<void> _check({bool fromResume = false}) async {
    if (!mounted || _checking || !widget.hasSession) return;
    _checking = true;
    try {
      final prefs = await SharedPreferences.getInstance();

      // initialize() crée le canal de notification, même sans autorisation.
      await NotificationService.instance.initialize();
      final enabled =
          await NotificationService.instance.areNotificationsEnabled();
      if (enabled) {
        await prefs.setBool(widget.storageKey, true);
        await prefs.remove(_lastGuideKey);
        if (fromResume) {
          await NotificationService.instance.syncNow();
        }
        return;
      }

      // Sur simple retour au premier plan, ne pas rouvrir de dialogue :
      // l'utilisateur revient peut-être justement des paramètres système.
      if (fromResume) return;

      final now = DateTime.now().millisecondsSinceEpoch;
      final lastGuide = prefs.getInt(_lastGuideKey) ?? 0;
      final alreadyGuided = prefs.getBool(widget.storageKey) == true;

      // Déjà guidé récemment : ne pas harceler l'utilisateur.
      if (alreadyGuided && now - lastGuide < _guideCooldown.inMilliseconds) {
        return;
      }

      if (!alreadyGuided) {
        if (!mounted) return;
        final wants = await showDialog<bool>(
          context: context,
          builder:
              (dialogContext) => AlertDialog(
                title: Text(widget.title),
                content: Text(widget.message),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('Plus tard'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: const Text('Activer'),
                  ),
                ],
              ),
        );

        // "Plus tard" : on reproposera à la prochaine ouverture de session.
        if (wants != true) return;

        final granted = await NotificationService.instance.requestPermission();
        final active =
            await NotificationService.instance.areNotificationsEnabled();
        if (granted && active) {
          await prefs.setBool(widget.storageKey, true);
          await prefs.remove(_lastGuideKey);
          await NotificationService.instance.syncNow();
          return;
        }
      }

      if (!mounted) return;
      final channelBlocked =
          await NotificationService.instance.isChannelBlocked();
      if (!mounted) return;
      final openSettings = await showDialog<bool>(
        context: context,
        builder:
            (dialogContext) => AlertDialog(
              title: const Text('Notifications désactivées'),
              content: Text(
                channelBlocked
                    ? '${widget.settingsMessage}\n\n'
                        'La catégorie de notifications de l\'application '
                        'est aussi désactivée : activez-la dans la liste des '
                        'catégories affichée sur cet écran.'
                    : widget.settingsMessage,
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Fermer'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('Ouvrir les paramètres'),
                ),
              ],
            ),
      );

      // Mémoriser le guidage pour ne pas répéter le dialogue à chaque
      // lancement, tout en permettant de le reproposer après le délai.
      await prefs.setBool(widget.storageKey, true);
      await prefs.setInt(_lastGuideKey, now);
      if (openSettings == true) {
        await NotificationService.instance.openNotificationSettings();
      }
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
