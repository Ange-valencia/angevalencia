import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/order_filters.dart';
import '../models.dart';
import '../theme.dart';
import 'order_detail_screen.dart';

/// Rubrique « Mes achats ». Le même écran sert de vue « En attente de paiement »
/// quand `initialFilter` vaut `pending` (aucun nouvel onglet, nav intacte).
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({
    super.key,
    this.initialFilter = 'all',
    this.title = 'Mes achats',
  });

  final String initialFilter;
  final String title;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen>
    with WidgetsBindingObserver {
  List<Order>? _orders;
  String? _error;
  bool _loading = true;
  bool _fetching = false;
  Timer? _timer;
  late String _filter;

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
    WidgetsBinding.instance.addObserver(this);
    _load();
    // Actualisation douce : le client voit le nouveau statut sans réinstaller
    // ni repasser commande.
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
      final json = await api.get('/orders');
      final orders = (json as List).map((o) => Order.fromJson(o)).toList();
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_orders == null) _error = '$e';
      });
    } finally {
      _fetching = false;
    }
  }

  void _open(Order order) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: order.id)),
    );
  }

  Future<void> _cancel(Order order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('Annuler cette commande ?'),
            content: Text(
              'La commande ${order.code} est en attente de paiement. '
              'Aucun montant ne sera débité. Cette action est définitive.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Conserver'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Annuler la commande'),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                for (final f in orderFilters) ...[
                  FilterChip(
                    label: Text(f.label),
                    selected: _filter == f.key,
                    onSelected: (_) => setState(() => _filter = f.key),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _orders == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _orders == null) {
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

    final orders =
        (_orders ?? const <Order>[])
            .where((o) => matchesOrderFilter(o, _filter))
            .toList();
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: orders.isEmpty ? 2 : orders.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          if (index == 0) return _TrackingIntroCard(filter: _filter);
          if (orders.isEmpty) {
            return Padding(
              padding: const EdgeInsets.only(top: 28),
              child: Center(
                child: Text(
                  _filter == 'pending'
                      ? 'Aucune commande en attente de paiement'
                      : 'Aucune commande pour ce filtre',
                ),
              ),
            );
          }
          final order = orders[index - 1];
          return _OrderTile(
            order: order,
            onTrack: () => _open(order),
            onCancel: isPendingPayment(order) ? () => _cancel(order) : null,
          );
        },
      ),
    );
  }
}

class _TrackingIntroCard extends StatelessWidget {
  const _TrackingIntroCard({required this.filter});

  final String filter;

  @override
  Widget build(BuildContext context) {
    final pending = filter == 'pending';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          colors: [AppColors.orange, AppColors.orangeDark],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        children: [
          Icon(
            pending ? Icons.payment_outlined : Icons.local_shipping_outlined,
            color: Colors.white,
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pending ? 'Commandes en attente de paiement' : 'Mes achats',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  pending
                      ? 'Ces commandes existent déjà : le panier, lui, '
                          'n’est pas encore validé.'
                      : 'Retrouvez vos achats, leurs statuts et les produits '
                          'à noter.',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.order, required this.onTrack, this.onCancel});

  final Order order;
  final VoidCallback onTrack;
  final VoidCallback? onCancel;

  String _date(DateTime? d) {
    if (d == null) return '';
    final local = d.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    final stepIndex = trackingSteps.indexOf(order.trackingStatus);
    final step =
        stepIndex >= 0
            ? 'Étape ${stepIndex + 1}/${trackingSteps.length}'
            : null;

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTrack,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.beigeLight,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.beigeDark),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text(
                    order.code,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(child: _StatusBadge(order: order)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _date(order.createdAt),
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 8),
            for (final item in order.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '${item.quantity} × ${item.productName} — '
                  '${formatXof(item.unitPriceXof)} / unité '
                  '(${formatXof(item.lineTotalXof)})',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            if (order.company != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Transport : ${order.company!.name}'
                  '${order.shippingFeeXof != null ? ' — ${formatXof(order.shippingFeeXof!)} (à régler au retrait)' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.orangeDark,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (step != null)
                  Text(
                    step,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.orangeDark,
                    ),
                  ),
                const Spacer(),
                Text(
                  formatXof(order.totalProductXof),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onTrack,
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('Voir le détail'),
                  ),
                ),
                if (onCancel != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: onCancel,
                      icon: const Icon(Icons.cancel_outlined, size: 18),
                      label: const Text('Annuler'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final exception = order.hasTrackingException;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: exception ? AppColors.textMuted : AppColors.orange,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        trackingLabel(order.trackingStatus),
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
