import 'package:angevalencia/core/api_client.dart';
import 'package:angevalencia/models.dart';
import 'package:angevalencia/providers/chat_provider.dart';
import 'package:angevalencia/screens/support_chat_screen.dart';
import 'package:angevalencia/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Map<String, dynamic> _msg(int id, String sender, String body,
        {String? delivered, String? read}) =>
    {
      'id': id,
      'conversation_id': 1,
      'sender_type': sender,
      'sender_id': sender == 'client' ? 7 : null,
      'sender_name': sender == 'robot' ? 'Assistant Angevalencia' : '',
      'body': body,
      'media_id': null,
      'media_url': null,
      'kind': 'chat',
      'intent': null,
      'status': 'sent',
      'delivered_at': delivered,
      'read_at': read,
      'created_at': '2026-12-07T10:00:00',
    };

Map<String, dynamic> _conversationJson() => {
      'id': 1,
      'client_id': 7,
      'subject': 'Question sur la robe',
      'status': 'open',
      'mode': 'robot',
      'effective_mode': 'robot',
      'robot_global_enabled': true,
      'needs_human': false,
      'context_product_id': 3,
      'context_order_id': null,
      'context_product_name': 'Robe Ankara',
      'context_order_code': null,
      'last_message_at': '2026-12-07T10:00:00',
      'closed_at': null,
      'created_at': '2026-12-07T09:00:00',
      'updated_at': '2026-12-07T10:00:00',
      'unread_for_client': 1,
      'unread_for_admin': 0,
      'pending_drafts': 0,
      'is_pending_for_admin': false,
      'last_message': _msg(4, 'robot', 'La robe est à 12 500 FCFA.'),
    };

Map<String, dynamic> _payload(List<Map<String, dynamic>> messages) => {
      'conversation': _conversationJson(),
      'messages': messages,
    };

class _FakeApiClient extends ApiClient {
  int readCalls = 0;
  final List<Map<String, dynamic>> sent = [];

  @override
  Future<dynamic> get(String path,
      {Map<String, dynamic>? query, bool auth = true}) async {
    if (path == '/chat/conversations') return [_conversationJson()];
    return _payload(_messages());
  }

  List<Map<String, dynamic>> _messages() => [
        _msg(1, 'client', 'Question 1',
            delivered: '2026-12-07T10:01:00', read: '2026-12-07T10:02:00'),
        _msg(2, 'client', 'Question 2', delivered: '2026-12-07T10:01:00'),
        _msg(3, 'client', 'Question 3'),
        _msg(4, 'robot', 'La robe est à 12 500 FCFA.'),
      ];

  @override
  Future<dynamic> post(String path, {Object? body, bool auth = true}) async {
    if (path.endsWith('/read')) {
      readCalls++;
      return _payload(_messages());
    }
    if (path.endsWith('/messages')) {
      final b = Map<String, dynamic>.from(body as Map);
      sent.add(b);
      return _payload([
        ..._messages(),
        _msg(5, 'client', b['body']?.toString() ?? ''),
      ]);
    }
    return {};
  }
}

void main() {
  test('parsing conversation et messages du chat', () {
    final conv = ChatConversation.fromJson(_conversationJson());
    expect(conv.title, 'Question sur la robe');
    expect(conv.effectiveMode, 'robot');
    expect(conv.unreadForClient, 1);
    expect(conv.lastMessage?.isRobot, isTrue);

    final msg = ChatMessage.fromJson(_msg(9, 'client', 'Salut',
        delivered: '2026-12-07T10:00:00'));
    expect(msg.isMine, isTrue);
    expect(msg.readAt, isNull);
    expect(msg.deliveredAt, isNotNull);
  });

  testWidgets('écran de conversation : bulles, reçus et envoi',
      (tester) async {
    final api = _FakeApiClient();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<ChatProvider>(
              create: (ctx) => ChatProvider(ctx.read<ApiClient>())),
        ],
        child: MaterialApp(
          theme: buildAngeValenciaTheme(),
          home: const SupportChatScreen(conversationId: 1),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Assistant Angevalencia'), findsOneWidget);
    expect(find.text('La robe est à 12 500 FCFA.'), findsOneWidget);
    expect(find.text('Lu'), findsOneWidget);
    expect(find.text('Reçu'), findsOneWidget);
    expect(find.text('Envoyé'), findsOneWidget);
    expect(api.readCalls, 1, reason: 'les messages reçus sont marqués lus');

    await tester.enterText(find.byType(TextField), 'Et les tailles ?');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(api.sent, hasLength(1));
    expect(api.sent.first['body'], 'Et les tailles ?');
    expect(find.text('Et les tailles ?'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
