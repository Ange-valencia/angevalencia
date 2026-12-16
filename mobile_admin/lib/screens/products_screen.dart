import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../models.dart';
import '../theme.dart';
import 'product_form_screen.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen>
    with AutoRefresh<ProductsScreen> {
  static const _fetchTimeout = Duration(seconds: 20);

  late Future<(List<Product>, List<Category>)> _future;
  List<Category> _categories = const [];
  String? _fingerprint;

  /// Incrémenté à chaque rechargement manuel : une réponse automatique
  /// partie *avant* (création, modification, suppression) est ignorée pour
  /// ne jamais réafficher un état périmé.
  int _manualReloads = 0;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<(List<dynamic>, List<dynamic>)> _fetchRaw() async {
    final api = context.read<ApiClient>();
    final rawProducts =
        await api.get('/admin/products', noCache: true, timeout: _fetchTimeout)
            as List;
    final rawCategories =
        await api.get(
              '/admin/categories',
              noCache: true,
              timeout: _fetchTimeout,
            )
            as List;
    return (rawProducts, rawCategories);
  }

  Future<(List<Product>, List<Category>)> _load() async {
    final (rawProducts, rawCategories) = await _fetchRaw();
    _fingerprint = jsonEncode([rawProducts, rawCategories]);
    final categories = rawCategories.map((c) => Category.fromJson(c)).toList();
    _categories = categories;
    return (rawProducts.map((p) => Product.fromJson(p)).toList(), categories);
  }

  /// Recharge la liste en arrière-plan et ne reconstruit l'écran que si les
  /// données ont réellement changé (aucun clignotement, aucun doublon).
  @override
  Future<void> onAutoRefresh() async {
    final guard = _manualReloads;
    final (rawProducts, rawCategories) = await _fetchRaw();
    if (!mounted || guard != _manualReloads) return;
    final fingerprint = jsonEncode([rawProducts, rawCategories]);
    if (fingerprint == _fingerprint) return;
    _fingerprint = fingerprint;
    final categories = rawCategories.map((c) => Category.fromJson(c)).toList();
    setState(() {
      _categories = categories;
      _future = Future.value((
        rawProducts.map((p) => Product.fromJson(p)).toList(),
        categories,
      ));
    });
  }

  /// Rechargement manuel : l'écran garde les données déjà affichées pendant
  /// la requête (pas de clignotement) et se met à jour à la réponse.
  Future<void> _reload() {
    _manualReloads++;
    final future = _load();
    setState(() => _future = future);
    return future.then<void>((_) {}, onError: (_) {});
  }

  String _categoryName(List<Category> categories, int? id) =>
      categories.where((c) => c.id == id).map((c) => c.name).firstOrNull ?? '—';

  Future<void> _delete(Product p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Supprimer le produit ?'),
            content: Text('« ${p.name} » sera supprimé du catalogue.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Supprimer'),
              ),
            ],
          ),
    );
    if (ok != true) return;
    if (!mounted) return;
    try {
      await context.read<ApiClient>().delete('/admin/products/${p.id}');
      if (mounted) _reload();
    } catch (e) {
      if (mounted) _snack('$e');
    }
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Produits'),
            Text(
              'Disponibles en Côte d’Ivoire',
              style: TextStyle(fontSize: 11, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final created = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => ProductFormScreen(categories: _categories),
            ),
          );
          if (created == true) _reload();
        },
        icon: const Icon(Icons.add),
        label: const Text('Ajouter'),
      ),
      body: FutureBuilder<(List<Product>, List<Category>)>(
        future: _future,
        builder: (context, snap) {
          // Pendant un rechargement, on garde les données déjà affichées :
          // pas de clignotement ni de perte de position de défilement.
          if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${snap.error}',
                    style: const TextStyle(color: AppColors.error),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _reload,
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            );
          }
          final (products, categories) =
              snap.data ?? (const <Product>[], const <Category>[]);
          if (products.isEmpty) {
            return const Center(
              child: Text('Aucun produit. Ajoute-en un avec +'),
            );
          }
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 90),
              itemCount: products.length,
              separatorBuilder:
                  (_, __) =>
                      const Divider(height: 1, indent: 16, endIndent: 16),
              itemBuilder: (context, index) {
                final p = products[index];
                return ListTile(
                  leading:
                      p.images.isNotEmpty
                          ? ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(
                              p.thumbImages.isNotEmpty
                                  ? p.thumbImages.first
                                  : p.images.first,
                              width: 46,
                              height: 46,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const _NoImage(),
                            ),
                          )
                          : const _NoImage(),
                  title: Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${formatXof(p.priceXof)} · ${_categoryName(categories, p.categoryId)}'
                    '${p.subcategory != null ? ' › ${p.subcategory}' : ''}'
                    '${p.stockTracking ? ' · Stock : ${p.stockAvailable}${p.inStock ? '' : ' (rupture)'}' : ''}'
                    '${p.isActive ? '' : ' · (inactif)'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (p.isFlashOffer)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.bolt,
                            color: AppColors.orange,
                            size: 18,
                          ),
                        ),
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () async {
                          final ok = await Navigator.of(context).push<bool>(
                            MaterialPageRoute(
                              builder:
                                  (_) => ProductFormScreen(
                                    product: p,
                                    categories: categories,
                                  ),
                            ),
                          );
                          if (ok == true) _reload();
                        },
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: AppColors.error,
                        ),
                        onPressed: () => _delete(p),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _NoImage extends StatelessWidget {
  const _NoImage();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: AppColors.beigeDark.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Icon(
        Icons.image_outlined,
        size: 20,
        color: AppColors.textMuted,
      ),
    );
  }
}
