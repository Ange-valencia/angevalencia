import 'package:flutter/material.dart';
import '../core/external_links.dart';

import '../models.dart';
import '../theme.dart';
import 'home_shell.dart';

/// Écran final de confirmation : numéro de commande + boutons retour.
class OrderConfirmationScreen extends StatelessWidget {
  const OrderConfirmationScreen({
    super.key,
    required this.order,
    required this.cityName,
    required this.companyName,
  });

  final Order order;
  final String cityName;
  final String companyName;

  Future<void> _shareOnWhatsApp(BuildContext context) async {
    final text = Uri.encodeComponent(
      'Bonjour AngeValencia, je viens de passer la commande ${order.code} '
      '(${formatXof(order.totalProductXof)}). Merci de confirmer la réception.',
    );
    final uri = Uri.parse('https://wa.me/?text=$text');
    await openExternal(uri.toString());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.beige,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              Container(
                width: 96,
                height: 96,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppColors.success,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check_rounded,
                  size: 56,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Commande enregistrée',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                alignment: Alignment.center,
                margin: const EdgeInsets.symmetric(horizontal: 32),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.beigeLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.beigeDark),
                ),
                child: Text(
                  'Numéro de commande : ${order.code}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppColors.orangeDark,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Votre paiement des produits est en cours de vérification. Une '
                'fois confirmé, Angevalencia préparera votre colis et le remettra '
                'à $companyName pour retrait dans son agence à $cityName. Les '
                'frais de transport seront réglés directement à la compagnie.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => _shareOnWhatsApp(context),
                icon: const Icon(Icons.chat_outlined, size: 18),
                label: const Text('Partager sur WhatsApp'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  homeTabIndex.value = 1; // onglet "Mes commandes"
                  Navigator.of(context).popUntil((route) => route.isFirst);
                },
                child: const Text('Voir mes commandes'),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () {
                  homeTabIndex.value = 0; // onglet Accueil
                  Navigator.of(context).popUntil((route) => route.isFirst);
                },
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: const Text('Retour à l\'accueil'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
