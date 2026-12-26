import 'dart:convert';

import 'package:angevalencia/core/api_client.dart';
import 'package:angevalencia/models.dart';
import 'package:angevalencia/screens/home_screen.dart';
import 'package:angevalencia/theme.dart';
import 'package:angevalencia/widgets/partner_ads_carousel.dart';
import 'package:angevalencia/widgets/product_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

const _formats = <(String, Size)>[
  ('smartphone', Size(360, 780)),
  ('tablette', Size(820, 1180)),
  ('ordinateur', Size(1440, 900)),
];

class _AdApi extends ApiClient {
  _AdApi(this.events) : super(client: _FakeHttp(events));

  final List<String> events;

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query, bool auth = true}) async {
    if (path == '/catalog/categories') return [];
    if (path == '/catalog/products') return [_productJson];
    if (path == '/ads/active') return [_adJson, _ad2Json];
    return const [];
  }
}

class _FakeHttp extends http.BaseClient {
  _FakeHttp(this.events);
  final List<String> events;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    events.add('${request.method} ${request.url.path}');
    return http.StreamedResponse(
      Stream.value(utf8.encode('{}')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

const _productJson = {
  'id': 7,
  'name': 'Téléphone Premium Pro Max 256 Go',
  'description': 'Un écran AMOLED lumineux et une batterie longue durée. Livraison en Côte d’Ivoire.',
  'short_description': 'Écran AMOLED lumineux et batterie longue durée',
  'price_xof': 125000,
  'average_rating': 4.5,
  'review_count': 12,
  'rating_distribution': {'1': 0, '2': 0, '3': 1, '4': 3, '5': 8},
};

Map<String, dynamic> _adJson = {
  'id': 1,
  'partner_id': 3,
  'partner_name': 'Partenaire Alpha',
  'title': 'Offre spéciale partenaire',
  'subtitle': 'Jusqu’à -20%',
  'image_url': 'https://example.test/banner1.jpg',
  'cta_label': 'Découvrir',
  'target_type': 'none',
  'is_active': true,
  'stats': {'views': 0, 'clicks': 0, 'ctr': 0.0},
};

Map<String, dynamic> _ad2Json = {
  ..._adJson,
  'id': 2,
  'partner_name': 'Partenaire Beta',
  'title': 'Deuxième offre',
};

Product get _product => Product.fromJson(_productJson);
List<AdCampaign> get _ads =>
    [_adJson, _ad2Json].map((j) => AdCampaign.fromJson(j)).toList();

void main() {
  for (final (name, size) in _formats) {
    testWidgets('carte produit : description courte, étoiles, avis et bouton Achetez ($name)',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAngeValenciaTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 170,
                child: ProductCard(
                  product: _product,
                  onTap: () => taps++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Écran AMOLED lumineux et batterie longue durée'), findsOneWidget);
      expect(find.text('Téléphone Premium Pro Max 256 Go'), findsNothing);
      expect(find.text('125 000 FCFA'), findsOneWidget);
      expect(find.text('4.5 (12)'), findsOneWidget);
      expect(find.byIcon(Icons.star), findsWidgets);
      expect(find.text('Achetez'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
      expect(find.byIcon(Icons.inventory_2_outlined), findsNothing);

      final text = tester.widget<Text>(find.text('Achetez'));
      expect(text.textAlign, TextAlign.center);
      expect(text.style?.color, Colors.white);
      final decorator = tester.widget<DecoratedBox>(
        find.ancestor(of: find.text('Achetez'), matching: find.byType(DecoratedBox)).first,
      );
      expect((decorator.decoration as BoxDecoration).color, AppColors.orange);

      // Le clic sur le bouton ouvre bien la fiche (onTap de la carte).
      await tester.tap(find.text('Achetez'));
      await tester.pump();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('carrousel publicitaire : visibilité, navigation, clic et publicité ($name)',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final events = <String>[];
      final opened = <AdCampaign>[];
      await tester.pumpWidget(
        MultiProvider(
          providers: [Provider<ApiClient>.value(value: _AdApi(events))],
          child: MaterialApp(
            theme: buildAngeValenciaTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PartnerAdsCarousel(ads: _ads, onOpen: opened.add),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PUBLICITÉ'), findsWidgets);
      expect(find.text('Offres de nos partenaires'), findsOneWidget);
      expect(find.text('Offre spéciale partenaire'), findsOneWidget);
      expect(find.text('Partenaire Alpha • Publicité partenaire'), findsOneWidget);
      expect(events.where((e) => e == 'POST /api/ads/1/view'), hasLength(1));

      // Navigation manuelle vers la 2e offre.
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      expect(find.text('Deuxième offre'), findsOneWidget);
      expect(events.where((e) => e == 'POST /api/ads/2/view'), hasLength(1));

      // Clic sur la bannière : compté puis transmis.
      await tester.tap(find.text('Deuxième offre'));
      await tester.pumpAndSettle();
      expect(events.where((e) => e == 'POST /api/ads/2/click'), hasLength(1));
      expect(opened.map((a) => a.id), [2]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('accueil intègre les publicités partenaires ($name)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final events = <String>[];
      await tester.pumpWidget(
        MultiProvider(
          providers: [Provider<ApiClient>.value(value: _AdApi(events))],
          child: MaterialApp(
            theme: buildAngeValenciaTheme(),
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PartnerAdsCarousel), findsOneWidget);
      expect(find.text('Offres de nos partenaires'), findsOneWidget);
      expect(find.byType(ProductCard), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('défilement automatique du carrousel', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final events = <String>[];
    await tester.pumpWidget(
      MultiProvider(
        providers: [Provider<ApiClient>.value(value: _AdApi(events))],
        child: MaterialApp(
          theme: buildAngeValenciaTheme(),
          home: Scaffold(body: PartnerAdsCarousel(ads: _ads, onOpen: (_) {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Offre spéciale partenaire'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Deuxième offre'), findsOneWidget);
    expect(events.where((e) => e == 'POST /api/ads/2/view'), hasLength(1));
  });

  test('description courte tronquée sans débordement', () {
    final p = Product.fromJson({
      ..._productJson,
      'short_description': null,
      'description': 'Un texte très long ' * 30,
    });
    expect(p.cardDescription.length, lessThanOrEqualTo(121));
    expect(p.cardDescription.endsWith('…'), isTrue);
  });
}
