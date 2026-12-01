import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';

/// Reçu de transport du colis.
///
/// Affiche uniquement la compagnie partenaire choisie et le code de
/// récupération communiqué par cette compagnie. AngeValencia ne génère jamais
/// ce code : le gérant de la gare le vérifie dans le système de sa compagnie.
class TransportReceipt extends StatelessWidget {
  const TransportReceipt({super.key, required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final company = order.company;
    final pickupCode = (order.pickupCode ?? '').trim();
    if (company == null || pickupCode.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.beigeLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.orange, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.confirmation_number_outlined,
                  color: AppColors.orangeDark),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Reçu de transport',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
              ),
              Text(
                order.code,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Compagnie de transport',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 2),
          Text(
            company.name,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: AppColors.textPrimary,
            ),
          ),
          if (order.city != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.place_outlined,
                    size: 16, color: AppColors.textMuted),
                const SizedBox(width: 4),
                Text(
                  'Gare de ${order.city!.name}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.orange,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Code de récupération',
                  style: TextStyle(color: Colors.white, fontSize: 12),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  pickupCode,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Présentez ce reçu ou communiquez ce code au guichet de la '
            'compagnie. Le gérant vérifie le code dans le système de sa '
            'compagnie, puis vous remet le colis.',
            style: TextStyle(fontSize: 12.5, height: 1.35),
          ),
          const SizedBox(height: 8),
          const Text(
            'Code généré par la compagnie. AngeValencia ne le crée pas et ne '
            'le modifie pas.',
            style: TextStyle(
              fontSize: 11,
              fontStyle: FontStyle.italic,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
