import 'package:angevalencia_admin/core/api_client.dart';
import 'package:angevalencia_admin/models.dart';
import 'package:angevalencia_admin/screens/reviews_screen.dart';
import 'package:angevalencia_admin/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Map<String, dynamic> reviewJson({
  required int id,
  required int rating,
  bool hidden = false,
  bool verified = true,
  String comment = 'Commentaire',
  String product = 'Téléphone Test',
}) => {
  'id': id,
  'product_id': 7,
  'product_name': product,
  'rating': rating,
  'rating_label': reviewRatingLabel(rating),
  'comment': comment,
  'user_name': 'Alice',
  'verified_purchase': verified,
  'is_hidden': hidden,
  'hidden_reason': hidden ? 'Injure' : null,
  'created_at': '2026-12-15T10:00:00Z',
};

Map<String, dynamic> boardJson() => {
  'reviews': [
    reviewJson(id: 1, rating: 5, comment: 'Excellent produit'),
    reviewJson(id: 2, rating: 1, comment: 'Injure', hidden: true),
    reviewJson(id: 3, rating: 3, comment: 'Correct', verified: false),
  ],
  'stats': [
    {
      'product_id': 7,
      'product_name': 'Téléphone Test',
      'count': 2,
      'average': 4.0,
      'distribution': {'1': 0, '2': 0, '3': 0, '4': 0, '5': 2},
    },
  ],
  'total': 3,
  'hidden_count': 1,
  'average_all': 4.0,
};

class _FakeApiClient extends ApiClient {
  bool moderationCalled = false;
  Map<String, dynamic>? lastBody;

  @override
  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? query,
    bool auth = true,
    bool noCache = false,
    Duration? timeout,
  }) async {
    if (path == '/admin/reviews') return boardJson();
    return {};
  }

  @override
  Future<dynamic> put(String path, {Object? body}) async {
    moderationCalled = true;
    lastBody = Map<String, dynamic>.from(body as Map);
    return {'id': 1, 'is_hidden': true, 'hidden_reason': 'Injure'};
  }
}

void main() {
  group('administration des avis', () {
    test('parsing complet avis + statistiques + payload', () {
      final board = ReviewBoard.fromJson(boardJson());
      expect(board.total, 3);
      expect(board.hiddenCount, 1);
      expect(board.averageAll, 4.0);
      expect(board.reviews.length, 3);
      expect(board.stats.single.count, 2);
      expect(board.stats.single.average, 4.0);
      expect(board.reviews[1].isHidden, isTrue);
      expect(board.reviews[1].hiddenReason, 'Injure');
      expect(board.reviews[1].verifiedPurchase, isTrue);
      expect(board.reviews[2].verifiedPurchase, isFalse);
    });

    test('filtres visibility, verified, note et recherche', () {
      final reviews = ReviewBoard.fromJson(boardJson()).reviews;
      expect(filterReviews(reviews).length, 3);
      expect(filterReviews(reviews, hiddenFilter: 'hidden').length, 1);
      expect(filterReviews(reviews, hiddenFilter: 'visible').length, 2);
      expect(filterReviews(reviews, verifiedOnly: true).length, 2);
      expect(filterReviews(reviews, rating: 1).length, 1);
      expect(
        filterReviews(reviews, query: 'injure').single.id,
        2,
        reason: 'le motif n est pas un critere : le commentaire l est',
      );
      expect(filterReviews(reviews, query: 'Téléphone').length, 3);
      expect(filterReviews(reviews, rating: 2), isEmpty);
    });

    test('une note negative n est pas supprimee', () {
      final reviews = ReviewBoard.fromJson(boardJson()).reviews;
      final negative = reviews.where((r) => r.rating == 1).toList();
      expect(negative, hasLength(1));
      expect(
        negative.single.isHidden,
        isTrue,
        reason: 'masquee, pas supprimee',
      );
    });

    testWidgets('ecran avis : stats, filtres et moderation avec motif', (
      tester,
    ) async {
      final api = _FakeApiClient();
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [Provider<ApiClient>.value(value: api)],
          child: MaterialApp(
            theme: buildAngeValenciaTheme(),
            home: const ReviewsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Avis clients'), findsWidgets);
      expect(find.text('Avis reçus'), findsOneWidget);
      expect(find.text('Note moyenne'), findsOneWidget);
      expect(find.text('Avis masqués'), findsOneWidget);
      expect(find.text('Notes moyennes par produit'), findsOneWidget);
      expect(find.text('Masqué'), findsOneWidget);
      expect(find.text('Achat vérifié'), findsWidgets);
      expect(find.text('Motif : Injure'), findsOneWidget);

      // Masquer un avis visible exige un motif : bouton désactivé tant que vide.
      final hideButtons = find.widgetWithText(
        OutlinedButton,
        'Masquer avec motif',
      );
      expect(hideButtons, findsWidgets);
      await tester.tap(hideButtons.first);
      await tester.pumpAndSettle();
      expect(find.text('Masquer cet avis'), findsOneWidget);
      FilledButton? confirm = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Masquer'),
      );
      expect(confirm.onPressed, isNull, reason: 'motif obligatoire');

      await tester.enterText(
        find.byType(TextField).last,
        'Commentaire injurieux',
      );
      await tester.pump();
      confirm = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Masquer'),
      );
      expect(confirm.onPressed, isNotNull);
      await tester.tap(find.widgetWithText(FilledButton, 'Masquer'));
      await tester.pumpAndSettle();
      expect(api.moderationCalled, isTrue);
      expect(api.lastBody?['is_hidden'], isTrue);
      expect(api.lastBody?['reason'], 'Commentaire injurieux');
    });

    testWidgets('rétablir un avis masqué n exige pas de motif', (tester) async {
      final api = _FakeApiClient();
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [Provider<ApiClient>.value(value: api)],
          child: MaterialApp(
            theme: buildAngeValenciaTheme(),
            home: const ReviewsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // La liste est construite paresseusement : on isole d'abord les avis
      // masqués pour que le bouton « Rétablir » soit dans le viewport.
      await tester.tap(find.widgetWithText(FilterChip, 'Masqués'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(OutlinedButton, 'Rétablir'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Rétablir'));
      await tester.pumpAndSettle();
      expect(find.text('Masquer cet avis'), findsNothing);
      expect(api.moderationCalled, isTrue);
      expect(api.lastBody?['is_hidden'], isFalse);
    });

    // Vérification unique des trois formats : smartphone, tablette, ordinateur.
    for (final (name, size) in const <(String, Size)>[
      ('smartphone', Size(360, 780)),
      ('tablette', Size(820, 1180)),
      ('ordinateur', Size(1440, 900)),
    ]) {
      testWidgets('tableau de bord avis lisible sur $name', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MultiProvider(
            providers: [Provider<ApiClient>.value(value: _FakeApiClient())],
            child: MaterialApp(
              theme: buildAngeValenciaTheme(),
              home: const ReviewsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Avis clients'), findsWidgets);
        expect(find.text('Avis reçus'), findsOneWidget);
        expect(find.text('Note moyenne'), findsOneWidget);
        expect(find.text('Avis masqués'), findsOneWidget);
        expect(find.text('Excellent produit'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
