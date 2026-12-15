import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/catalog_seed.dart';
import '../core/responsive.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/product_card.dart';
import 'product_detail_screen.dart';

class ProductListScreen extends StatefulWidget {
  const ProductListScreen({
    super.key,
    this.category,
    this.subcategory,
    this.title,
    this.query,
  });

  final Category? category;
  final String? subcategory;
  final String? title;
  final String? query;

  @override
  State<ProductListScreen> createState() => _ProductListScreenState();
}

class _ProductListScreenState extends State<ProductListScreen> {
  List<Product> _products = [];
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  final _scrollController = ScrollController();
  late String _cacheKey;

  @override
  void initState() {
    super.initState();
    _cacheKey = _buildCacheKey();
    _loadFromCacheThenNetwork();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  String _buildCacheKey() {
    final parts = <String>[];
    if (widget.category != null) parts.add('cat_${widget.category!.id}');
    if (widget.subcategory != null && widget.subcategory!.trim().isNotEmpty) {
      parts.add('sub_${widget.subcategory!.trim()}');
    }
    if (widget.query != null && widget.query!.trim().isNotEmpty) {
      parts.add('q_${widget.query!.trim()}');
    }
    return 'av_catalog_${parts.join('_')}';
  }

  Future<void> _loadFromCacheThenNetwork() async {
    // Afficher depuis le cache immédiatement si disponible
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKey);
      if (cached != null && cached.isNotEmpty) {
        final list = jsonDecode(cached) as List;
        if (mounted) {
          setState(() {
            _products = list.map((p) => Product.fromJson(p)).toList();
            _loading = false;
          });
        }
      }
    } catch (_) {}

    // Rafraîchir en arrière-plan à chaque ouverture
    _refreshInBackground();
  }

  Future<void> _refreshInBackground() async {
    if (_refreshing) return;
    _refreshing = true;
    if (mounted && _products.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final api = context.read<ApiClient>();
      final query = <String, dynamic>{
        if (widget.category != null) 'category_id': '${widget.category!.id}',
        if (widget.subcategory != null && widget.subcategory!.trim().isNotEmpty)
          'subcategory': widget.subcategory!.trim(),
        if (widget.query != null && widget.query!.trim().isNotEmpty)
          'q': widget.query!.trim(),
        // Graine de session : l'ordre des produits change à chaque ouverture de
        // l'application mais reste stable pendant toute la session.
        'seed': '${CatalogSeed.value}',
      };
      final json = await api.get(
        '/catalog/products',
        query: query.isEmpty ? null : query,
      );
      final products = (json as List).map((p) => Product.fromJson(p)).toList();

      // Sauvegarder en cache pour rafraîchissement en arrière-plan suivant
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKey, jsonEncode(json));
      } catch (_) {}

      if (mounted) {
        setState(() {
          _products = products;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          if (_products.isEmpty) {
            _error = e.toString();
          }
        });
      }
    } finally {
      _refreshing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.title ??
              widget.category?.name ??
              (widget.query != null ? 'Résultats' : 'Produits'),
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _products.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _products.isEmpty) {
      return Center(
        child: Text(_error!, style: const TextStyle(color: AppColors.error)),
      );
    }
    if (_products.isEmpty) {
      return Center(
        child: Text(
          widget.query != null
              ? 'Aucun résultat pour cette recherche'
              : 'Aucun produit dans cette catégorie',
        ),
      );
    }
    // Scroll infini - tous les produits actifs s'affichent en défilant
    return RefreshIndicator(
      onRefresh: _refreshInBackground,
      child: CenteredWidth(
        maxWidth: 1440,
        child: LayoutBuilder(
          builder:
              (context, constraints) => GridView.builder(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: AppResponsive.productColumns(
                    constraints.maxWidth - 32,
                  ),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: AppResponsive.productCardAspectRatio(
                    constraints.maxWidth - 32,
                  ),
                ),
                itemCount: _products.length,
                itemBuilder: (context, index) {
                  final p = _products[index];
                  return ProductCard(
                    product: p,
                    onTap:
                        () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ProductDetailScreen(product: p),
                          ),
                        ),
                  );
                },
              ),
        ),
      ),
    );
  }
}
