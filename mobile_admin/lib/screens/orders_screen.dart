import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../models.dart';
import '../theme.dart';
import 'order_detail_screen.dart';

const _statuses = trackingSteps;

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen>
    with AutoRefresh<OrdersScreen> {
  static const _fetchTimeout = Duration(seconds: 20);

  String? _filter;
  late Future<List<OrderInfo>> _future;
  String? _fingerprint;

  /// Incrémenté à chaque rechargement manuel : une réponse automatique
  /// partie avant est ignorée (jamais d'état périmé réaffiché).
  int _manualReloads = 0;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<dynamic>> _fetchRaw(String? filter) async {
    final res = await context.read<ApiClient>().get(
      '/admin/orders',
      query: filter == null ? null : {'tracking_status': filter},
      noCache: true,
      timeout: _fetchTimeout,
    );
    return res as List;
  }

  Future<List<OrderInfo>> _load() async {
    final filter = _filter;
    final res = await _fetchRaw(filter);
    // Réponse d'un autre filtre : elle ne doit pas devenir la référence.
    if (filter == _filter) _fingerprint = jsonEncode(res);
    return res.map((o) => OrderInfo.fromJson(o)).toList();
  }

  /// Recharge les commandes en arrière-plan sans clignotement ni doublon.
  @override
  Future<void> onAutoRefresh() async {
    final filter = _filter;
    final guard = _manualReloads;
    final res = await _fetchRaw(filter);
    if (!mounted || filter != _filter || guard != _manualReloads) return;
    final fingerprint = jsonEncode(res);
    if (fingerprint == _fingerprint) return;
    _fingerprint = fingerprint;
    setState(
      () =>
          _future = Future.value(
            res.map((o) => OrderInfo.fromJson(o)).toList(),
          ),
    );
  }

  Future<void> _reload() {
    _manualReloads++;
    final future = _load();
    setState(() => _future = future);
    return future.then<void>((_) {}, onError: (_) {});
  }

  void _setFilter(String? f) {
    _filter = f;
    _fingerprint = null;
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Commandes')),
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                FilterChip(
                  label: const Text('Tous'),
                  selected: _filter == null,
                  onSelected: (_) => _setFilter(null),
                ),
                const SizedBox(width: 8),
                ..._statuses.map(
                  (s) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(trackingLabel(s)),
                      selected: _filter == s,
                      onSelected: (_) => _setFilter(s),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: FutureBuilder<List<OrderInfo>>(
              future: _future,
              builder: (context, snap) {
                // Pendant un rechargement, on garde la liste affichée.
                if (snap.connectionState != ConnectionState.done &&
                    !snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${snap.error}'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _reload,
                          child: const Text('Réessayer'),
                        ),
                      ],
                    ),
                  );
                }
                final orders = snap.data ?? const [];
                if (orders.isEmpty) {
                  return const Center(
                    child: Text('Aucune commande pour ce filtre'),
                  );
                }
                return RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
                    itemCount: orders.length,
                    separatorBuilder:
                        (_, __) =>
                            const Divider(height: 1, indent: 16, endIndent: 16),
                    itemBuilder: (context, index) {
                      final o = orders[index];
                      return ListTile(
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => OrderDetailScreen(orderId: o.id),
                            ),
                          );
                          _reload();
                        },
                        title: Text(
                          o.code,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${o.user?.fullName ?? 'Client #${o.user?.id ?? '—'}'}\n'
                          '${formatDate(o.createdAt)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        leading: CircleAvatar(
                          backgroundColor: AppColors.beigeDark.withValues(
                            alpha: 0.4,
                          ),
                          child: const Icon(
                            Icons.receipt_long_outlined,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              formatXof(o.totalProductXof),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _statusColor(o.trackingStatus),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                trackingLabel(o.trackingStatus),
                                textAlign: TextAlign.end,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'attente_paiement':
        return const Color(0xFF0288D1);
      case 'payee':
        return AppColors.success;
      case 'preparee':
        return AppColors.orangeDark;
      case 'remise_transporteur':
        return AppColors.orange;
      case 'disponible_agence':
        return AppColors.success;
      case 'retiree':
        return AppColors.success;
      case 'retour_entrepot':
        return const Color(0xFF6A1B9A);
      case 'annulee':
        return AppColors.error;
      default:
        return AppColors.textMuted;
    }
  }
}
