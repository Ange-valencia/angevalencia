import 'package:flutter/foundation.dart';

import '../models.dart';

class CartLine {
  final Product product;
  final int quantity;
  final String? sizeLabel;
  final String? colorLabel;

  CartLine({required this.product, required this.quantity, this.sizeLabel, this.colorLabel});

  int get lineTotalXof => product.priceEligible * quantity;
  bool get sameProduct => product.id == product.id;
}

class CartProvider extends ChangeNotifier {
  final List<CartLine> _lines = [];

  List<CartLine> get lines => List.unmodifiable(_lines);
  bool get isEmpty => _lines.isEmpty;

  int get totalXof => _lines.fold(0, (sum, l) => sum + l.lineTotalXof);
  int get count => _lines.fold(0, (sum, l) => sum + l.quantity);

  void add(Product product, {int quantity = 1, String? sizeLabel, String? colorLabel}) {
    final existing = _lines.indexWhere((l) =>
        l.product.id == product.id &&
        l.sizeLabel == sizeLabel &&
        l.colorLabel == colorLabel);
    if (existing >= 0) {
      _lines[existing] = CartLine(
        product: product,
        quantity: _lines[existing].quantity + quantity,
        sizeLabel: sizeLabel,
        colorLabel: colorLabel,
      );
    } else {
      _lines.add(
          CartLine(product: product, quantity: quantity, sizeLabel: sizeLabel, colorLabel: colorLabel));
    }
    notifyListeners();
  }

  /// Ajoute une ligne distincte par couleur choisie avec une quantité > 0.
  void addMultiple(Product product, Map<String, int> colorQty,
      {String? sizeLabel}) {
    colorQty.forEach((color, qty) {
      if (qty > 0) {
        add(product, quantity: qty, sizeLabel: sizeLabel, colorLabel: color);
      }
    });
  }

  void remove(CartLine line) {
    _lines.remove(line);
    notifyListeners();
  }

  void setQuantity(CartLine line, int quantity) {
    if (quantity <= 0) {
      remove(line);
      return;
    }
    final index = _lines.indexOf(line);
    _lines[index] = CartLine(
        product: line.product, quantity: quantity, sizeLabel: line.sizeLabel, colorLabel: line.colorLabel);
    notifyListeners();
  }

  void clear() {
    _lines.clear();
    notifyListeners();
  }
}