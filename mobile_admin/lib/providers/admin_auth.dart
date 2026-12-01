import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/notifications/native_session_bridge.dart';
import '../models.dart';

/// Session admin persistante :
/// — le token + l'utilisateur sont enregistrés sur l'appareil ;
/// — au lancement, la dernière session (si non expirée) est restaurée
///   automatiquement ⇒ plus besoin de ressaisir l'identifiant à chaque ouverture ;
/// — déconnexion automatique après 4 h d'inactivité.
class AdminAuth extends ChangeNotifier {
  AdminAuth(this.api);

  static const _kTokenKey = 'admin_token';
  static const _kUserKey = 'admin_user';
  static const _kLastActivityKey = 'admin_last_activity';

  /// Au-delà de cette durée sans activité, la session est fermée.
  static const Duration kIdleTimeout = Duration(hours: 4);

  static const _kTimeoutCheckInterval = Duration(minutes: 1);

  final ApiClient api;

  AdminUser? user;
  Timer? _idleTimer;

  bool get isLogged => api.token.isNotEmpty;

  /// Restaure la session si elle n'a pas dépassé [kIdleTimeout].
  /// À appeler au démarrage (avant l'écran de login/accueil).
  Future<void> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_kTokenKey);
    if (token == null || token.isEmpty) return;

    final lastActivity = prefs.getInt(_kLastActivityKey);
    final idle =
        lastActivity == null
            ? Duration.zero
            : DateTime.now().difference(
              DateTime.fromMillisecondsSinceEpoch(lastActivity),
            );
    if (idle > kIdleTimeout) {
      logout();
      return;
    }

    api.setToken(token);
    publishNativeSessionToken(token);
    final userJson = prefs.getString(_kUserKey);
    if (userJson != null && userJson.isNotEmpty) {
      try {
        user = AdminUser.fromJson(jsonDecode(userJson) as Map<String, dynamic>);
      } catch (_) {
        user = null;
      }
    }
    notifyListeners();
  }

  Future<void> login(String identifier, String password) async {
    final res = await api.post(
      '/admin/auth/login',
      body: {'identifier': identifier, 'password': password},
      auth: false,
    );
    final token = res['token'] as String;
    if (token.isEmpty) throw ApiException('Réponse invalide du serveur');
    api.setToken(token);
    publishNativeSessionToken(token);
    user = AdminUser.fromJson(res['user'] as Map<String, dynamic>);
    await _persist();
    notifyListeners();
  }

  /// À appeler sur les interactions utilisateur (touches, clics, scroll…).
  Future<void> touch() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      _kLastActivityKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Vérifie périodiquement si [kIdleTimeout] est dépassé → déconnexion auto.
  void startIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Timer.periodic(_kTimeoutCheckInterval, (_) async {
      final prefs = await SharedPreferences.getInstance();
      final lastActivity = prefs.getInt(_kLastActivityKey);
      final idle =
          lastActivity == null
              ? Duration.zero
              : DateTime.now().difference(
                DateTime.fromMillisecondsSinceEpoch(lastActivity),
              );
      if (idle > kIdleTimeout) {
        logout();
      }
    });
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTokenKey, api.token);
    if (user != null) {
      await prefs.setString(_kUserKey, jsonEncode(user!.toJson()));
    }
    await prefs.setInt(
      _kLastActivityKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  /// Crée ou remplace son propre code de connexion admin.
  Future<void> changePassword(String current, String newPassword) async {
    await api.put(
      '/admin/auth/password',
      body: {'current_password': current, 'new_password': newPassword},
    );
  }

  /// Change l'identifiant de connexion admin (email et/ou téléphone).
  /// Met à jour localement l'objet [user] à partir de la réponse serveur.
  Future<void> updateProfile({
    required String currentPassword,
    String? fullName,
    String? email,
    String? phone,
  }) async {
    final body = <String, dynamic>{'current_password': currentPassword};
    final name = fullName?.trim();
    final mail = email?.trim();
    final tel = phone?.trim();
    if (name != null && name.isNotEmpty) body['full_name'] = name;
    if (mail != null && mail.isNotEmpty) body['email'] = mail;
    if (tel != null && tel.isNotEmpty) body['phone'] = tel;
    final res = await api.put('/admin/auth/profile', body: body);
    user = AdminUser.fromJson(res as Map<String, dynamic>);
    await _persist();
    notifyListeners();
  }

  void logout() {
    api.clearToken();
    user = null;
    publishNativeSessionToken(null);
    _idleTimer?.cancel();
    _idleTimer = null;
    SharedPreferences.getInstance().then((prefs) async {
      await prefs.remove(_kTokenKey);
      await prefs.remove(_kUserKey);
      await prefs.remove(_kLastActivityKey);
    });
    notifyListeners();
  }

  /// Adopte la session ouverte dans l'UI web distante.
  ///
  /// Le shell Android lit `window.avSessionToken` et transmet la valeur ici
  /// pour que les notifications système disposent du même JWT.
  Future<void> adoptWebSession(String token) async {
    if (token.isEmpty || token == api.token) return;
    api.setToken(token);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTokenKey, token);
    await prefs.setInt(
      _kLastActivityKey,
      DateTime.now().millisecondsSinceEpoch,
    );
    try {
      final res = await api.get('/admin/auth/me');
      user = AdminUser.fromJson(res as Map<String, dynamic>);
      await prefs.setString(_kUserKey, jsonEncode(user!.toJson()));
    } catch (_) {
      user = null;
    }
    notifyListeners();
  }

  void clearWebSession() {
    if (api.token.isEmpty && user == null) return;
    logout();
  }
}
