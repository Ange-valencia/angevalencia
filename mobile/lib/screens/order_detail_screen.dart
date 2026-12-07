import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models.dart';
import '../providers/chat_provider.dart';
import '../theme.dart';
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
      final created = await context
          .read<ChatProvider>()
          .createConversation(orderId: widget.orderId);
      if (!mounted || created == null) return;
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => SupportChatScreen(conversationId: created.id)));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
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
          if (order.status == 'disponible_compagnie' &&
              order.shippingFeeStatus != 'paid' &&
              order.shippingFeeXof != null)
            _ShippingPaymentCard(
              order: order,
              onPaid: () => _load(silent: true),
            ),
          if (order.status == 'disponible_compagnie' &&
              order.shippingFeeStatus != 'paid' &&
              order.shippingFeeXof != null)
            const SizedBox(height: 16),
          _card('Articles', [
            for (final item in order.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${item.quantity}× ${item.productName}'
                        '${item.sizeLabel != null ? ' (${item.sizeLabel})' : ''}'
                        '${item.colorLabel != null ? ' — ${item.colorLabel}' : ''}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    Text(
                      formatXof(item.lineTotalXof),
                      style: const TextStyle(fontWeight: FontWeight.w700),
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
            if (order.shippingFeeXof != null) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Frais de transport',
                    style: TextStyle(fontSize: 13),
                  ),
                  Text(
                    formatXof(order.shippingFeeXof!),
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ],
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
                        '${payment.type == 'shipping' ? 'Frais de transport' : 'Produit'} '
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

class _ShippingPaymentCard extends StatefulWidget {
  const _ShippingPaymentCard({required this.order, required this.onPaid});

  final Order order;
  final VoidCallback onPaid;

  @override
  State<_ShippingPaymentCard> createState() => _ShippingPaymentCardState();
}

class _ShippingPaymentCardState extends State<_ShippingPaymentCard> {
  String _method = 'orange_money';
  PaymentConfig? _config;
  final _txCtrl = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/payments/config');
      if (mounted) setState(() => _config = PaymentConfig.fromJson(json));
    } catch (_) {
      // La config ne bloque pas le paiement en cas d'échec réseau.
    }
  }

  @override
  void dispose() {
    _txCtrl.dispose();
    super.dispose();
  }

  Future<void> _pay() async {
    setState(() => _busy = true);
    try {
      final api = context.read<ApiClient>();
      await api.post(
        '/orders/${widget.order.id}/pay-shipping',
        body: {
          'payment_method': _method,
          'operator_transaction_id':
              _txCtrl.text.trim().isEmpty ? null : _txCtrl.text.trim(),
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Paiement envoyé — vérification en cours.',
          ),
        ),
      );
      widget.onPaid();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.orange.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.orange),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.local_shipping_outlined, color: AppColors.orangeDark),
              SizedBox(width: 8),
              Text(
                'Colis disponible — payer les frais de transport',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Frais de transport : ${formatXof(widget.order.shippingFeeXof!)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'orange_money', label: Text('Orange Money')),
              ButtonSegment(value: 'wave', label: Text('Wave')),
            ],
            selected: {_method},
            onSelectionChanged: (s) => setState(() => _method = s.first),
          ),
          PaymentInstructions(
            config: _config,
            method: _method,
            amountXof: widget.order.shippingFeeXof!,
          ),
          const SizedBox(height: 4),
          TextField(
            controller: _txCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Code de la transaction reçu',
              hintText: 'Ex : 2024812345',
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _pay,
              child:
                  _busy
                      ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                      : const Text('Payer les frais de transport'),
            ),
          ),
        ],
      ),
    );
  }
}
