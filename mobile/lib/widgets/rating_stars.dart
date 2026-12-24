import 'package:flutter/material.dart';

import '../theme.dart';

/// Étoiles réutilisables (notation 1 à 5, demi-étoile pour les moyennes).
class RatingStars extends StatelessWidget {
  const RatingStars({
    super.key,
    required this.rating,
    this.size = 18,
    this.onTap,
    this.tappable = false,
  });

  final double rating;
  final double size;
  final ValueChanged<int>? onTap;
  final bool tappable;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) {
        final filled = rating >= i + 1;
        final half = !filled && rating > i && rating < i + 1;
        final star = GestureDetector(
          onTap: tappable && onTap != null ? () => onTap!(i + 1) : null,
          child: Icon(
            half
                ? Icons.star_half
                : filled
                ? Icons.star
                : Icons.star_border,
            size: size,
            color: filled || half ? AppColors.orangeDark : AppColors.textMuted,
          ),
        );
        return Padding(padding: const EdgeInsets.only(right: 2), child: star);
      }),
    );
  }
}

/// Libellés officiels des notes, affichés dans le formulaire et les avis.
const ratingLabels = <int, String>{
  1: 'Très déçu',
  2: 'Déçu',
  3: 'Correct',
  4: 'Très bien',
  5: 'Excellent',
};

String ratingLabel(int rating) => ratingLabels[rating] ?? '';

/// Mention discrète « Achat vérifié », sans aucune donnée personnelle.
class VerifiedPurchaseBadge extends StatelessWidget {
  const VerifiedPurchaseBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.verified_outlined, size: 12, color: AppColors.success),
          SizedBox(width: 4),
          Text(
            'Achat vérifié',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.success,
            ),
          ),
        ],
      ),
    );
  }
}
