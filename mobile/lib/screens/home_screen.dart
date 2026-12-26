import 'dart:async';
import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/catalog_seed.dart';
import '../core/external_links.dart';
import '../core/responsive.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/brand_mark.dart';
import '../widgets/partner_ads_carousel.dart';
import '../widgets/product_card.dart';
import 'notifications_screen.dart';
import 'product_detail_screen.dart';
import 'product_list_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  List<Category> _categories = const [];
  List<Product> _products = const [];
  List<Product> _gridProducts = const [];
  List<AdCampaign> _ads = const [];
  bool _loading = true;
  String? _error;
  Timer? _refreshTimer;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _startAutoRefresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    super.dispose();
  }

  /// Recharge le catalogue (retour sur l'onglet Accueil) sans spinner.
  Future<void> refreshCatalog() => _load(silent: true);

  /// Rafraîchit en arrière-plan toutes les 3 minutes (app au premier plan).
  void _startAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (!mounted || !_appActive) return;
      _load(silent: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appActive = true;
      // Nouvelle ouverture de l'app → nouvelle graine : le catalogue général
      // sera de nouveau mélangé (prochains écrans catégories/recherche).
      CatalogSeed.rotate();
      _startAutoRefresh();
      _load(silent: true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _appActive = false;
      _refreshTimer?.cancel();
    }
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final api = context.read<ApiClient>();
      final categories =
          (await api.get('/catalog/categories') as List)
              .map((c) => Category.fromJson(c))
              .toList();
      final products =
          (await api.get('/catalog/products') as List)
              .map((p) => Product.fromJson(p))
              .toList();
      // Publicités partenaires : best-effort, une erreur ne bloque jamais le catalogue.
      List<AdCampaign> ads = const [];
      try {
        ads =
            (await api.get('/ads/active', auth: false) as List)
                .map((a) => AdCampaign.fromJson(a as Map<String, dynamic>))
                .toList();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _products = products;
        _ads = ads;
        // La grille de la page d'accueil est mélangée aléatoirement à chaque
        // ouverture de l'application : la graine est régénérée à chaque retour
        // au premier plan (CatalogSeed.rotate), puis utilisée ici pour déterminer
        // l'ordre. Les sections Flash et Promo continuent d'utiliser _products
        // dans leur ordre d'origine (id décroissant).
        _gridProducts = List<Product>.from(products)
          ..shuffle(Random(CatalogSeed.value));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      // En rafraîchissement silencieux : on garde les données déjà affichées.
      if (!silent) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  /// Ouvre la cible d'une publicité partenaire (produit ou lien externe).
  Future<void> _openAd(AdCampaign ad) async {
    if (ad.targetType == 'product' && ad.targetProductId != null) {
      try {
        final json = await context.read<ApiClient>().get(
              '/catalog/products/${ad.targetProductId}',
            ) as Map<String, dynamic>;
        if (!mounted) return;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ProductDetailScreen(product: Product.fromJson(json)),
          ),
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('$e')));
        }
      }
      return;
    }
    if (ad.targetType == 'url' &&
        ad.targetUrl != null &&
        ad.targetUrl!.startsWith('http')) {
      await openExternal(ad.targetUrl!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scrollable =
        _loading
            ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text(
                    'Chargement...',
                    style: TextStyle(fontSize: 14, color: AppColors.textMuted),
                  ),
                ],
              ),
            )
            : _error != null
            ? _ErrorView(message: _error!, onRetry: _load)
            : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Builder(
                  builder:
                      (ctx) => _HomeHeader(
                        products: _products,
                        onMenu: () => Scaffold.of(ctx).openDrawer(),
                      ),
                ),
                _EditorialBanner(
                  product: _products.isEmpty ? null : _products.first,
                  onTap: () {
                    if (_products.isEmpty) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder:
                              (_) => const ProductListScreen(
                                title: 'Nos produits',
                              ),
                        ),
                      );
                    } else {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder:
                              (_) =>
                                  ProductDetailScreen(product: _products.first),
                        ),
                      );
                    }
                  },
                ),
                _CategoryShortcuts(
                  categories: _categories,
                  onSelected:
                      (category) => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ProductListScreen(category: category),
                        ),
                      ),
                ),
                PartnerAdsCarousel(ads: _ads, onOpen: _openAd),
                _FlashSection(products: _products),
                const _SectionTitle(
                  'À découvrir',
                  subtitle: 'Les trouvailles qui font parler d’elles',
                ),
                _PopularGrid(products: _products, all: _gridProducts),
              ],
            );

    return Scaffold(
      drawer: _CategoryDrawer(categories: _categories),
      body: SafeArea(
        child: RefreshIndicator(onRefresh: _load, child: scrollable),
      ),
    );
  }
}

/// En-tête : icône menu (☰), logo Ange (orange) Valencia (noir), cloche de
/// notification et barre de recherche.
class _HomeHeader extends StatefulWidget {
  const _HomeHeader({required this.products, required this.onMenu});

  final List<Product> products;
  final VoidCallback onMenu;

  @override
  State<_HomeHeader> createState() => _HomeHeaderState();
}

class _HomeHeaderState extends State<_HomeHeader> with WidgetsBindingObserver {
  final _searchCtrl = TextEditingController();
  List<AppNotification> _notifications = const [];
  String _query = '';
  Timer? _notificationsTimer;
  bool _loadingNotifications = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _searchCtrl.addListener(_onSearchChanged);
    _loadNotifications();
    _notificationsTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _loadNotifications();
    });
  }

  @override
  void dispose() {
    _notificationsTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _searchCtrl.removeListener(_onSearchChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadNotifications();
  }

  void _onSearchChanged() {
    if (_searchCtrl.text == _query) return;
    setState(() => _query = _searchCtrl.text);
  }

  /// Suggestions = noms de produits déjà enregistrés contenant la saisie,
  /// recalculées à chaque frappe (temps réel, sans appel réseau).
  List<String> get _suggestions {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final seen = <String>{};
    final names = <String>[];
    for (final p in widget.products) {
      final name = p.name.trim();
      if (name.toLowerCase().contains(q)) {
        if (seen.add(name)) names.add(name);
        if (names.length >= 8) break;
      }
    }
    return names;
  }

  void _goSearch(String value) {
    final q = value.trim();
    if (q.isEmpty) return;
    _searchCtrl.clear();
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProductListScreen(query: q, title: 'Recherche'),
      ),
    );
  }

  Future<void> _loadNotifications() async {
    if (_loadingNotifications) return;
    _loadingNotifications = true;
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/notifications');
      if (!mounted) return;
      setState(() {
        _notifications =
            (json as List).map((n) => AppNotification.fromJson(n)).toList();
      });
    } catch (_) {
    } finally {
      _loadingNotifications = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final unread = _notifications.where((n) => !n.isRead).length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _HeaderAction(
                icon: Icons.menu_rounded,
                tooltip: 'Catégories',
                onPressed: widget.onMenu,
              ),
              const SizedBox(width: 12),
              const BrandMark(size: 42),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RichText(
                      text: const TextSpan(
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.7,
                        ),
                        children: [
                          TextSpan(
                            text: 'Ange',
                            style: TextStyle(color: AppColors.orange),
                          ),
                          TextSpan(
                            text: 'Valencia',
                            style: TextStyle(color: AppColors.textPrimary),
                          ),
                        ],
                      ),
                    ),
                    const Text(
                      'VOTRE BOUTIQUE, CHAQUE JOUR',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.05,
                      ),
                    ),
                  ],
                ),
              ),
              _HeaderAction(
                tooltip: 'Notifications',
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const NotificationsScreen(),
                    ),
                  );
                  _loadNotifications();
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.notifications_none_rounded, size: 22),
                    if (unread > 0)
                      Positioned(
                        right: -6,
                        top: -5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          constraints: const BoxConstraints(
                            minWidth: 17,
                            minHeight: 17,
                          ),
                          decoration: const BoxDecoration(
                            color: AppColors.orange,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '$unread',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _searchCtrl,
            textInputAction: TextInputAction.search,
            onChanged: (_) => _onSearchChanged(),
            onSubmitted: _goSearch,
            decoration: InputDecoration(
              hintText: 'Que recherchez-vous aujourd’hui ?',
              prefixIcon: const Icon(
                Icons.search_rounded,
                color: AppColors.orangeDark,
              ),
              suffixIcon:
                  _query.isNotEmpty
                      ? IconButton(
                        tooltip: 'Effacer',
                        onPressed: _searchCtrl.clear,
                        icon: const Icon(Icons.close_rounded, size: 19),
                      )
                      : null,
              isDense: true,
            ),
          ),
          if (_suggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            _SearchSuggestions(names: _suggestions, onSelect: _goSearch),
          ],
        ],
      ),
    );
  }
}

class _HeaderAction extends StatelessWidget {
  const _HeaderAction({
    required this.tooltip,
    required this.onPressed,
    this.icon,
    this.child,
  }) : assert(icon != null || child != null);

  final String tooltip;
  final VoidCallback onPressed;
  final IconData? icon;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: const BorderSide(color: AppColors.beigeDark),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(15),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(child: child ?? Icon(icon, size: 22)),
          ),
        ),
      ),
    );
  }
}

/// Bandeau éditorial : photo issue du catalogue et entrée directe vers sa fiche.
class _EditorialBanner extends StatelessWidget {
  const _EditorialBanner({required this.product, required this.onTap});

  final Product? product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final imageUrl =
        product == null || product!.images.isEmpty
            ? null
            : product!.thumbImages.isNotEmpty
            ? product!.thumbImages.first
            : product!.images.first;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      child: Material(
        color: AppColors.orangeDark,
        borderRadius: BorderRadius.circular(26),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 184,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFF47721), Color(0xFFDB5E0B)],
                    ),
                  ),
                ),
                if (imageUrl != null)
                  Positioned.fill(
                    left: MediaQuery.sizeOf(context).width * 0.22,
                    child: CachedNetworkImage(
                      imageUrl: imageUrl,
                      fit: BoxFit.cover,
                      memCacheWidth: 640,
                      maxWidthDiskCache: 960,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          AppColors.orangeDark.withValues(alpha: 0.98),
                          AppColors.orangeDark.withValues(alpha: 0.88),
                          AppColors.orangeDark.withValues(alpha: 0.40),
                          AppColors.orangeDark.withValues(alpha: 0.10),
                        ],
                        stops: const [0, 0.43, 0.72, 1],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: -42,
                  top: -68,
                  child: Container(
                    width: 190,
                    height: 190,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                        width: 26,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 18, 18),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 245),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            'SÉLECTION ANGEVALENCIA',
                            style: TextStyle(
                              color: Color(0xFFFFE6D5),
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            product == null
                                ? 'De belles trouvailles, chaque jour.'
                                : 'Le coup de cœur du jour.',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 21,
                              height: 1.12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.45,
                            ),
                          ),
                          if (product != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              product!.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Explorer',
                                  style: TextStyle(
                                    color: AppColors.orangeDark,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                SizedBox(width: 6),
                                Icon(
                                  Icons.arrow_forward_rounded,
                                  color: AppColors.orangeDark,
                                  size: 15,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryShortcuts extends StatelessWidget {
  const _CategoryShortcuts({
    required this.categories,
    required this.onSelected,
  });

  final List<Category> categories;
  final ValueChanged<Category> onSelected;

  @override
  Widget build(BuildContext context) {
    if (categories.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 11),
          child: Text(
            'Parcourir les catégories',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
        SizedBox(
          height: 90,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            scrollDirection: Axis.horizontal,
            itemCount: categories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 11),
            itemBuilder: (context, index) {
              final category = categories[index];
              return SizedBox(
                width: 76,
                child: Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(17),
                  child: InkWell(
                    onTap: () => onSelected(category),
                    borderRadius: BorderRadius.circular(17),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: const BoxDecoration(
                            color: AppColors.orangeSoft,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            _categoryIcon(category.icon),
                            color: AppColors.orangeDark,
                            size: 20,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            category.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 18),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.45,
              color: AppColors.textPrimary,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 3),
            Text(
              subtitle!,
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

/// Les sous-catégories viennent du backend (champ `subcategories` de chaque
/// catégorie — source de vérité unique). Chaque sous-catégorie filtre
/// réellement les produits (`subcategory` renvoyé à l'API).
IconData _categoryIcon(String? icon) {
  switch (icon) {
    case 'smartphone':
      return Icons.smartphone;
    case 'laptop':
      return Icons.laptop_mac;
    case 'checkroom':
      return Icons.checkroom;
    case 'home':
      return Icons.home_outlined;
    case 'home_work':
      return Icons.home_work_outlined;
    case 'devices':
      return Icons.devices_other;
    case 'watch':
      return Icons.watch_outlined;
    case 'perfume':
      return Icons.spa_outlined;
    case 'shopping_bag':
      return Icons.shopping_bag_outlined;
    default:
      return Icons.category_outlined;
  }
}

/// Suggestions d'autocomplétion affichées sous la barre de recherche.
class _SearchSuggestions extends StatelessWidget {
  const _SearchSuggestions({required this.names, required this.onSelect});

  final List<String> names;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.beigeDark),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < names.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.beigeDark),
            ListTile(
              dense: true,
              leading: const Icon(
                Icons.search,
                size: 20,
                color: AppColors.textMuted,
              ),
              title: Text(
                names[i],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  color: AppColors.textPrimary,
                ),
              ),
              onTap: () => onSelect(names[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 48, color: AppColors.textMuted),
            const SizedBox(height: 12),
            const Text('Impossible de charger le catalogue'),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('Réessayer')),
          ],
        ),
      ),
    );
  }
}

/// Tiroir latéral : catégories (avec sous-catégories) menant aux produits.
class _CategoryDrawer extends StatelessWidget {
  const _CategoryDrawer({required this.categories});

  final List<Category> categories;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(bottom: BorderSide(color: AppColors.beigeDark)),
              ),
              child: Row(
                children: [
                  const BrandMark(size: 30),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'AngeValencia',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  const _SectionTitle('Catégories'),
                  if (categories.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Aucune catégorie pour le moment.',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    )
                  else
                    for (final category in categories)
                      _CategoryMenuTile(
                        category: category,
                        subcategories: category.subcategories,
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Une catégorie du menu : le tap ouvre les produits, la flèche déplie les
/// sous-catégories (chacune filtre réellement ses propres produits).
class _CategoryMenuTile extends StatefulWidget {
  const _CategoryMenuTile({
    required this.category,
    required this.subcategories,
  });

  final Category category;
  final List<String> subcategories;

  @override
  State<_CategoryMenuTile> createState() => _CategoryMenuTileState();
}

class _CategoryMenuTileState extends State<_CategoryMenuTile> {
  bool _expanded = false;

  void _open(BuildContext context, {String? title, String? subcategory}) {
    Navigator.of(context).pop();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder:
            (_) => ProductListScreen(
              category: widget.category,
              subcategory: subcategory,
              title: title ?? widget.category.name,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSubs = widget.subcategories.isNotEmpty;
    return Column(
      children: [
        ListTile(
          dense: true,
          leading: Icon(
            _categoryIcon(widget.category.icon),
            color: AppColors.orangeDark,
          ),
          title: Text(
            widget.category.name,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          trailing:
              hasSubs
                  ? IconButton(
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      color: AppColors.textMuted,
                    ),
                    onPressed: () => setState(() => _expanded = !_expanded),
                  )
                  : const Icon(Icons.chevron_right, color: AppColors.textMuted),
          onTap: () => _open(context),
        ),
        if (_expanded)
          for (final sub in widget.subcategories)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(left: 56, right: 8),
              leading: const Icon(
                Icons.chevron_right,
                color: AppColors.textMuted,
              ),
              title: Text(
                sub,
                style: const TextStyle(
                  fontSize: 14,
                  color: AppColors.textMuted,
                ),
              ),
              onTap: () => _open(context, title: sub, subcategory: sub),
            ),
        const Divider(height: 1, color: AppColors.beigeDark),
      ],
    );
  }
}

/// Section Offres Flash : fond noir, vrai compte à rebours HH:MM:SS
/// et petites cartes produits côte à côte.
class _FlashSection extends StatefulWidget {
  const _FlashSection({required this.products});

  final List<Product> products;

  @override
  State<_FlashSection> createState() => _FlashSectionState();
}

class _FlashSectionState extends State<_FlashSection> {
  Timer? _ticker;
  DateTime? _end;

  @override
  void initState() {
    super.initState();
    final activeEnds = widget.products
        .where((p) => p.isFlashActive && p.flashEndsAt != null)
        .map((p) => p.flashEndsAt!)
        .where((d) => d.isAfter(DateTime.now()));
    if (activeEnds.isNotEmpty) {
      _end = activeEnds.reduce((a, b) => a.isBefore(b) ? a : b);
    } else {
      _end = DateTime(
        DateTime.now().year,
        DateTime.now().month,
        DateTime.now().day,
      ).add(const Duration(days: 1));
    }
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final flash = widget.products.where((p) => p.isFlashActive).toList();
    if (flash.isEmpty) return const SizedBox.shrink();

    final remaining = _end!.difference(DateTime.now());

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 6, 20, 2),
      padding: const EdgeInsets.only(top: 18, bottom: 18),
      decoration: BoxDecoration(
        color: AppColors.black,
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          colors: [Color(0xFF28231F), Color(0xFF171513)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Offres Flash',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                _Countdown(
                  remaining: remaining.isNegative ? Duration.zero : remaining,
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 2, 16, 10),
            child: Text(
              'Se termine dans',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          SizedBox(
            height: 228,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: flash.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final product = flash[index];
                return SizedBox(
                  width: 148,
                  child: ProductCard(
                    product: product,
                    compact: true,
                    onTap:
                        () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder:
                                (_) => ProductDetailScreen(product: product),
                          ),
                        ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Countdown extends StatelessWidget {
  const _Countdown({required this.remaining});

  final Duration remaining;

  @override
  Widget build(BuildContext context) {
    final h = remaining.inHours.toString().padLeft(2, '0');
    final m = (remaining.inMinutes % 60).toString().padLeft(2, '0');
    final s = (remaining.inSeconds % 60).toString().padLeft(2, '0');

    Widget unit(String value) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2419),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        value,
        style: const TextStyle(
          color: Color(0xFFFFD54F),
          fontSize: 13,
          fontWeight: FontWeight.w800,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );

    Widget separator() => const Padding(
      padding: EdgeInsets.symmetric(horizontal: 3),
      child: Text(
        ':',
        style: TextStyle(color: Color(0xFFFFD54F), fontWeight: FontWeight.w800),
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [unit(h), separator(), unit(m), separator(), unit(s)],
    );
  }
}

class _PopularGrid extends StatelessWidget {
  const _PopularGrid({required this.products, required this.all});

  final List<Product> products;
  final List<Product> all;

  @override
  Widget build(BuildContext context) {
    final shown = all.toList();
    return CenteredWidth(
      maxWidth: 1440,
      child: LayoutBuilder(
        builder:
            (context, constraints) => GridView.count(
              crossAxisCount: AppResponsive.productColumns(
                constraints.maxWidth - 32,
              ),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: AppResponsive.productCardAspectRatio(
                constraints.maxWidth - 32,
              ),
              children:
                  shown
                      .map(
                        (p) => ProductCard(
                          product: p,
                          onTap:
                              () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder:
                                      (_) => ProductDetailScreen(product: p),
                                ),
                              ),
                        ),
                      )
                      .toList(),
            ),
      ),
    );
  }
}
