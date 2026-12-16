import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';

/// Progression visuelle du suivi client (6 étapes, responsive petit écran).
class OrderTrackingProgress extends StatelessWidget {
  const OrderTrackingProgress({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    if (status == 'annulee' || status == 'retour_entrepot') {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.beigeLight,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.beigeDark),
        ),
        child: Row(
          children: [
            const Icon(Icons.info_outline, color: AppColors.orangeDark),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                trackingLabel(status),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final currentIndex = trackingSteps.indexOf(status);
    return Column(
      children: List.generate(trackingSteps.length, (index) {
        final step = trackingSteps[index];
        final done = currentIndex >= 0 && index < currentIndex;
        final current = index == currentIndex;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                _StepDot(index: index, done: done, current: current),
                if (index < trackingSteps.length - 1)
                  Container(
                    width: 3,
                    height: 28,
                    color: done ? AppColors.orange : AppColors.beigeDark,
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 3, bottom: 18),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      trackingStepLabels[step] ?? step,
                      style: TextStyle(
                        fontWeight:
                            done || current ? FontWeight.w800 : FontWeight.w500,
                        color:
                            done || current
                                ? AppColors.textPrimary
                                : AppColors.textMuted,
                      ),
                    ),
                    if (current)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.orange,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'En cours',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      }),
    );
  }
}

class _StepDot extends StatelessWidget {
  const _StepDot({
    required this.index,
    required this.done,
    required this.current,
  });

  final int index;
  final bool done;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final active = done || current;
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: active ? AppColors.orange : AppColors.beigeDark,
        shape: BoxShape.circle,
        border:
            current ? Border.all(color: AppColors.orangeDark, width: 3) : null,
      ),
      alignment: Alignment.center,
      child:
          done
              ? const Icon(Icons.check, color: Colors.white, size: 18)
              : Text(
                '${index + 1}',
                style: TextStyle(
                  color: active ? Colors.white : AppColors.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
    );
  }
}

/// Bandeau final, sans date/heure ni coordonnées de livreur.
class TrackingArrivalBanner extends StatelessWidget {
  const TrackingArrivalBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.orange,
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.check_circle, color: Colors.white, size: 26),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Votre colis est disponible à l’agence !',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Présentez votre reçu à la compagnie choisie. Les frais de '
                  'transport se règlent directement à son agence au retrait.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
