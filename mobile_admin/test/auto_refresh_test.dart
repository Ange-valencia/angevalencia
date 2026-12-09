import 'dart:async';
import 'dart:convert';

import 'package:angevalencia_admin/core/api_client.dart';
import 'package:angevalencia_admin/models.dart';
import 'package:angevalencia_admin/screens/product_form_screen.dart';
import 'package:angevalencia_admin/screens/products_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// API factice : réponses configurables par chemin, compteur d'appels et
/// barrière optionnelle pour simuler une requête lente.
class _FakeApi extends ApiClient {
  _FakeApi() : super(client: MockClient((_) async => http.Response('{}', 200)));

  final Map<String, dynamic Function()> handlers = {};
  int calls = 0;
  Completer<void>? gate;

  @override
  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? query,
    bool auth = true,
    bool noCache = false,
    Duration? timeout,
  }) async {
    calls++;
    final wait = gate;
    if (wait != null && !wait.isCompleted) await wait.future;
    final handler = handlers[path];
    if (handler == null) throw ApiException('Chemin inconnu : $path');
    return handler();
  }
}

Map<String, dynamic> _productJson(
  int id, {
  String? name,
  int price = 1000,
  bool stockTracking = false,
  int stock = 0,
}) =>
    {
      'id': id,
      'category_id': 1,
      'subcategory': null,
      'name': name ?? 'Produit $id',
      'description': null,
      'price_xof': price,
      'promo_price_xof': null,
      'delivery_delay_text': '3 jours',
      'is_flash_offer': false,
      'flash_discount_pct': null,
      'flash_ends_at': null,
      'is_popular': false,
      'is_active': true,
      'images': <dynamic>[],
      'sizes': <dynamic>[],
      'colors': <dynamic>[],
      'stock_tracking': stockTracking,
      'stock_on_hand': stock,
      'stock_reserved': 0,
      'stock_available': stock,
      'in_stock': stock > 0,
    };

Map<String, dynamic> _categoryJson(int id, String name) => {
      'id': id,
      'name': name,
      'icon': null,
      'is_clothing': false,
      'sort_order': 0,
      'subcategories': <String>[],
    };

Widget _host(ApiClient api, Widget child) => MaterialApp(
      home: Provider<ApiClient>.value(value: api, child: child),
    );

void main() {
  group('ProductsScreen', () {
    testWidgets('la liste se met à jour toute seule sans clignotement',
        (tester) async {
      final api = _FakeApi();
      var products = [_productJson(1, name: 'Produit A')];
      api.handlers['/admin/products'] = () => products;
      api.handlers['/admin/categories'] =
          () => [_categoryJson(1, 'Mode')];

      await tester.pumpWidget(_host(api, const ProductsScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Produit A'), findsOneWidget);

      // Modifié « ailleurs » sur le serveur.
      products = [
        _productJson(1, name: 'Produit A'),
        _productJson(2, name: 'Produit B'),
      ];
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();

      expect(find.text('Produit B'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('aucune requête en double si la précédente est encore en cours',
        (tester) async {
      final api = _FakeApi();
      api.handlers['/admin/products'] = () => [_productJson(1)];
      api.handlers['/admin/categories'] = () => [_categoryJson(1, 'Mode')];

      await tester.pumpWidget(_host(api, const ProductsScreen()));
      await tester.pumpAndSettle();
      final before = api.calls;

      api.gate = Completer<void>();
      await tester.pump(const Duration(seconds: 15));
      await tester.pump(const Duration(seconds: 15));
      await tester.pump(const Duration(seconds: 15));

      // Au plus un rafraîchissement (2 GET) malgré 3 ticks.
      expect(api.calls - before, lessThanOrEqualTo(2));

      api.gate!.complete();
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('pas de rafraîchissement quand un autre écran est par-dessus',
        (tester) async {
      final api = _FakeApi();
      api.handlers['/admin/products'] = () => [_productJson(1)];
      api.handlers['/admin/categories'] = () => [_categoryJson(1, 'Mode')];

      await tester.pumpWidget(_host(api, const ProductsScreen()));
      await tester.pumpAndSettle();
      final before = api.calls;

      Navigator.of(tester.element(find.byType(ProductsScreen)))
          .push(MaterialPageRoute(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 15));
      await tester.pump(const Duration(seconds: 15));

      expect(api.calls, before);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('ProductFormScreen', () {
    Product product({String name = 'Produit A', int price = 1000}) =>
        Product.fromJson(_productJson(1, name: name, price: price));

    testWidgets('les détails non modifiés se synchronisent avec le serveur',
        (tester) async {
      final api = _FakeApi();
      var price = 1000;
      api.handlers['/admin/products'] =
          () => [_productJson(1, name: 'Produit A', price: price)];

      await tester.pumpWidget(_host(
        api,
        ProductFormScreen(
          product: product(),
          categories: [Category.fromJson(_categoryJson(1, 'Mode'))],
        ),
      ));
      await tester.pumpAndSettle();

      price = 2500;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();

      final priceField = tester.widget<TextField>(
        find.ancestor(
          of: find.text('Prix (FCFA) *'),
          matching: find.byType(TextField),
        ),
      );
      expect(priceField.controller!.text, '2500');
    });

    testWidgets('une saisie en cours n’est jamais écrasée', (tester) async {
      final api = _FakeApi();
      var name = 'Produit A';
      api.handlers['/admin/products'] =
          () => [_productJson(1, name: name, price: 1000)];

      await tester.pumpWidget(_host(
        api,
        ProductFormScreen(
          product: product(),
          categories: [Category.fromJson(_categoryJson(1, 'Mode'))],
        ),
      ));
      await tester.pumpAndSettle();

      final nameFinder = find.ancestor(
        of: find.text('Nom du produit *'),
        matching: find.byType(TextField),
      );
      await tester.enterText(nameFinder, 'Ma saisie en cours');
      name = 'Nom changé sur le serveur';
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();

      expect(find.text('Ma saisie en cours'), findsOneWidget);
      expect(find.text('Nom changé sur le serveur'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('ApiClient', () {
    test('noCache ajoute un paramètre horodaté, timeout libère l’attente',
        () async {
      Uri? seen;
      final api = ApiClient(
        client: MockClient((request) async {
          seen = request.url;
          return http.Response(jsonEncode({'ok': true}), 200);
        }),
      );

      final res = await api.get('/admin/products', noCache: true);
      expect(res, {'ok': true});
      expect(seen!.queryParameters.containsKey('_ts'), isTrue);
      expect(seen!.queryParameters['tracking_status'], isNull);

      // Une réponse qui ne vient jamais ne doit pas bloquer indéfiniment.
      final slow = ApiClient(
        client: MockClient((_) => Completer<http.Response>().future),
      );
      await expectLater(
        slow.get('/admin/products', timeout: const Duration(milliseconds: 10)),
        throwsA(isA<TimeoutException>()),
      );
    });
  });
}
