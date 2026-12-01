import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/notifications/native_session_bridge.dart';
import '../models.dart';

class AuthProvider extends ChangeNotifier {
  AuthProvider(this._api) {
    _restore();
  }

  final ApiClient _api;
  User? _user;
  bool _loading = false;
  bool _restoring = true;
  String? _error;

  User? get user => _user;
  bool get isLoggedIn => _user != null;
  bool get hasToken => _api.token.isNotEmpty;
  bool get loading => _loading;
  bool get restoring => _restoring;
  String? get error => _error;

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('av_token');
    if (token == null) {
      _restoring = false;
      notifyListeners();
      return;
    }
    _api.setToken(token);
    publishNativeSessionToken(token);
    try {
      final json = await _api.get('/auth/me');
      _user = User.fromJson(json);
    } catch (e) {
      await prefs.remove('av_token');
      _api.clearToken();
      publishNativeSessionToken(null);
    } finally {
      _restoring = false;
      notifyListeners();
    }
  }

  Future<bool> requestRegistrationCode({
    required String fullName,
    required String email,
    required String phone,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await _api.post(
        '/auth/register/request-code',
        auth: false,
        body: {'full_name': fullName, 'email': email, 'phone': phone},
      );
      return true;
    } catch (e) {
      _error = e.toString();
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<bool> verifyRegistrationCode({
    required String email,
    required String code,
  }) async {
    return _authenticate(
      () => _api.post(
        '/auth/register/verify',
        auth: false,
        body: {'email': email, 'code': code},
      ),
    );
  }

  Future<bool> requestLoginCode({required String identifier}) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await _api.post(
        '/auth/login/request-code',
        auth: false,
        body: {'identifier': identifier},
      );
      return true;
    } catch (e) {
      _error = e.toString();
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<bool> verifyLoginCode({
    required String identifier,
    required String code,
  }) async {
    return _authenticate(
      () => _api.post(
        '/auth/login/verify',
        auth: false,
        body: {'identifier': identifier, 'code': code},
      ),
    );
  }

  Future<bool> _authenticate(Future<dynamic> Function() call) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final json = await call();
      _user = User.fromJson(json['user']);
      _api.setToken(json['token']);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('av_token', json['token']);
      publishNativeSessionToken(json['token']);
      return true;
    } catch (e) {
      _error = e.toString();
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    _api.clearToken();
    _user = null;
    publishNativeSessionToken(null);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('av_token');
    notifyListeners();
  }

  /// Adopte la session ouverte dans l'UI web distante.
  ///
  /// Le shell Android lit `window.avSessionToken` et transmet la valeur ici
  /// pour que les notifications système disposent du même JWT.
  Future<void> adoptWebSession(String token) async {
    if (token.isEmpty || token == _api.token) return;
    _api.setToken(token);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('av_token', token);
    try {
      final json = await _api.get('/auth/me');
      _user = User.fromJson(json);
    } catch (_) {
      _user = null;
    }
    notifyListeners();
  }

  Future<void> clearWebSession() async {
    if (_api.token.isEmpty && _user == null) return;
    await logout();
  }

  Future<String?> updateProfile({int? cityId, int? preferredCompanyId}) async {
    try {
      final json = await _api.put(
        '/auth/profile',
        body: {'city_id': cityId, 'preferred_company_id': preferredCompanyId},
      );
      _user = User.fromJson(json);
      notifyListeners();
      return null;
    } catch (e) {
      return e.toString();
    }
  }
}
