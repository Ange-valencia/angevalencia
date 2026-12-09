import 'package:angevalencia_admin/core/api_client.dart';
import 'package:angevalencia_admin/models.dart';
import 'package:angevalencia_admin/screens/communication_center_screen.dart';
import 'package:angevalencia_admin/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Map<String, dynamic> _conversationJson() => {
      'id': 1,
      'client_id': 7,
      'subject': 'Question sur la robe',
      'status': 'open',
      'mode': 'assistance',
      'effective_mode': 'assistance',
      'robot_global_enabled': true,
      'needs_human': true,
      'context_product_id': 3,
      'context_order_id': null,
      'context_product_name': 'Robe Ankara',
      'context_order_code': null,
      'last_message_at': '2026-12-07T10:00:00',
      'closed_at': null,
      'created_at': '2026-12-07T09:00:00',
      'updated_at': '2026-12-07T10:00:00',
      'unread_for_client': 0,
      'unread_for_admin': 2,
      'pending_drafts': 1,
      'is_pending_for_admin': true,
      'last_message': {
        'id': 5,
        'conversation_id': 1,
        'sender_type': 'client',
        'sender_id': 7,
        'sender_name': 'Alice Koné',
        'body': 'La robe est dispo en taille L ?',
        'media_id': null,
        'media_url': null,
        'kind': 'chat',
        'intent': null,
        'status': 'sent',
        'delivered_at': null,
        'read_at': null,
        'created_at': '2026-12-07T10:00:00',
      },
      'client': {
        'id': 7,
        'full_name': 'Alice Koné',
        'phone': '+2250700000002',
        'email': 'alice@example.com',
      },
    };

class _FakeApiClient extends ApiClient {
  @override
  Future<dynamic> get(String path,
      {Map<String, dynamic>? query, bool auth = true,
      bool noCache = false, Duration? timeout}) async {
    switch (path) {
      case '/admin/chat/conversations':
        return {
          'total': 1,
          'items': [_conversationJson()],
        };
      case '/admin/chat/stats':
        return {
          'robot_enabled': true,
          'default_mode': 'robot',
          'total_conversations': 1,
          'pending_conversations': 1,
          'unread_for_admin': 2,
          'pending_drafts': 1,
          'robot_messages_today': 3,
          'messages_today': 5,
        };
      case '/admin/chat/robot-config':
        return {
          'enabled': true,
          'default_mode': 'robot',
          'greeting': 'Bonjour !',
        };
      default:
        return {};
    }
  }
}

void main() {
  test('parsing conversation admin (client, mode, non-lus)', () {
    final conv = ChatConversation.fromJson(_conversationJson());
    expect(conv.client?.fullName, 'Alice Koné');
    expect(conv.mode, 'assistance');
    expect(conv.unreadForAdmin, 2);
    expect(conv.needsHuman, isTrue);
    expect(conv.isPendingForAdmin, isTrue);
    expect(convChatModeLabel(conv.mode), 'Mode assistance');
  });

  testWidgets('centre de communication : robot, stats et conversation',
      (tester) async {
    tester.view.physicalSize = const Size(1100, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: _FakeApiClient()),
        ],
        child: MaterialApp(
          theme: buildAngeValenciaTheme(),
          home: const CommunicationCenterScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Centre de communication'), findsWidgets);
    expect(find.text('Robot de communication'), findsOneWidget);
    expect(find.text('Alice Koné'), findsOneWidget);
    expect(find.textContaining('Intervention requise'), findsOneWidget);
    expect(find.text('En attente'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}

String convChatModeLabel(String mode) => chatModeLabel(mode);
