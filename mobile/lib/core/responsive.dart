import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Adaptation téléphone / tablette / ordinateur.
///
/// Seuils :
/// - compact  < 700 px  : téléphone (comportement historique inchangé)
/// - medium   700–1023  : tablette (grilles plus denses)
/// - expanded ≥ 1024    : ordinateur / grande tablette (navigation latérale,
///   grilles larges, contenus centrés à largeur bornée)
class AppResponsive {
  static const double mediumBreakpoint = 700;
  static const double expandedBreakpoint = 1024;

  static double widthOf(BuildContext context) =>
      MediaQuery.sizeOf(context).width;

  static bool isExpanded(BuildContext context) =>
      widthOf(context) >= expandedBreakpoint;

  static bool isMedium(BuildContext context) {
    final w = widthOf(context);
    return w >= mediumBreakpoint && w < expandedBreakpoint;
  }

  /// Colonnes de la grille produits selon la largeur disponible.
  static int productColumns(double availableWidth) {
    if (availableWidth < 620) return 2;
    if (availableWidth < 900) return 3;
    if (availableWidth < 1240) return 4;
    return 5;
  }

  /// Rapport largeur/hauteur des cartes produits selon la densité de grille.
  static double productCardAspectRatio(double availableWidth) {
    if (availableWidth < 620) return 0.58;
    if (availableWidth < 900) return 0.65;
    if (availableWidth < 1240) return 0.72;
    return 0.78;
  }

  /// Colonnes d'une grille de tuiles (dashboard / KPI).
  static int tileColumns(double availableWidth) {
    if (availableWidth < 620) return 2;
    if (availableWidth < 1000) return 3;
    if (availableWidth < 1400) return 4;
    return 5;
  }
}

/// Centre horizontalement son enfant et borne sa largeur (lisibilité sur
/// grand écran : évite les lignes de texte et formulaires étirés sur toute
/// la fenêtre).
///
/// [expandHeight] (défaut true) fait occuper toute la hauteur disponible —
/// pour les corps d'écran défilants. Pour une barre inférieure, passer
/// `expandHeight: false` afin de ne pas absorber toute la hauteur.
class CenteredWidth extends StatelessWidget {
  const CenteredWidth({
    super.key,
    required this.maxWidth,
    required this.child,
    this.expandHeight = true,
  });

  final double maxWidth;
  final Widget child;
  final bool expandHeight;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            constraints.maxWidth.isFinite
                ? math.min(constraints.maxWidth, maxWidth)
                : maxWidth;
        return Align(
          alignment: Alignment.topCenter,
          heightFactor: expandHeight ? null : 1.0,
          child: SizedBox(
            width: width,
            height:
                expandHeight && constraints.hasBoundedHeight
                    ? constraints.maxHeight
                    : null,
            child: child,
          ),
        );
      },
    );
  }
}
