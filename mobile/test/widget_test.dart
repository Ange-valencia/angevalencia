import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:angevalencia/core/api_client.dart';
import 'package:angevalencia/main.dart';

void main() {
  testWidgets('L\'app démarre sur l\'écran de connexion', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final httpClient = MockClient((request) async {
      if (request.url.path.endsWith('/app-config')) {
        return http.Response(
          jsonEncode({
            'client': {
              'remote_ui': {
                'enabled': false,
                'url': '',
                'version': '0.0.0',
                'min_shell_version_code': 0,
                'fallback_to_native': true,
              }
            },
            'admin': {},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      AngeValenciaApp(api: ApiClient(client: httpClient)),
    );
    await tester.pumpAndSettle();
    expect(find.text('AngeValencia'), findsWidgets);
    expect(find.text('Connexion'), findsOneWidget);
  });
}
