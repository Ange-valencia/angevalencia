import 'package:angevalencia/models.dart';
import 'package:angevalencia/theme.dart';
import 'package:angevalencia/widgets/rating_stars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('avis clients', () {
    test('les cinq libelles officiels sont presents', () {
      expect(ratingLabel(1), 'Très déçu');
      expect(ratingLabel(2), 'Déçu');
      expect(ratingLabel(3), 'Correct');
      expect(ratingLabel(4), 'Très bien');
      expect(ratingLabel(5), 'Excellent');
      expect(ratingLabels.length, 5);
    });

    test('une note sans commentaire est acceptee cote modele', () {
      final review = ProductReview.fromJson({
        'id': 1,
        'product_id': 7,
        'rating': 4,
        'comment': null,
        'user_name': 'Alice',
        'verified_purchase': true,
        'created_at': '2026-12-15T10:00:00Z',
      });
      expect(review.comment, isNull);
      expect(review.rating, 4);
      expect(review.verifiedPurchase, isTrue);
      expect(review.userName, 'Alice');
    });

    test('identite publique sans coordonnees', () {
      final review = ProductReview.fromJson({
        'id': 2,
        'product_id': 7,
        'rating': 5,
        'comment': 'Excellent',
        'user_name': 'Client AngeValencia',
      });
      expect(review.userName, isNot(contains('@')));
      expect(review.userName, isNot(contains('+225')));
    });

    test('synthese : moyenne, nombre et repartition', () {
      final summary = ReviewSummary.fromJson({
        'product_id': 7,
        'average': 4.5,
        'count': 6,
        'distribution': {'1': 0, '2': 0, '3': 1, '4': 2, '5': 3},
      });
      expect(summary.average, 4.5);
      expect(summary.count, 6);
      expect(summary.distribution['5'], 3);
      expect(
        summary.distribution.values.fold<int>(0, (a, b) => a + b),
        summary.count,
      );
    });

    test('produit : moyenne et repartition fournies par l API', () {
      final product = Product.fromJson({
        'id': 7,
        'category_id': 1,
        'name': 'Téléphone',
        'price_xof': 25000,
        'delivery_delay_text': '2 jours',
        'is_flash_offer': false,
        'is_popular': false,
        'is_active': true,
        'average_rating': 4.0,
        'review_count': 3,
        'rating_distribution': {'4': 3},
      });
      expect(product.averageRating, 4.0);
      expect(product.reviewCount, 3);
      expect(product.ratingDistribution['4'], 3);
    });

    testWidgets('cinq etoiles et badge achat verifie sur petit ecran', (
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
              child: Column(
                children: [
                  RatingStars(rating: 4),
                  SizedBox(height: 8),
                  VerifiedPurchaseBadge(),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.star), findsNWidgets(4));
      expect(find.byIcon(Icons.star_border), findsOneWidget);
      expect(find.text('Achat vérifié'), findsOneWidget);
      expect(find.textContaining('@'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('etoiles tactiles renvoient la note choisie', (tester) async {
      int? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RatingStars(
              rating: 0,
              tappable: true,
              onTap: (v) => chosen = v,
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.star_border).at(2));
      expect(chosen, 3);
    });
  });
}
