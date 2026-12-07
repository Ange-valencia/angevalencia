import 'package:angevalencia/core/api_client.dart';
import 'package:angevalencia/core/responsive.dart';
import 'package:angevalencia/models.dart';
import 'package:angevalencia/providers/cart_provider.dart';
import 'package:angevalencia/screens/product_detail_screen.dart';
import 'package:angevalencia/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeApiClient extends ApiClient {
  @override
  Future<dynamic> get(String path,
      {Map<String, dynamic>? query, bool auth = true}) async {
    if (path.contains('/reviews/my/')) return {'eligible': false};
    return [];
  }
}

Product _product() => Product(
      id: 1,
      name: 'Robe Test Responsive',
      priceXof: 5000,
      images: const ['https://2-29-14-242.sslip.io/api/media/7'],
    );

Future<void> _pumpDetail(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: _FakeApiClient()),
        ChangeNotifierProvider<CartProvider>(create: (_) => CartProvider()),
      ],
      child: MaterialApp(
        theme: buildAngeValenciaTheme(),
        home: ProductDetailScreen(product: _product()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  test('colonnes de grille selon la largeur', () {
    expect(AppResponsive.productColumns(375), 2);
    expect(AppResponsive.productColumns(768), 3);
    expect(AppResponsive.productColumns(1280), 5);
    expect(AppResponsive.tileColumns(375), 2);
    expect(AppResponsive.tileColumns(1440), 5);
  });

  test('parsing images : relative, ancienne absolue et miniature', () {
    final p = Product.fromJson({
      'id': 1,
      'name': 'Test',
      'price_xof': 1000,
      'images': [
        {'url': '/api/media/7', 'thumbnail_url': '/api/media/7?variant=thumb'},
        {'url': 'http://ancien-hote:8000/api/media/9'},
        'https://example.com/externe.jpg',
      ],
    });
    expect(p.images[0], 'https://2-29-14-242.sslip.io/api/media/7');
    expect(p.thumbImages[0],
        'https://2-29-14-242.sslip.io/api/media/7?variant=thumb');
    expect(p.images[1], 'https://2-29-14-242.sslip.io/api/media/9');
    expect(p.images[2], 'https://example.com/externe.jpg');
  });

  testWidgets('CenteredWidth borne la largeur sur grand écran',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CenteredWidth(
            maxWidth: 600,
            child: Container(key: const ValueKey('cw-child'), height: 10),
          ),
        ),
      ),
    );
    final size = tester.getSize(find.byKey(const ValueKey('cw-child')));
    expect(size.width, lessThanOrEqualTo(600));
  });

  testWidgets('fiche produit : mobile empilée, bureau deux colonnes',
      (tester) async {
    await _pumpDetail(tester, const Size(400, 900));
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pump();
    final mobileName = tester.getTopLeft(find.text('Robe Test Responsive'));
    expect(mobileName.dx, lessThan(100),
        reason: 'en mobile, le nom est sous la galerie pleine largeur');

    await _pumpDetail(tester, const Size(1400, 1000));
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pump();
    final desktopName = tester.getTopLeft(find.text('Robe Test Responsive'));
    expect(desktopName.dx, greaterThan(500),
        reason: 'en bureau, le nom est dans la colonne de droite');
    expect(find.text('Ajouter au panier'), findsOneWidget);
  });
}
