import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models.dart';
import '../theme.dart';
import 'product_detail_screen.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification> _items = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/notifications');
      if (!mounted) return;
      setState(() {
        _items =
            (json as List).map((n) => AppNotification.fromJson(n)).toList();
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markRead(AppNotification n) async {
    if (n.isRead) return;
    final api = context.read<ApiClient>();
    try {
      await api.post('/notifications/${n.id}/read');
    } catch (_) {}
    setState(() {
      _items = [
        for (final x in _items)
          if (x.id == n.id)
            AppNotification(
              id: x.id,
              type: x.type,
              title: x.title,
              body: x.body,
              isRead: true,
              productId: x.productId,
              orderId: x.orderId,
              createdAt: x.createdAt,
            )
          else
            x,
      ];
    });
  }

  /// Ouvre la fiche produit depuis un rappel d'avis (facultatif).
  Future<void> _openProduct(int productId) async {
    await _markRead(_items.firstWhere((n) => n.productId == productId));
    if (!mounted) return;
    try {
      final json = await context.read<ApiClient>().get(
        '/catalog/products/$productId',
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
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          IconButton(
            tooltip: 'Recharger',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$_error'),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('Réessayer')),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return const Center(child: Text('Aucune notification pour le moment'));
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: _items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final n = _items[index];
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap:
                n.isReviewReminder && n.productId != null
                    ? () => _openProduct(n.productId!)
                    : () => _markRead(n),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: n.isRead ? AppColors.beige : AppColors.beigeLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.beigeDark, width: 0.8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _icon(n.type),
                    size: 22,
                    color: n.isRead ? AppColors.textMuted : AppColors.orange,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          n.title,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color:
                                n.isRead
                                    ? AppColors.textMuted
                                    : AppColors.textPrimary,
                          ),
                        ),
                        if (n.body != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            n.body!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                        if (n.createdAt != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            _ago(n.createdAt!),
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                        if (n.isReviewReminder) ...[
                          const SizedBox(height: 6),
                          const Text(
                            'Votre avis est facultatif : il n’influe sur '
                            'aucune commande ni aucun avantage.',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: n.isRead ? null : () => _markRead(n),
                              icon: const Icon(Icons.close, size: 15),
                              label: const Text('Ignorer / fermer'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  IconData _icon(String type) => switch (type) {
    'order' => Icons.receipt_long,
    'status' => Icons.local_shipping,
    'review_reminder' => Icons.star_outline,
    _ => Icons.notifications,
  };

  String _ago(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inMinutes < 1) return 'À l\'instant';
    if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'il y a ${diff.inHours} h';
    if (diff.inDays < 7) return 'il y a ${diff.inDays} j';
    final d = t.toLocal();
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}
