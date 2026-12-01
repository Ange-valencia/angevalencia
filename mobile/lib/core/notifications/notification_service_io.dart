import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../../models.dart';
import '../api_client.dart';
import 'notification_rules.dart';

const String _channelId = 'angevalencia_client_notifications';
const String _channelName = 'Notifications AngeValencia';
const String _channelDescription =
    'Suivi des commandes, paiements et livraisons';
const String _periodicTask = 'angevalencia.notifications.periodic';
const String _initialTask = 'angevalencia.notifications.initial';
const String _seenPrefix = 'notif_seen_client_';

/// Canal unique, créé dès le démarrage de l'application.
///
/// Il doit exister avant la demande d'autorisation : sur Android 13+, sans
/// canal, le système considère que l'application n'a rien à notifier et
/// grise le commutateur « Autoriser les notifications » dans les paramètres.
const AndroidNotificationChannel _channel = AndroidNotificationChannel(
  _channelId,
  _channelName,
  description: _channelDescription,
  importance: Importance.high,
  playSound: true,
  enableVibration: true,
);

@pragma('vm:entry-point')
void notificationCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      await NotificationService.instance.backgroundSync();
    } catch (_) {
      // WorkManager réessaiera au prochain cycle.
    }
    return true;
  });
}

class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  Future<void>? _pluginInit;
  Future<void>? _workmanagerInit;
  Timer? _timer;
  bool _syncing = false;
  bool _started = false;

  bool get _isAndroid => Platform.isAndroid;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();

  Future<void> _ensurePlugin() => _pluginInit ??= _initializePlugin();

  Future<void> _initializePlugin() async {
    if (!_isAndroid) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_notification'),
        ),
      );
    } catch (error) {
      // Une initialisation partielle (icône manquante, plugin indisponible)
      // ne doit pas empêcher la création du canal : c'est elle qui rend
      // l'application activable dans les paramètres Android.
      debugPrint('NotificationService: initialisation partielle ($error)');
    }
  }

  Future<void> initialize() async {
    if (!_isAndroid) return;
    await _ensurePlugin();
    // Créer le canal même si l'autorisation n'est pas encore accordée.
    // C'est ce qui rend l'application visible et activable dans
    // Paramètres Android → Applications → Notifications.
    await _ensureChannel();
    _workmanagerInit ??= Workmanager().initialize(
      notificationCallbackDispatcher,
    );
    await _workmanagerInit;
  }

  /// Initialise les notifications et démarre la synchronisation périodique.
  ///
  /// À appeler une seule fois au lancement de l'application.
  Future<void> start() async {
    if (!_isAndroid || _started) return;
    await initialize();
    _started = true;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(syncNow());
    });
    await _registerTasks();
    await syncNow();
  }

  Future<void> _registerTasks() async {
    final constraints = Constraints(networkType: NetworkType.connected);
    await Workmanager().registerPeriodicTask(
      _periodicTask,
      _periodicTask,
      frequency: const Duration(minutes: 15),
      constraints: constraints,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
    await Workmanager().registerOneOffTask(
      _initialTask,
      _initialTask,
      initialDelay: const Duration(seconds: 15),
      constraints: constraints,
      existingWorkPolicy: ExistingWorkPolicy.replace,
    );
  }

  Future<void> _ensureChannel() async {
    await _ensurePlugin();
    await _android?.createNotificationChannel(_channel);
  }

  /// Vrai si le canal a été désactivé par l'utilisateur.
  ///
  /// Android ne permet pas à l'application de réactiver un canal : seul
  /// l'utilisateur peut le faire depuis les paramètres système.
  Future<bool> isChannelBlocked() async {
    if (!_isAndroid) return false;
    await _ensurePlugin();
    final channels = await _android?.getNotificationChannels() ?? const [];
    for (final channel in channels) {
      if (channel.id == _channelId) {
        return channel.importance == Importance.none;
      }
    }
    return false;
  }

  Future<bool> _notificationsEnabled() async {
    return (await _android?.areNotificationsEnabled()) ?? false;
  }

  Future<bool> areNotificationsEnabled() async {
    if (!_isAndroid) return true;
    await _ensurePlugin();
    return _notificationsEnabled();
  }

  Future<bool> requestPermission() async {
    if (!_isAndroid) return true;
    await _ensurePlugin();
    // Le canal doit exister AVANT la demande : c'est une exigence d'Android
    // pour que la permission soit proposée puis appliquée au bon canal.
    await _ensureChannel();
    final granted = await _android?.requestNotificationsPermission() ?? false;
    if (granted) await _ensureChannel();
    return granted;
  }

  Future<bool> openNotificationSettings() async {
    if (!_isAndroid) return false;
    await _ensurePlugin();
    return (await _android?.openAppNotificationSettings()) ?? false;
  }

  Future<void> backgroundSync() async {
    if (!_isAndroid) return;
    await _ensurePlugin();
    if (!await _notificationsEnabled()) return;
    await _ensureChannel();
    await syncNow();
  }

  Future<void> syncNow() async {
    if (!_isAndroid || _syncing) return;
    _syncing = true;
    try {
      await _ensurePlugin();
      if (!await _notificationsEnabled()) return;
      await _ensureChannel();

      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('av_token') ?? '';
      if (token.isEmpty) return;

      final api = ApiClient()..setToken(token);
      final raw = await api.get('/notifications');
      if (raw is! List) return;

      final items =
          raw
              .whereType<Map>()
              .map(
                (item) =>
                    AppNotification.fromJson(item.cast<String, dynamic>()),
              )
              .toList();

      final seenKey = _seenKey(token);
      final lastSeen = prefs.getInt(seenKey);
      final batch = selectClientNotifications(items: items, lastSeen: lastSeen);

      if (lastSeen == null) {
        await prefs.setInt(seenKey, batch.lastSeen ?? 0);
        return;
      }

      for (final notification in batch.fresh) {
        await _show(
          id: notification.id,
          title: notification.title,
          body: notification.body ?? '',
          payload: 'notification:${notification.id}',
        );
      }

      if (batch.lastSeen != null && batch.lastSeen! > lastSeen) {
        await prefs.setInt(seenKey, batch.lastSeen!);
      }
    } catch (_) {
      // Réseau indisponible ou token expiré : nouvel essai au cycle suivant.
    } finally {
      _syncing = false;
    }
  }

  String _seenKey(String token) {
    final suffix =
        token.length <= 12 ? token : token.substring(token.length - 12);
    return '$_seenPrefix$suffix';
  }

  Future<void> _show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    await _plugin.show(
      id: id,
      title: title,
      body: body.isEmpty ? null : body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          styleInformation: body.isEmpty ? null : BigTextStyleInformation(body),
        ),
      ),
      payload: payload,
    );
  }
}
