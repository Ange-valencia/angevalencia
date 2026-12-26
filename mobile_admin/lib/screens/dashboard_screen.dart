import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../core/responsive.dart';
import '../providers/admin_auth.dart';
import '../theme.dart';
import 'account_screen.dart';
import 'communication_center_screen.dart';
import 'categories_screen.dart';
import 'clients_screen.dart';
import 'orders_screen.dart';
import 'payment_settings_screen.dart';
import 'products_screen.dart';
import 'ads_screen.dart';
import 'reviews_screen.dart';
import 'stock_robot_screen.dart';
import 'suppliers_screen.dart';
import 'transport_network_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AdminAuth>();
    final admin = auth.user;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Gestion AngeValencia'),
        actions: [
          IconButton(
            tooltip: 'Déconnexion',
            onPressed: () => auth.logout(),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (admin != null) ...[
            Text(
              'Bonjour ${admin.fullName}',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Que veux-tu faire aujourd’hui ?',
              style: TextStyle(color: AppColors.textMuted),
            ),
            const SizedBox(height: 18),
          ],
          GridView.count(
            crossAxisCount: AppResponsive.tileColumns(
              MediaQuery.sizeOf(context).width - 32,
            ),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: 1.15,
            children: [
              _Tile(
                icon: Icons.inventory_2_outlined,
                label: 'Produits',
                subtitle: 'Catalogue & prix',
                color: AppColors.orange,
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ProductsScreen()),
                    ),
              ),
              _Tile(
                icon: Icons.factory_outlined,
                label: 'Fournisseurs',
                subtitle: 'Infos & approvisionnement',
                color: const Color(0xFF00695C),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const SuppliersScreen(),
                      ),
                    ),
              ),
              _Tile(
                icon: Icons.smart_toy_outlined,
                label: 'ROBOT INTELLIGENT DE STOCK',
                subtitle: 'Auto-pilotage stock',
                color: const Color(0xFF6A1B9A),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const StockRobotScreen(),
                      ),
                    ),
              ),
              const _CommunicationTile(),
              _Tile(
                icon: Icons.category_outlined,
                label: 'Catégories',
                subtitle: 'Organisation',
                color: const Color(0xFF2E7D32),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const CategoriesScreen(),
                      ),
                    ),
              ),
              _Tile(
                icon: Icons.receipt_long_outlined,
                label: 'Commandes',
                subtitle: 'Suivi & statuts',
                color: const Color(0xFF1565C0),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const OrdersScreen()),
                    ),
              ),
              _Tile(
                icon: Icons.rate_review_outlined,
                label: 'Avis clients',
                subtitle: 'Notes, modération & stats',
                color: const Color(0xFFD95D0B),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ReviewsScreen()),
                    ),
              ),
              _Tile(
                icon: Icons.campaign_outlined,
                label: 'Publicités & partenaires',
                subtitle: 'Bannières, dates & performances',
                color: const Color(0xFFC2185B),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AdsScreen()),
                    ),
              ),
              _Tile(
                icon: Icons.local_shipping_outlined,
                label: 'Villes et transporteurs',
                subtitle: 'UTB, CTE, SBTA',
                color: const Color(0xFF00838F),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const TransportNetworkScreen(),
                      ),
                    ),
              ),
              _Tile(
                icon: Icons.people_outline,
                label: 'Clients',
                subtitle: 'Inscriptions',
                color: const Color(0xFF6A1B9A),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ClientsScreen()),
                    ),
              ),
              _Tile(
                icon: Icons.payments_outlined,
                label: 'Paiements',
                subtitle: 'Numéros & instruction',
                color: const Color(0xFF00695C),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const PaymentSettingsScreen(),
                      ),
                    ),
              ),
              _Tile(
                icon: Icons.manage_accounts_outlined,
                label: 'Mon compte',
                subtitle: 'Identifiant & code',
                color: const Color(0xFFEF6C00),
                onTap:
                    () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AccountScreen()),
                    ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Tuile « Centre de communication » avec compteur de conversations en attente.
class _CommunicationTile extends StatefulWidget {
  const _CommunicationTile();

  @override
  State<_CommunicationTile> createState() => _CommunicationTileState();
}

class _CommunicationTileState extends State<_CommunicationTile>
    with AutoRefresh<_CommunicationTile> {
  int _pending = 0;

  @override
  Duration get autoRefreshInterval => const Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Future<void> onAutoRefresh() => _load();

  Future<void> _load() async {
    try {
      final res = await context.read<ApiClient>().get(
        '/admin/chat/stats',
        noCache: true,
        timeout: const Duration(seconds: 15),
      );
      if (!mounted || res is! Map) return;
      final pending = (res['pending_conversations'] ?? 0) as int;
      if (pending == _pending) return;
      setState(() => _pending = pending);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return _Tile(
      icon: Icons.chat_bubble_outline,
      label: 'Centre de communication',
      subtitle: 'Clients & robot IA',
      color: AppColors.orange,
      badge: _pending,
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const CommunicationCenterScreen()),
        );
        if (mounted) _load();
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.onTap,
    this.badge = 0,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.beigeLight,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.beigeDark, width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: Colors.white, size: 24),
                ),
                if (badge > 0)
                  Positioned(
                    right: -6,
                    top: -6,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: const BoxDecoration(
                        color: AppColors.error,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '$badge',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              label,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
