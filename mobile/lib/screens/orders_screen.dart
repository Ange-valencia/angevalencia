import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models.dart';
import '../theme.dart';
import 'order_detail_screen.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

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

  @override
  void initState() {
    super.initState();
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mes commandes')),
      body: _buildBody(),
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

    final orders = _orders ?? const <Order>[];
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: orders.isEmpty ? 2 : orders.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          if (index == 0) return const _TrackingIntroCard();
          if (orders.isEmpty) {
            return const Padding(
              padding: EdgeInsets.only(top: 28),
              child: Center(child: Text('Aucune commande pour le moment')),
            );
          }
          final order = orders[index - 1];
          return _OrderTile(order: order, onTrack: () => _open(order));
        },
      ),
    );
  }
}

class _TrackingIntroCard extends StatelessWidget {
  const _TrackingIntroCard();

  @override
  Widget build(BuildContext context) {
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
      child: const Row(
        children: [
          Icon(Icons.local_shipping_outlined, color: Colors.white, size: 28),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Suivre ma commande',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'Sélectionnez une commande pour voir sa progression.',
                  style: TextStyle(color: Colors.white, fontSize: 12),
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
  const _OrderTile({required this.order, required this.onTrack});

  final Order order;
  final VoidCallback onTrack;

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
              children: [
                Text(
                  order.code,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                _StatusBadge(order: order),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              order.items
                  .map(
                    (i) =>
                        '${i.quantity}× ${i.productName}'
                        '${i.sizeLabel != null ? ' (${i.sizeLabel})' : ''}'
                        '${i.colorLabel != null ? ' — ${i.colorLabel}' : ''}',
                  )
                  .join(', '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onTrack,
                icon: const Icon(Icons.route_outlined, size: 18),
                label: const Text('Suivre ma commande'),
              ),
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
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
