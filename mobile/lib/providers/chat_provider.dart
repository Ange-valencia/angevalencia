import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../models.dart';

/// État global de l'Assistance par écrit : conversations du client connecté
/// et compteur de réponses non lues (badge de l'onglet « Assistance »).
class ChatProvider extends ChangeNotifier {
  ChatProvider(this._api);

  final ApiClient _api;

  List<ChatConversation> _conversations = const [];
  bool _loading = false;
  String? _error;

  List<ChatConversation> get conversations => _conversations;
  bool get loading => _loading;
  String? get error => _error;
  int get unreadTotal =>
      _conversations.fold(0, (sum, c) => sum + c.unreadForClient);

  Future<void> loadConversations() async {
    if (_api.token.isEmpty) return;
    _loading = true;
    try {
      final json = await _api.get('/chat/conversations');
      if (json is List) {
        _conversations = json
            .map((c) => ChatConversation.fromJson(
                Map<String, dynamic>.from(c as Map)))
            .toList();
        _error = null;
      }
    } catch (e) {
      _error = '$e';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Crée une conversation (contexte produit/commande optionnel) et renvoie
  /// la conversation créée (avec l'accueil du robot si applicable).
  Future<ChatConversation?> createConversation({
    String? subject,
    int? productId,
    int? orderId,
    String? initialMessage,
  }) async {
    final res = await _api.post('/chat/conversations', body: {
      if (subject != null && subject.trim().isNotEmpty)
        'subject': subject.trim(),
      if (productId != null) 'product_id': productId,
      if (orderId != null) 'order_id': orderId,
      if (initialMessage != null && initialMessage.trim().isNotEmpty)
        'initial_message': initialMessage.trim(),
    });
    await loadConversations();
    if (res is Map && res['conversation'] is Map) {
      return ChatConversation.fromJson(
          Map<String, dynamic>.from(res['conversation'] as Map));
    }
    return _conversations.isEmpty ? null : _conversations.first;
  }
}
