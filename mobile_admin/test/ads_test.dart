import 'package:angevalencia_admin/core/api_client.dart';
import 'package:angevalencia_admin/models.dart';
import 'package:angevalencia_admin/screens/ads_screen.dart';
import 'package:angevalencia_admin/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _formats = <(String, Size)>[
  ('smartphone', Size(390, 844)),
  ('tablette', Size(820, 1180)),
  ('ordinateur', Size(1440, 900)),
];

Map<String, dynamic> _adJson() => {
  'id': 1,
  'partner_id': 3,
  'partner_name': 'Partenaire Alpha',
  'partner_is_active': true,
  'title': 'Offre partenaire',
  'subtitle': '-20% cette semaine',
  'image_url': 'https://example.test/banner.jpg',
  'cta_label': 'Voir l’offre',
  'target_type': 'product',
  'target_product_id': 7,
  'is_active': true,
  'sort_order': 1,
  'stats': {'views': 42, 'clicks': 7, 'ctr': 16.7},
};

Map<String, dynamic> _boardJson() => {
  'ads': [_adJson()],
  'partners': [
    {
      'id': 3,
      'name': 'Partenaire Alpha',
      'contact_name': 'Awa',
      'is_active': true,
    },
  ],
  'totals': {
    'campaigns': 1,
    'active': 1,
    'partners': 1,
    'views': 42,
    'clicks': 7,
    'ctr': 16.7,
  },
};

class _FakeApi extends ApiClient {
  final List<String> calls = [];
  Map<String, dynamic>? lastBody;

  @override
  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? query,
    bool auth = true,
    bool noCache = false,
    Duration? timeout,
  }) async {
    calls.add('GET $path');
    if (path == '/admin/ads') return _boardJson();
    if (path == '/admin/products') {
      return [
        {'id': 7, 'name': 'Produit Test'},
      ];
    }
    return const [];
  }

  @override
  Future<dynamic> put(String path, {Object? body}) async {
    calls.add('PUT $path');
    lastBody = Map<String, dynamic>.from(body as Map);
    return _adJson();
  }
}

void main() {
  test('statut calculé selon activation et fenêtre de diffusion', () {
    final now = DateTime(2026, 12, 26);
    final base = AdCampaign.fromJson(_adJson());
    expect(adStatus(base, now), 'En cours');
    expect(
      adStatus(AdCampaign.fromJson({..._adJson(), 'is_active': false}), now),
      'Désactivée',
    );
    expect(
      adStatus(
        AdCampaign.fromJson({
          ..._adJson(),
          'starts_at': '2027-01-01T00:00:00',
        }),
        now,
      ),
      'Programmée',
    );
    expect(
      adStatus(
        AdCampaign.fromJson({..._adJson(), 'ends_at': '2025-01-01T00:00:00'}),
        now,
      ),
      'Terminée',
    );
  });

  for (final (name, size) in _formats) {
    testWidgets('gestion des publicités et statistiques lisible sur $name',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _FakeApi();
      await tester.pumpWidget(
        MultiProvider(
          providers: [Provider<ApiClient>.value(value: api)],
          child: MaterialApp(
            theme: buildAngeValenciaTheme(),
            home: const AdsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Publicités & partenaires'), findsOneWidget);
      expect(find.text('Offre partenaire'), findsOneWidget);
      expect(find.textContaining('Partenaire Alpha'), findsWidgets);
      expect(find.text('42'), findsWidgets); // visibilités
      expect(find.text('7'), findsWidgets); // clics
      expect(find.text('16.7%'), findsWidgets); // CTR
      expect(find.text('En cours'), findsOneWidget);
      expect(api.calls, contains('GET /admin/ads'));

      // Désactivation réelle via l'API.
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(api.calls, contains('PUT /admin/ads/1'));
      expect(api.lastBody?['is_active'], isFalse);

      // Onglet partenaires.
      await tester.tap(find.byType(Tab).at(1));
      await tester.pumpAndSettle();
      expect(find.text('Partenaire Alpha'), findsWidgets);
      expect(find.text('Awa • Actif'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
