import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'handoff_source.dart';

/// Transfert de session entre le shell natif et l'UI Flutter Web Admin.
///
/// Le shell natif possède déjà un JWT (SharedPreferences). Au chargement de
/// la WebView, il demande un code à usage unique puis l'ajoute au fragment
/// d'URL. L'UI web échange ce code contre un JWT et le stocke dans son propre
/// localStorage — aucune reconnexion manuelle n'est nécessaire.
class HandoffService {
  HandoffService(this.api);

  final ApiClient api;

  Future<bool> consume({required bool admin}) async {
    final code = readHandoffCode();
    if (code == null) return false;
    try {
      final res = await api.post(
        '/auth/handoff/exchange',
        auth: false,
        body: {'code': code},
      );
      if (res is! Map) return false;
      final token = (res['token'] ?? '').toString();
      if (token.isEmpty) return false;
      final user = res['user'];

      final prefs = await SharedPreferences.getInstance();
      if (admin) {
        await prefs.setString('admin_token', token);
        if (user is Map) {
          await prefs.setString('admin_user', jsonEncode(user));
        }
        await prefs.setInt(
          'admin_last_activity',
          DateTime.now().millisecondsSinceEpoch,
        );
      } else {
        await prefs.setString('av_token', token);
      }
      api.setToken(token);
      return true;
    } catch (_) {
      // Code expiré / déjà utilisé : l'UI web affichera l'écran de connexion.
      return false;
    } finally {
      clearHandoffFromUrl();
    }
  }
}
