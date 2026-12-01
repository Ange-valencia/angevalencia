import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia/models.dart';
import 'package:angevalencia/theme.dart';
import 'package:angevalencia/widgets/order_tracking_progress.dart';

void main() {
  test('les anciens statuts sont convertis vers le suivi client', () {
    expect(legacyTrackingStatus('commande_recue'), 'confirmee');
    expect(legacyTrackingStatus('achat_chine'), 'preparee');
    expect(legacyTrackingStatus('expedition'), 'remise_livreur');
    expect(legacyTrackingStatus('en_transit'), 'en_livraison');
    expect(legacyTrackingStatus('arrivee_ci'), 'en_livraison');
    expect(legacyTrackingStatus('disponible_compagnie'), 'arrivee_destination');
    expect(legacyTrackingStatus('recuperee'), 'arrivee_destination');
  });

  testWidgets('progression lisible sur petit écran sans date ni téléphone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAngeValenciaTheme(),
        home: const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(12),
            child: Column(
              children: [
                OrderTrackingProgress(status: 'en_livraison'),
                SizedBox(height: 12),
                TrackingArrivalBanner(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final step in trackingSteps) {
      expect(find.text(trackingLabel(step)), findsOneWidget);
    }
    expect(find.text('En cours'), findsOneWidget);
    expect(find.text('Votre colis est arrivé à destination !'), findsOneWidget);
    expect(
      find.text(
        'Vous pouvez suivre les modalités de réception prévues pour votre commande.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Contacter le livreur'), findsNothing);
    expect(find.textContaining(RegExp(r'\d{2}/\d{2}')), findsNothing);
    expect(find.textContaining(RegExp(r'\+?\d{8,}')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les exceptions affichent un message sans progression', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAngeValenciaTheme(),
        home: const Scaffold(body: OrderTrackingProgress(status: 'annulee')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Commande annulée'), findsOneWidget);
    expect(find.text('En cours'), findsNothing);
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
  });
}
