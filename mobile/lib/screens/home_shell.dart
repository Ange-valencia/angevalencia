import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/responsive.dart';
import '../providers/cart_provider.dart';
import '../providers/chat_provider.dart';
import '../theme.dart';
import 'account_screen.dart';
import 'cart_screen.dart';
import 'home_screen.dart';
import 'orders_screen.dart';
import 'support_chat_screen.dart';

/// Onglet actif du shell — permet aux écrans poussés (ex. confirmation de
/// commande) d'afficher directement "Mes commandes".
final ValueNotifier<int> homeTabIndex = ValueNotifier<int>(0);

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _homeKey = GlobalKey<HomeScreenState>();
  Timer? _chatPoll;

  @override
  void initState() {
    super.initState();
    homeTabIndex.addListener(_onTabChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ChatProvider>().loadConversations();
    });
    _chatPoll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) context.read<ChatProvider>().loadConversations();
    });
  }

  @override
  void dispose() {
    homeTabIndex.removeListener(_onTabChanged);
    _chatPoll?.cancel();
    super.dispose();
  }

  void _onTabChanged() {
    if (_index != homeTabIndex.value) {
      setState(() => _index = homeTabIndex.value);
      if (homeTabIndex.value == 0) {
        _homeKey.currentState?.refreshCatalog();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartProvider>();
    final chat = context.watch<ChatProvider>();

    final screens = <Widget>[
      HomeScreen(key: _homeKey),
      const OrdersScreen(),
      const CartScreen(),
      const AccountScreen(),
      const SupportConversationsScreen(),
    ];

    const labels = ['Accueil', 'Commandes', 'Panier', 'Compte', 'Assistance'];
    const icons = [
      Icons.storefront_outlined,
      Icons.receipt_long_outlined,
      Icons.shopping_cart_outlined,
      Icons.person_outline,
      Icons.support_agent_outlined,
    ];

    void select(int i) {
      setState(() => _index = i);
      // Retour sur l'accueil → catalogue actualisé.
      if (i == 0) _homeKey.currentState?.refreshCatalog();
    }

    Widget badgeIcon(int i, Color color) {
      final badge =
          i == 2 && cart.count > 0
              ? '${cart.count}'
              : i == 4 && chat.unreadTotal > 0
              ? '${chat.unreadTotal}'
              : null;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(icons[i], color: color),
          if (badge != null)
            Positioned(
              right: -8,
              top: -6,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                  color: Colors.red,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  badge,
                  style: const TextStyle(color: Colors.white, fontSize: 9),
                ),
              ),
            ),
        ],
      );
    }

    final body = IndexedStack(index: _index, children: screens);

    // Grand écran (ordinateur / grande tablette) : rail latéral ;
    // téléphone et tablette portrait : barre basse historique.
    if (AppResponsive.isExpanded(context)) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: select,
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Icon(
                  Icons.storefront,
                  color: AppColors.orange,
                  size: 28,
                ),
              ),
              destinations: [
                for (var i = 0; i < labels.length; i++)
                  NavigationRailDestination(
                    icon: badgeIcon(i, AppColors.textMuted),
                    selectedIcon: Icon(icons[i], color: AppColors.orangeDark),
                    label: Text(labels[i]),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: select,
        destinations: [
          for (var i = 0; i < labels.length; i++)
            NavigationDestination(
              icon: badgeIcon(i, AppColors.textMuted),
              selectedIcon: Icon(icons[i], color: AppColors.orangeDark),
              label: labels[i],
            ),
        ],
      ),
    );
  }
}
