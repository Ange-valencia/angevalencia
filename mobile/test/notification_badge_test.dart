import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:angevalencia/core/api_client.dart';
import 'package:angevalencia/screens/home_screen.dart';
import 'package:angevalencia/theme.dart';

class _FakeApiClient extends ApiClient {
  _FakeApiClient(this.notifications);

  final List<Map<String, dynamic>> notifications;

  @override
  Future<dynamic> get(String path,
      {Map<String, dynamic>? query, bool auth = true}) async {
    if (path == '/notifications') return notifications;
    return <dynamic>[];
  }
}

Map<String, dynamic> _notification(int id, {bool isRead = false}) => {
      'id': id,
      'type': 'tracking_en_livraison',
      'title': 'Livraison en cours',
      'body': 'Votre colis est en cours de livraison.',
      'is_read': isRead,
      'created_at': DateTime.now().toIso8601String(),
    };

void main() {
  testWidgets('le badge de notifications se met à jour sans ouvrir l\'écran',
      (tester) async {
    final api = _FakeApiClient([_notification(1)]);

    await tester.pumpWidget(
      Provider<ApiClient>.value(
        value: api,
        child: MaterialApp(
          theme: buildAngeValenciaTheme(),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1'), findsOneWidget);

    api.notifications.add(_notification(2));
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();

    expect(find.text('2'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
