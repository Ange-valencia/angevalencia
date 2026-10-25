import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia/core/catalog_seed.dart';

void main() {
  test('La graine est non nulle et stable tant qu\'elle n\'est pas tournée', () {
    final first = CatalogSeed.value;
    expect(first, greaterThan(0));
    // Sans rotation, la session garde le même ordre (défilement cohérent).
    expect(CatalogSeed.value, first);
  });

  test('rotate() génère une nouvelle graine (réouverture de l\'app)', () {
    final old = CatalogSeed.value;
    CatalogSeed.rotate();
    final fresh = CatalogSeed.value;
    expect(fresh, isNot(old));
    expect(fresh, greaterThan(0));
  });
}