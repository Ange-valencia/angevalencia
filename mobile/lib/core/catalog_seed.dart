import 'dart:math';

/// Graine aléatoire de session pour mélanger l'ordre du catalogue général.
///
/// L'ordre des produits (catégories, recherche) change à chaque ouverture de
/// l'application : la graine est régénérée quand l'app revient au premier plan
/// ([CatalogSeed.rotate]) et au lancement. Pendant une session donnée la graine
/// reste stable, donc les pages successives (défilement en continu) conservent
/// un ordre cohérent.
class CatalogSeed {
  CatalogSeed._();

  static int _value = _fresh();

  static int _fresh() => (Random().nextInt(1 << 31) & 0x7fffffff) | 1;

  /// Graine actuelle de la session, partagée par tous les écrans du catalogue.
  static int get value => _value;

  /// Remplace la graine par une nouvelle valeur aléatoire.
  ///
  /// À appeler à chaque retour au premier plan / ouverture de l'application :
  /// le prochain chargement du catalogue général affichera un nouvel ordre.
  static void rotate() => _value = _fresh();
}