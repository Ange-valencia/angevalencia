import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';

/// Réglages de l'UI web distante pour l'application Client.
class RemoteUiSettings {
  const RemoteUiSettings({
    required this.enabled,
    required this.url,
    required this.version,
    required this.minShellVersionCode,
    required this.fallbackToNative,
  });

  const RemoteUiSettings.disabled()
      : enabled = false,
        url = '',
        version = '0.0.0',
        minShellVersionCode = 0,
        fallbackToNative = true;

  final bool enabled;
  final String url;
  final String version;
  final int minShellVersionCode;
  final bool fallbackToNative;

  factory RemoteUiSettings.fromJson(Map<dynamic, dynamic>? json) {
    if (json == null) return const RemoteUiSettings.disabled();
    return RemoteUiSettings(
      enabled: json['enabled'] == true,
      url: (json['url'] ?? '').toString(),
      version: (json['version'] ?? '0.0.0').toString(),
      minShellVersionCode:
          int.tryParse('${json['min_shell_version_code'] ?? 0}') ?? 0,
      fallbackToNative: json['fallback_to_native'] != false,
    );
  }

  /// N'accepte que HTTPS et les domaines de production connus : une
  /// configuration compromise ne peut pas charger une page arbitraire.
  bool isUsableFor(int shellVersionCode) {
    if (!enabled || url.isEmpty) return false;
    if (shellVersionCode < minShellVersionCode) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    return _trustedHosts.contains(uri.host);
  }

  static const _trustedHosts = {
    '2-29-14-242.sslip.io',
  };
}

class RemoteConfigService {
  RemoteConfigService(this.api);

  final ApiClient api;

  static const _cacheKey = 'av_remote_ui_client';
  static const _cacheAtKey = 'av_remote_ui_client_at';
  static const _maxCacheAge = Duration(days: 7);

  Future<RemoteUiSettings?> loadClient({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final data = await api
          .get('/app-config', auth: false)
          .timeout(timeout);
      if (data is! Map) return await _cached();
      final client = data['client'];
      if (client is! Map) return await _cached();
      final remoteUi = client['remote_ui'];
      if (remoteUi is! Map) return await _cached();
      await _save(remoteUi);
      return RemoteUiSettings.fromJson(remoteUi);
    } catch (_) {
      // Serveur injoignable : on réutilise la dernière config connue, avec
      // une limite d'âge pour ne jamais rester bloqué sur une URL obsolète.
      return await _cached();
    }
  }

  Future<void> _save(Map<dynamic, dynamic> remoteUi) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode(remoteUi));
      await prefs.setInt(_cacheAtKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  Future<RemoteUiSettings?> _cached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      final at = prefs.getInt(_cacheAtKey);
      if (raw == null || at == null) return null;
      final age = DateTime.now()
          .difference(DateTime.fromMillisecondsSinceEpoch(at));
      if (age > _maxCacheAge) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      return RemoteUiSettings.fromJson(map);
    } catch (_) {
      return null;
    }
  }
}
