import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/order_filters.dart';
import '../models.dart';
import '../providers/chat_provider.dart';
import '../theme.dart';
import 'product_detail_screen.dart';
import 'support_chat_screen.dart';
import '../widgets/order_tracking_progress.dart';
import '../widgets/payment_instructions.dart';
import '../widgets/transport_receipt.dart';

class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({super.key, required this.orderId});

  final int orderId;

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen>
    with WidgetsBindingObserver {
  Order? _order;
  String? _error;
  bool _loading = true;
  bool _fetching = false;
  Timer? _timer;
  PaymentConfig? _paymentConfig;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      _load(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    if (_fetching) return;
    _fetching = true;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/orders/${widget.orderId}');
      final order = Order.fromJson(json);
      if (isPendingPayment(order)) {
        try {
          _paymentConfig = PaymentConfig.fromJson(
            await api.get('/payments/config') as Map<String, dynamic>,
          );
        } catch (_) {
          // Les instructions restent affichées telles quelles si la config
          // n'est pas encore disponible.
        }
      }
      if (!mounted) return;
      setState(() {
        _order = order;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_order == null) _error = '$e';
      });
    } finally {
      _fetching = false;
    }
  }

  Future<void> _askAboutOrder() async {
    try {
      final created = await context.read<ChatProvider>().createConversation(
        orderId: widget.orderId,
      );
      if (!mounted || created == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SupportChatScreen(conversationId: created.id),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  /// Reprendre une commande déjà créée : on réaffiche les instructions de
  /// paiement existantes, sans recréer de commande ni simuler une confirmation.
  Future<void> _resumePayment(Order order) async {
    final productPayments =
        order.payments.where((p) => p.type == 'product').toList();
    final selected = productPayments.isNotEmpty ? productPayments.first : null;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder:
          (ctx) => Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Reprendre le paiement — ${order.code}',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Cette commande existe déjà. Aucune nouvelle commande ne '
                  'sera créée. Le paiement ne sera considéré comme confirmé '
                  "qu'après validation officielle par Angevalencia.",
                  style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                ),
                PaymentInstructions(
                  config: _paymentConfig,
                  method: selected?.method ?? 'wave',
                  amountXof: selected?.amountXof ?? order.totalProductXof,
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('J’ai compris'),
                  ),
                ),
              ],
            ),
          ),
    );
  }

  Future<void> _cancel(Order order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('Annuler la commande ?'),
            content: Text(
              '${order.code} est en attente de paiement. Aucun montant ne '
              'sera débité par Angevalencia.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Conserver'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Annuler'),
              ),
            ],
          ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await context.read<ApiClient>().post('/orders/${order.id}/cancel');
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Commande annulée')));
      await _load(silent: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _openReview(OrderItem item) async {
    try {
      final json = await context.read<ApiClient>().get(
        '/catalog/products/${item.productId}',
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ProductDetailScreen(product: Product.fromJson(json)),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Suivre ma commande')),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _order == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _order == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$_error',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.error),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _load(),
                child: const Text('Réessayer'),
              ),
            ],
          ),
        ),
      );
    }

    final order = _order!;
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            order.code,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Progression de votre colis',
            style: TextStyle(color: AppColors.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _askAboutOrder,
            icon: const Icon(Icons.chat_bubble_outline),
            label: const Text('Question sur cette commande'),
          ),
          const SizedBox(height: 16),
          _card('Fiche détaillée', [
            _detailRow(
              Icons.confirmation_number_outlined,
              'Commande',
              order.code,
            ),
            if (order.uniqueCode != null)
              _detailRow(
                Icons.fingerprint_outlined,
                'Code unique',
                order.uniqueCode!,
              ),
            _detailRow(
              Icons.calendar_today_outlined,
              'Date de commande',
              order.createdAt != null
                  ? '${order.createdAt!.toLocal().day.toString().padLeft(2, '0')}/'
                      '${order.createdAt!.toLocal().month.toString().padLeft(2, '0')}/'
                      '${order.createdAt!.toLocal().year}'
                  : '—',
            ),
            _detailRow(
              Icons.flag_outlined,
              'Statut réel',
              trackingLabel(order.trackingStatus),
            ),
            _detailRow(
              Icons.local_shipping_outlined,
              'Compagnie de transport',
              order.company?.name ?? 'Non renseignée',
            ),
            _detailRow(
              Icons.payments_outlined,
              'Frais de transport',
              order.shippingFeeXof != null
                  ? '${formatXof(order.shippingFeeXof!)} — à régler à la compagnie au retrait'
                  : 'Non communiqués',
            ),
            _detailRow(
              Icons.check_circle_outline,
              'Paiement produits',
              order.isPaid ? 'Confirmé' : 'En attente de confirmation',
            ),
          ]),
          if (isPendingPayment(order)) ...[
            const SizedBox(height: 14),
            _card('Commande en attente de paiement', [
              const Text(
                'Cette commande a bien été créée : elle n’est pas dans le '
                'panier. Vous pouvez reprendre le paiement ou l’annuler '
                'avant confirmation officielle.',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _resumePayment(order),
                      icon: const Icon(Icons.payment_outlined),
                      label: const Text('Continuer vers le paiement'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _cancel(order),
                      icon: const Icon(Icons.cancel_outlined),
                      label: const Text('Annuler'),
                    ),
                  ),
                ],
              ),
            ]),
          ],
          const SizedBox(height: 16),
          if (order.isTrackingArrived) ...[
            const TrackingArrivalBanner(),
            const SizedBox(height: 16),
          ],
          _card('Suivi de la commande', [
            OrderTrackingProgress(status: order.trackingStatus),
          ]),
          if (order.hasTransportReceipt) ...[
            const SizedBox(height: 16),
            TransportReceipt(order: order),
          ],
          const SizedBox(height: 16),
          _card('Articles', [
            for (final item in order.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${item.quantity}× ${item.productName}'
                            '${item.sizeLabel != null ? ' (${item.sizeLabel})' : ''}'
                            '${item.colorLabel != null ? ' — ${item.colorLabel}' : ''}'
                            ' · ${formatXof(item.unitPriceXof)} / unité',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        Text(
                          formatXof(item.lineTotalXof),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    if (order.trackingStatus == 'retiree' ||
                        order.status == 'recuperee')
                      TextButton.icon(
                        onPressed: () => _openReview(item),
                        icon: const Icon(Icons.star_outline, size: 16),
                        label: const Text('Donner mon avis'),
                      ),
                  ],
                ),
              ),
            const Divider(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Total produits',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  formatXof(order.totalProductXof),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: AppColors.orangeDark,
                  ),
                ),
              ],
            ),
          ]),
          const SizedBox(height: 14),
          _card('Paiements', [
            for (final payment in order.payments.reversed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      payment.status == 'success'
                          ? Icons.check_circle
                          : Icons.hourglass_top,
                      size: 18,
                      color:
                          payment.status == 'success'
                              ? AppColors.success
                              : AppColors.orangeDark,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${payment.type == 'shipping' ? 'Transport (historique)' : 'Produit'} '
                        '· ${payment.method == 'orange_money' ? 'Orange Money' : 'Wave'}'
                        '${payment.operatorTransactionId != null ? '\nCode : ${payment.operatorTransactionId}' : ''}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          formatXof(payment.amountXof),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          _paymentStatusLabel(payment.status),
                          style: TextStyle(
                            fontSize: 11,
                            color:
                                payment.status == 'success'
                                    ? AppColors.success
                                    : AppColors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ]),
        ],
      ),
    );
  }

  Widget _detailRow(IconData icon, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: AppColors.orangeDark),
        const SizedBox(width: 10),
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );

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
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );

  String _paymentStatusLabel(String status) {
    switch (status) {
      case 'success':
        return 'Payé';
      case 'failed':
        return 'Échoué';
      case 'refunded':
        return 'Remboursé';
      default:
        return 'En attente de validation';
    }
  }
}
