import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models.dart';
import '../providers/cart_provider.dart';
import '../providers/auth_provider.dart';
import '../theme.dart';
import '../widgets/payment_instructions.dart';
import 'order_confirmation_screen.dart';

/// Parcours de commande en 3 étapes :
///  0. Ville de livraison + compagnie (auto-sélection si une seule dessert la ville)
///  1. Récapitulatif (produits, quantités, prix, ville, compagnie)
///  2. Paiement du produit uniquement (Orange Money / Wave)
/// La confirmation bascule ensuite vers OrderConfirmationScreen.
class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  List<City>? _cities;
  List<TransportCompany>? _companies;
  PaymentConfig? _payConfig;
  City? _city;
  TransportCompany? _company;
  String _method = 'orange_money';
  final _txCtrl = TextEditingController();
  final _txFocus = FocusNode();
  bool _submitting = false;
  bool _loadingCompanies = false;
  String? _error;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    _loadCities();
    _loadPayConfig();
  }

  @override
  void dispose() {
    _txCtrl.dispose();
    _txFocus.dispose();
    super.dispose();
  }

  Future<void> _loadPayConfig() async {
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/payments/config');
      if (mounted) setState(() => _payConfig = PaymentConfig.fromJson(json));
    } catch (_) {
      // La config ne bloque pas la commande en cas d'échec réseau.
    }
  }

  Future<void> _loadCities() async {
    try {
      final api = context.read<ApiClient>();
      final json = await api.get(
        '/transport/cities',
        query: {'served': 'true'},
      );
      final cities = (json as List).map((c) => City.fromJson(c)).toList();
      if (!mounted) return;
      setState(() {
        _cities = cities;
        _city = _preferredCity(cities);
      });
      if (_city != null) await _loadCompanies();
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  City? _preferredCity(List<City> cities) {
    if (cities.isEmpty) return null;
    final preferred =
        cities
            .where((c) => c.id == context.read<AuthProvider>().user?.cityId)
            .toList();
    return preferred.isEmpty ? null : preferred.first;
  }

  Future<void> _loadCompanies() async {
    setState(() {
      _loadingCompanies = true;
      _companies = null;
      _company = null;
    });
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/transport/cities/${_city!.id}/companies');
      final companies =
          ((json['companies'] ?? []) as List)
              .map((c) => TransportCompany.fromJson(c))
              .toList();
      if (!mounted) return;
      setState(() {
        _companies = companies;
        // Auto-sélection si une seule compagnie dessert la ville.
        _company = companies.length == 1 ? companies.first : null;
        _loadingCompanies = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingCompanies = false;
        _error = '$e';
      });
    }
  }

  /// Affichage d'une erreur : texte en bas d'écran + SnackBar bien visible.
  void _showError(String message) {
    setState(() => _error = message);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _friendlyError(Object e) {
    if (e is TimeoutException) {
      return 'La connexion a expiré. '
          'Vérifiez votre réseau puis réessayez.';
    }
    final s = '$e';
    return s.startsWith('Exception: ') ? s.substring('Exception: '.length) : s;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final cart = context.read<CartProvider>();

    if (cart.lines.isEmpty) {
      _showError('Votre panier est vide.');
      return;
    }
    if (_city == null || _company == null) {
      _showError('Choisissez votre ville et la compagnie de transport');
      return;
    }
    final txCode = _txCtrl.text.trim();
    if (txCode.isEmpty) {
      _txFocus.requestFocus();
      _showError(
        'Saisissez le code de la transaction reçu '
        'après votre paiement',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final api = context.read<ApiClient>();
      final json = await api
          .post(
            '/orders',
            body: {
              'items':
                  cart.lines
                      .map(
                        (l) => {
                          'product_id': l.product.id,
                          'quantity': l.quantity,
                          'size_label': l.sizeLabel,
                          'color_label': l.colorLabel,
                        },
                      )
                      .toList(),
              'city_id': _city!.id,
              'company_id': _company!.id,
              'payment_method': _method,
              'operator_transaction_id': txCode,
            },
          )
          .timeout(const Duration(seconds: 40));
      final order = Order.fromJson(json);
      cart.clear();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder:
              (_) => OrderConfirmationScreen(
                order: order,
                cityName: _city!.name,
                companyName: _company!.name,
              ),
        ),
        (route) => route.isFirst,
      );
    } catch (e) {
      if (!mounted) return;
      final message = _friendlyError(e);
      setState(() => _error = message);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(message), backgroundColor: AppColors.error),
        );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _goBack() {
    if (_step == 0) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _step--;
      _error = null;
    });
  }

  void _nextStep() {
    if (_step == 0 && (_city == null || _company == null)) {
      setState(
        () => _error = 'Choisissez votre ville et la compagnie de transport',
      );
      return;
    }
    setState(() {
      _error = null;
      _step++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.read<CartProvider>();

    return Scaffold(
      backgroundColor: AppColors.beige,
      appBar: AppBar(
        title: Text(_step == 2 ? 'Paiement' : 'Passer la commande'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: _goBack,
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _StepIndicator(current: _step),
            const SizedBox(height: 16),
            if (_step == 0) ..._stepLivraison(),
            if (_step == 1) ..._stepRecap(cart),
            if (_step == 2) ..._stepPaiement(cart),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!, style: const TextStyle(color: AppColors.error)),
            ],
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_step == 2)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Total du produit',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      formatXof(cart.totalXof),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: AppColors.orangeDark,
                      ),
                    ),
                  ],
                ),
              if (_step == 2) const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  onPressed:
                      _submitting
                          ? null
                          : () => _step == 2 ? _submit() : _nextStep(),
                  child:
                      _submitting
                          ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                          : Text(
                            _step == 0
                                ? 'Continuer'
                                : _step == 1
                                ? 'Continuer vers le paiement'
                                : 'Payer ${formatXof(cart.totalXof)}',
                          ),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Orange Money / Wave pour les produits · Transport réglé '
                'directement à UTB, CTE ou SBTA au retrait',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _stepLivraison() {
    return [
      _card('Ville de livraison', [
        _Dropdown<City>(
          value: _city,
          items: _cities,
          label: (c) => c.name,
          hint: 'Choisir une ville',
          onChanged: (c) {
            setState(() {
              _city = c;
              _company = null;
              _companies = null;
            });
            if (c != null) _loadCompanies();
          },
        ),
        if (_cities != null && _cities!.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Aucune ville desservie pour le moment.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
      ]),
      const SizedBox(height: 14),
      if (_city != null && _loadingCompanies)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      if (_city != null && _companies != null) ...[
        if (_companies!.isEmpty)
          _card('Compagnie de transport', [
            const Text(
              'Aucune compagnie ne dessert cette ville pour le moment.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ])
        else if (_companies!.length == 1)
          _card('Compagnie de transport', [
            Row(
              children: [
                const Icon(
                  Icons.local_shipping_outlined,
                  color: AppColors.success,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _companies!.first.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Seule compagnie desservant cette ville — sélectionnée automatiquement.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ])
        else
          _card('Compagnie de transport', [
            _Dropdown<TransportCompany>(
              value: _company,
              items: _companies,
              label: (c) => c.name,
              hint: 'Choisir une compagnie',
              onChanged: (c) => setState(() => _company = c),
            ),
            const SizedBox(height: 8),
            const Text(
              'Le produit est déjà disponible en Côte d\'Ivoire. Angevalencia '
              'remettra votre colis à la compagnie choisie; vous le récupérerez '
              'à son agence de destination et réglerez les frais directement '
              'auprès de la compagnie.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ]),
        const SizedBox(height: 14),
        const _ReminderBox(),
      ],
    ];
  }

  List<Widget> _stepRecap(CartProvider cart) {
    return [
      _card('Récapitulatif de la commande', [
        for (final line in cart.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${line.quantity}× ${line.product.name}'
                    '${line.sizeLabel != null ? ' (${line.sizeLabel})' : ''}'
                    '${line.colorLabel != null ? ' — ${line.colorLabel}' : ''}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Text(
                  formatXof(line.lineTotalXof),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        const Divider(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Total produits',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              formatXof(cart.totalXof),
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                color: AppColors.orangeDark,
              ),
            ),
          ],
        ),
      ]),
      const SizedBox(height: 14),
      _card('Livraison', [
        _RecapRow(
          icon: Icons.location_on_outlined,
          label: 'Ville',
          value: _city?.name ?? '-',
        ),
        const SizedBox(height: 8),
        _RecapRow(
          icon: Icons.local_shipping_outlined,
          label: 'Compagnie',
          value: _company?.name ?? '-',
        ),
      ]),
      const SizedBox(height: 14),
      const _ReminderBox(),
    ];
  }

  List<Widget> _stepPaiement(CartProvider cart) {
    return [
      _card('Paiement du produit', [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'orange_money', label: Text('Orange Money')),
            ButtonSegment(value: 'wave', label: Text('Wave')),
          ],
          selected: {_method},
          onSelectionChanged: (s) => setState(() => _method = s.first),
        ),
        PaymentInstructions(
          config: _payConfig,
          method: _method,
          amountXof: cart.totalXof,
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _txCtrl,
          focusNode: _txFocus,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            labelText: 'Code de la transaction reçu',
            hintText: 'Ex : 2024812345',
            helperText:
                'Envoie le montant exact au numéro indiqué puis saisis ici le code SMS de paiement.',
          ),
        ),
      ]),
      const SizedBox(height: 14),
      const _ReminderBox(),
    ];
  }

  Widget _card(String title, List<Widget> children) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.beigeLight,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.beigeDark),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        ...children,
      ],
    ),
  );
}

/// Rappel systématique : le client ne paie que le produit maintenant.
class _ReminderBox extends StatelessWidget {
  const _ReminderBox();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.orange.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.orange.withValues(alpha: 0.35)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: AppColors.orangeDark, size: 20),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Votre produit est disponible en Côte d\'Ivoire. Vous payez '
              'uniquement le prix du produit maintenant. Les frais de transport '
              'seront réglés directement auprès de la compagnie choisie lors du '
              'retrait de votre colis à son agence de destination.',
              style: TextStyle(fontSize: 13, color: AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecapRow extends StatelessWidget {
  const _RecapRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.orangeDark),
        const SizedBox(width: 8),
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.current});

  final int current;

  static const _labels = ['Livraison', 'Récapitulatif', 'Paiement'];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: List.generate(_labels.length, (i) {
        final active = i <= current;
        return Expanded(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 13,
                      backgroundColor:
                          active ? AppColors.orange : AppColors.beigeDark,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _labels[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                        color:
                            active
                                ? AppColors.textPrimary
                                : AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (i < _labels.length - 1)
                Container(
                  height: 2,
                  width: 12,
                  margin: const EdgeInsets.only(bottom: 16),
                  color: i < current ? AppColors.orange : AppColors.beigeDark,
                ),
            ],
          ),
        );
      }),
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.value,
    required this.items,
    required this.label,
    required this.onChanged,
    required this.hint,
  });

  final T? value;
  final List<T>? items;
  final String Function(T) label;
  final ValueChanged<T?> onChanged;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<T>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: hint),
      items:
          (items ?? [])
              .map(
                (item) =>
                    DropdownMenuItem(value: item, child: Text(label(item))),
              )
              .toList(),
      onChanged: onChanged,
    );
  }
}
