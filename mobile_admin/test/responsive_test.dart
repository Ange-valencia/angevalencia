import 'package:angevalencia_admin/core/responsive.dart';
import 'package:angevalencia_admin/models.dart';
import 'package:angevalencia_admin/screens/product_form_screen.dart';
import 'package:angevalencia_admin/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('colonnes de tuiles selon la largeur', () {
    expect(AppResponsive.tileColumns(375), 2);
    expect(AppResponsive.tileColumns(820), 3);
    expect(AppResponsive.tileColumns(1440), 5);
    expect(AppResponsive.productColumns(375), 2);
    expect(AppResponsive.productColumns(1280), 5);
  });

  test('images produit : résolution, miniature et forme canonique', () {
    final p = Product.fromJson({
      'id': 3,
      'name': 'Test',
      'price_xof': 1000,
      'images': [
        {
          'url': 'http://ancien-hote:8000/api/media/12',
          'thumbnail_url': '/api/media/12?variant=thumb',
        },
        {'url': '/api/media/13'},
      ],
    });
    expect(p.images, [
      'https://2-29-14-242.sslip.io/api/media/12',
      'https://2-29-14-242.sslip.io/api/media/13',
    ]);
    expect(p.thumbImages[0],
        'https://2-29-14-242.sslip.io/api/media/12?variant=thumb');
    // À l'enregistrement, la forme stockée est la relative canonique.
    expect(p.toJson()['images'], ['/api/media/12', '/api/media/13']);
  });

  testWidgets('formulaire produit : aucune image existante tronquée',
      (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final product = Product(
      id: 3,
      categoryId: 1,
      name: 'Produit aux sept images',
      priceXof: 1000,
      images: List.generate(7, (i) => '/api/media/${20 + i}'),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAngeValenciaTheme(),
        home: ProductFormScreen(
          product: product,
          categories: [Category(id: 1, name: 'Mode')],
        ),
      ),
    );
    await tester.pump();
    // Les 7 emplacements sont présents (aucune troncature à 5).
    expect(find.text('Image 1'), findsOneWidget);
    expect(find.text('Image 7'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
