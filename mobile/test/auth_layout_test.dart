import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:angevalencia/core/api_client.dart';
import 'package:angevalencia/providers/auth_provider.dart';
import 'package:angevalencia/screens/auth_screen.dart';
import 'package:angevalencia/theme.dart';

class _FakeApiClient extends ApiClient {
  @override
  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? query,
    bool auth = true,
  }) async {
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> post(String path, {Object? body, bool auth = true}) async {
    return <String, dynamic>{'message': 'Code envoyé'};
  }
}

void main() {
  testWidgets('inscription compacte et lisible sur petit écran Android', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => AuthProvider(_FakeApiClient()),
        child: MaterialApp(
          theme: buildAngeValenciaTheme(),
          home: const AuthScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Inscription'));
    await tester.pumpAndSettle();

    final phone = tester.widget<TextField>(find.byType(TextField).at(2));
    expect(phone.decoration?.hintText, isNull);
    expect(phone.decoration?.prefixIcon, isA<Text>());
    expect((phone.decoration!.prefixIcon as Text).data, '🇨🇮');

    await tester.enterText(find.byType(TextField).at(0), 'Client Test');
    await tester.enterText(find.byType(TextField).at(1), 'client@example.com');
    await tester.enterText(find.byType(TextField).at(2), '0000000000');
    await tester.ensureVisible(find.text('Recevoir le code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recevoir le code'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextField).last);
    await tester.pumpAndSettle();

    final otpFinder = find.byType(TextField).last;
    final otp = tester.widget<TextField>(otpFinder);
    expect(otp.maxLength, 4);
    expect(otp.textAlign, TextAlign.center);
    expect(tester.getSize(otpFinder).width, lessThanOrEqualTo(170));

    await tester.enterText(otpFinder, '1234');
    expect(otp.controller?.text, '1234');
    expect(find.textContaining('disponibles en Côte d’Ivoire'), findsOneWidget);
    expect(find.textContaining('2 mois'), findsNothing);
    expect(find.text('07 08 09 10 11'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
