import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../theme.dart';

class PaymentInstructions extends StatelessWidget {
  const PaymentInstructions({
    super.key,
    required this.config,
    required this.method,
    required this.amountXof,
  });

  final PaymentConfig? config;
  final String method;
  final int amountXof;

  bool get _isOrange => method == 'orange_money';
  String get _ussdNumber => _isOrange ? '#144#' : '*878#';
  String get _dialUri => _isOrange ? 'tel:%23144%23' : 'tel:*878%23';

  Future<void> _copyNumber(BuildContext context) async {
    final number = config?.numberFor(method);
    if (number == null) return;
    await Clipboard.setData(ClipboardData(text: number));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Numéro $number copié')));
    }
  }

  Future<void> _openUssd() async {
    try {
      await launchUrl(Uri.parse(_dialUri),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      // si l'appel USSD échoue, l'utilisateur suit les étapes manuellement
    }
  }

  @override
  Widget build(BuildContext context) {
    final number = config?.numberFor(method);

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.orange.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.orange.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Envoie ${formatXof(amountXof)} par ${config?.labelFor(method) ?? method}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
            const SizedBox(height: 6),
            if (number != null)
              SelectableText(
                number,
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    color: AppColors.orangeDark),
              ),
            if (number == null)
              const Text('Numéro de réception à venir.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _copyNumber(context),
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copier le numéro'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _openUssd,
                    icon: const Icon(Icons.phone, size: 16),
                    label: Text('Composer $_ussdNumber'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ..._stepsWidgets(),
            if (config?.instructions != null && config!.instructions!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(config!.instructions!,
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _stepsWidgets() {
    final steps = _isOrange
        ? [
            'Compose $_ussdNumber (ou ouvre l\'app Orange Money / Max It)',
            'Choisis « Envoyer de l\'argent »',
            'Saisis le numéro indiqué puis le montant ${formatXof(amountXof)}',
            'Valide avec ton code secret',
            'Le SMS de confirmation reçu contient ton code de transaction (ex : 2024…)',
          ]
        : [
            'Compose $_ussdNumber (ou ouvre l\'app Wave)',
            'Choisis « Envoyer »',
            'Saisis le numéro indiqué puis le montant ${formatXof(amountXof)}',
            'Confirme avec ton code PIN',
            'Le code affiché après la confirmation = ton code de transaction',
          ];
    return [
      for (var i = 0; i < steps.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${i + 1}. ',
                  style: const TextStyle(fontSize: 12,
                      fontWeight: FontWeight.w700, color: AppColors.orangeDark)),
              Expanded(
                child: Text(steps[i],
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
              ),
            ],
          ),
        ),
    ];
  }
}