import 'package:angevalencia/core/api_client.dart';
import 'package:angevalencia/core/order_filters.dart';
import 'package:angevalencia/models.dart';
import 'package:angevalencia/screens/orders_screen.dart';
import 'package:angevalencia/theme.dart';
import 'package:angevalencia/widgets/rating_stars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Vérification unique des trois formats : smartphone, tablette, ordinateur.
/// Les nouveaux écrans doivent rester lisibles sans débordement ni exception.
const _formats = <(String, Size)>[
  ('smartphone', Size(360, 780)),
  ('tablette', Size(820, 1180)),
  ('ordinateur', Size(1440, 900)),
];

class _FakeApiClient extends ApiClient {
  @override
  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? query,
    bool auth = true,
  }) async {
    if (path == '/orders') {
      return [
        {
          'id': 1,
          'code': 'AV-2026-0001',
          'unique_code': 'CMD-0001',
          'status': 'commande_recue',
          'tracking_status': 'attente_paiement',
          'total_product_xof': 50000,
          'shipping_fee_xof': 2500,
          'created_at': '2026-12-10T09:30:00Z',
          'company': {'id': 1, 'name': 'UTB', 'priority': 1},
          'items': [
            {
              'id': 10,
              'product_id': 7,
              'product_name': 'Téléphone Test',
              'quantity': 1,
              'unit_price_xof': 50000,
              'line_total_xof': 50000,
            },
          ],
          'payments': [],
        },
      ];
    }
    return const [];
  }
}

void main() {
  for (final (name, size) in _formats) {
    testWidgets('Mes achats lisible sur $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [Provider<ApiClient>.value(value: _FakeApiClient())],
          child: MaterialApp(
            theme: buildAngeValenciaTheme(),
            home: const OrdersScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mes achats'), findsWidgets);
      expect(find.byType(FilterChip), findsWidgets);
      // Les huit libellés sont vérifiés en unitaire (order_filters_test.dart) ;
      // la ListView horizontale ne construit que les puces visibles.
      expect(orderFilters.length, 8);
      expect(find.text('En attente de paiement'), findsWidgets);
      expect(find.textContaining('AV-2026-0001'), findsOneWidget);
      expect(find.textContaining('Téléphone Test'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('avis et achat vérifié lisibles sur $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAngeValenciaTheme(),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RatingStars(rating: 4),
                    SizedBox(height: 8),
                    Text('4,5/5 — 6 avis'),
                    Text('1★ 0 · 2★ 0 · 3★ 1 · 4★ 2 · 5★ 3'),
                    SizedBox(height: 8),
                    VerifiedPurchaseBadge(),
                    Text('Alice — Excellent produit'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.star), findsNWidgets(4));
      expect(find.byIcon(Icons.star_border), findsOneWidget);
      expect(find.text('Achat vérifié'), findsOneWidget);
      expect(find.text('4,5/5 — 6 avis'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(VerifiedPurchaseBadge)).width,
        lessThan(size.width),
      );
    });
  }
}
