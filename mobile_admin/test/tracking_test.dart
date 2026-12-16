import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia_admin/models.dart';
import 'package:angevalencia_admin/screens/order_detail_screen.dart';
import 'package:angevalencia_admin/theme.dart';

OrderInfo _order(String tracking) => OrderInfo(
  id: 1,
  code: 'CMD-001',
  status: 'commande_recue',
  trackingStatus: tracking,
  totalProductXof: 1000,
);

void main() {
  test('le statut suivant suit les six étapes client', () {
    expect(nextTrackingStatus('attente_paiement'), 'payee');
    expect(nextTrackingStatus('payee'), 'preparee');
    expect(nextTrackingStatus('preparee'), 'remise_transporteur');
    expect(nextTrackingStatus('remise_transporteur'), 'disponible_agence');
    expect(nextTrackingStatus('disponible_agence'), 'retiree');
    expect(nextTrackingStatus('retiree'), isNull);
  });

  testWidgets('l admin peut faire avancer le suivi', (tester) async {
    var advanced = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAngeValenciaTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: TrackingEditor(
              order: _order('preparee'),
              onAdvance: () async => advanced = true,
              onSave: (_, __) async {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('En préparation'), findsWidgets);
    expect(find.text('Passer à l\'étape suivante'), findsOneWidget);
    await tester.tap(find.text('Passer à l\'étape suivante'));
    await tester.pumpAndSettle();
    expect(advanced, isTrue);
  });

  testWidgets('la dernière étape désactive le bouton suivant', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAngeValenciaTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: TrackingEditor(
              order: _order('retiree'),
              onAdvance: () async {},
              onSave: (_, __) async {},
            ),
          ),
        ),
      ),
    );

    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Dernière étape atteinte'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(button.onPressed, isNull);
  });
}
