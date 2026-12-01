import 'package:flutter_test/flutter_test.dart';
import 'package:angevalencia/models.dart';
import 'package:angevalencia/providers/cart_provider.dart';

void main() {
  test('Product.fromJson parse les couleurs (miroir des tailles)', () {
    final p = Product.fromJson({
      'id': 1,
      'category_id': 3,
      'name': 'Robe',
      'price_xof': 8000,
      'delivery_delay_text': '3 jours',
      'is_flash_offer': false,
      'is_popular': false,
      'is_active': true,
      'sizes': [
        {'id': 11, 'size_label': 'M'},
        {'id': 12, 'size_label': 'L'},
      ],
      'colors': [
        {'id': 21, 'color_label': 'Noir'},
        {'id': 22, 'color_label': 'Rouge'},
      ],
    });
    expect(p.sizes.map((s) => s.label), ['M', 'L']);
    expect(p.colors.map((c) => c.label), ['Noir', 'Rouge']);
    expect(p.colors.first.id, 21);
  });

  test('Product sans couleurs → liste vide', () {
    final p = Product.fromJson({
      'id': 2,
      'name': 'Sans couleur',
      'price_xof': 1000,
      'delivery_delay_text': '3 jours',
      'is_flash_offer': false,
      'is_popular': false,
      'is_active': true,
    });
    expect(p.colors, isEmpty);
    expect(p.sizes, isEmpty);
  });

  test('OrderItem.fromJson lit color_label', () {
    final it = OrderItem.fromJson({
      'id': 5,
      'product_id': 1,
      'product_name': 'Robe',
      'size_label': 'M',
      'color_label': 'Noir',
      'unit_price_xof': 8000,
      'quantity': 1,
      'line_total_xof': 8000,
    });
    expect(it.sizeLabel, 'M');
    expect(it.colorLabel, 'Noir');
  });

  Product make(int id, {List<String> colors = const [], List<String> sizes = const []}) {
    return Product(
      id: id,
      name: 'Produit $id',
      priceXof: 5000,
      sizes: sizes.map((s) => ProductSize(id: 0, label: s)).toList(),
      colors: colors.map((c) => ProductColor(id: 0, label: c)).toList(),
    );
  }

  test('panier : même produit + même couleur → quantités cumulées', () {
    final cart = CartProvider();
    final p = make(1, colors: ['Noir', 'Rouge'], sizes: ['M']);
    cart.add(p, quantity: 1, sizeLabel: 'M', colorLabel: 'Noir');
    cart.add(p, quantity: 2, sizeLabel: 'M', colorLabel: 'Noir');
    expect(cart.count, 3);
    expect(cart.lines.length, 1);
    expect(cart.lines.first.colorLabel, 'Noir');
    expect(cart.lines.first.sizeLabel, 'M');
  });

  test('panier : même produit en couleurs différentes → lignes distinctes', () {
    final cart = CartProvider();
    final p = make(1, colors: ['Noir', 'Rouge']);
    cart.add(p, quantity: 1, sizeLabel: null, colorLabel: 'Noir');
    cart.add(p, quantity: 1, sizeLabel: null, colorLabel: 'Rouge');
    expect(cart.lines.length, 2);
    expect(cart.count, 2);
  });

  test('panier : sans couleur (produit sans variantes) → toujours cumulé', () {
    final cart = CartProvider();
    final p = make(2);
    cart.add(p, quantity: 1);
    cart.add(p, quantity: 2);
    expect(cart.lines.length, 1);
    expect(cart.count, 3);
  });

  test('setQuantity préserve taille et couleur', () {
    final cart = CartProvider();
    final p = make(1, colors: ['Noir'], sizes: ['M']);
    cart.add(p, quantity: 1, sizeLabel: 'M', colorLabel: 'Noir');
    cart.setQuantity(cart.lines.first, 4);
    expect(cart.lines.first.quantity, 4);
    expect(cart.lines.first.sizeLabel, 'M');
    expect(cart.lines.first.colorLabel, 'Noir');
  });

  test('payload de commande : color_label transmis (même clé que size_label)', () {
    final cart = CartProvider();
    final p = make(1, colors: ['Noir'], sizes: ['M']);
    cart.add(p, quantity: 2, sizeLabel: 'M', colorLabel: 'Noir');
    final payload = cart.lines.map((l) => {
          'product_id': l.product.id,
          'quantity': l.quantity,
          'size_label': l.sizeLabel,
          'color_label': l.colorLabel,
        }).toList();
    expect(payload, [
      {'product_id': 1, 'quantity': 2, 'size_label': 'M', 'color_label': 'Noir'},
    ]);
  });
}