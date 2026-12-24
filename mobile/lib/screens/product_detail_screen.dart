import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/responsive.dart';
import '../models.dart';
import '../providers/cart_provider.dart';
import '../providers/chat_provider.dart';
import '../theme.dart';
import '../widgets/rating_stars.dart';
import 'support_chat_screen.dart';

class ProductDetailScreen extends StatefulWidget {
  const ProductDetailScreen({super.key, required this.product});

  final Product product;

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  String? _selectedSize;
  final Map<String, int> _colorQty = {};

  List<ProductReview> _reviews = const [];
  bool _eligible = false;
  ProductReview? _myReview;
  String? _reviewsError;
  String? _eligibilityReason;
  String _sort = 'recent';
  ReviewSummary? _summary;

  int _formRating = 0;
  final _commentCtrl = TextEditingController();
  bool _submitting = false;
  Timer? _snackTimer;
  int _galleryPage = 0;

  @override
  void initState() {
    super.initState();
    for (final c in widget.product.colors) {
      _colorQty[c.label] = 0;
    }
    _loadReviews();
  }

  @override
  void dispose() {
    _snackTimer?.cancel();
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadReviews() async {
    final api = context.read<ApiClient>();
    try {
      final results = await Future.wait([
        api.get(
          '/reviews/products/${widget.product.id}',
          query: {'sort': _sort},
        ),
        api.get('/reviews/products/${widget.product.id}/summary'),
      ]);
      final reviews =
          (results[0] as List).map((r) => ProductReview.fromJson(r)).toList();
      _summary = ReviewSummary.fromJson(results[1] as Map<String, dynamic>);
      Map<String, dynamic>? mine;
      try {
        mine =
            await api.get('/reviews/my/${widget.product.id}')
                as Map<String, dynamic>;
      } catch (_) {
        mine = null;
      }
      if (!mounted) return;
      setState(() {
        _reviews = reviews;
        _eligible = mine?['eligible'] == true;
        _eligibilityReason = mine?['reason'] as String?;
        final mineReview = mine?['review'];
        _myReview =
            mineReview != null ? ProductReview.fromJson(mineReview) : null;
        _reviewsError = null;
        if (_myReview != null) {
          _formRating = _myReview!.rating;
          _commentCtrl.text = _myReview!.comment ?? '';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _reviewsError = '$e';
        _reviews = const [];
      });
    }
  }

  Future<void> _submitReview() async {
    if (_formRating == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choisissez une note (1 à 5 étoiles)')),
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      final created =
          await context.read<ApiClient>().post(
                '/reviews',
                body: {
                  'product_id': widget.product.id,
                  'rating': _formRating,
                  'comment':
                      _commentCtrl.text.trim().isEmpty
                          ? null
                          : _commentCtrl.text.trim(),
                },
              )
              as Map<String, dynamic>;
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Merci pour votre avis !')));
      // Recharge liste, répartition et moyenne depuis le serveur.
      await _loadReviews();
      if (!mounted) return;
      setState(() => _myReview = ProductReview.fromJson(created));
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 403) {
        setState(() => _eligible = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  double get _average => _summary?.average ?? widget.product.averageRating ?? 0;

  int get _reviewCount => _summary?.count ?? widget.product.reviewCount;

  Map<String, int> get _distribution =>
      _summary?.distribution.isNotEmpty == true
          ? _summary!.distribution
          : widget.product.ratingDistribution;

  Future<void> _changeSort(String? value) async {
    if (value == null || value == _sort) return;
    setState(() => _sort = value);
    await _loadReviews();
  }

  Future<void> _askAboutProduct() async {
    try {
      final created = await context.read<ChatProvider>().createConversation(
        productId: widget.product.id,
      );
      if (!mounted || created == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SupportChatScreen(conversationId: created.id),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final cart = context.read<CartProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Détail du produit')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 1024;
          final details = Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (product.hasDiscount) ...[
                      Text(
                        formatXof(product.priceXof),
                        style: const TextStyle(
                          fontSize: 15,
                          color: AppColors.textMuted,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      formatXof(product.priceEligible),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: AppColors.orangeDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _RatingSummary(average: _average, count: _reviewCount),
                const SizedBox(height: 12),
                const Text(
                  'Description',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  product.description ?? 'Aucune description fournie.',
                  style: const TextStyle(
                    fontSize: 15,
                    color: AppColors.textPrimary,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.orangeSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.orange.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    'Produit disponible en Côte d\'Ivoire. Sélectionnez votre '
                    'ville et la compagnie UTB, CTE ou SBTA au moment de la '
                    'commande. Le transport se règle directement auprès de la '
                    'compagnie lors du retrait à son agence.',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _askAboutProduct,
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Poser une question sur ce produit'),
                ),
                if (product.sizes.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    'Tailles disponibles',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children:
                        product.sizes
                            .map(
                              (s) => ChoiceChip(
                                label: Text(s.label),
                                selected: _selectedSize == s.label,
                                onSelected:
                                    (_) =>
                                        setState(() => _selectedSize = s.label),
                              ),
                            )
                            .toList(),
                  ),
                ],
                if (product.colors.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    'Choisir les couleurs et quantités',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  for (final c in product.colors) _colorQtyRow(c.label),
                  if (_colorQty.values.any((q) => q > 0)) ...[
                    const SizedBox(height: 6),
                    Text(
                      '${_colorQty.values.where((q) => q > 0).fold(0, (s, q) => s + q)} '
                      'article(s) seront ajoutés au panier',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 32),
                _ReviewSection(
                  config: this,
                  reviews: _reviews,
                  count: _reviewCount,
                  average: _average,
                  distribution: _distribution,
                  eligible: _eligible,
                  eligibilityReason: _eligibilityReason,
                  sort: _sort,
                  myReview: _myReview,
                  error: _reviewsError,
                  formRating: _formRating,
                  commentCtrl: _commentCtrl,
                  submitting: _submitting,
                  onSortChanged: _changeSort,
                  onRatingChanged: (v) => setState(() => _formRating = v),
                  onRetry: _loadReviews,
                  onSubmit: _submitReview,
                ),
              ],
            ),
          );
          final gallery = _gallery(product, height: wide ? 460 : 260);
          if (wide) {
            // Grand écran : galerie à gauche, détails défilants à droite.
            return CenteredWidth(
              maxWidth: 1240,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 5,
                    child: SingleChildScrollView(child: gallery),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    flex: 4,
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 100),
                      children: [details],
                    ),
                  ),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.only(bottom: 100),
            children: [gallery, details],
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: AppColors.beigeDark)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x12000000),
                blurRadius: 14,
                offset: Offset(0, -4),
              ),
            ],
          ),
          child: CenteredWidth(
            maxWidth: 1240,
            expandHeight: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: FilledButton(
                onPressed: () {
                  if (widget.product.sizes.isNotEmpty &&
                      _selectedSize == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Choisissez une taille d\'abord'),
                      ),
                    );
                    return;
                  }
                  if (widget.product.colors.isNotEmpty &&
                      !_colorQty.values.any((q) => q > 0)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Choisissez au moins une couleur'),
                      ),
                    );
                    return;
                  }
                  if (widget.product.colors.isNotEmpty) {
                    cart.addMultiple(
                      product,
                      _colorQty,
                      sizeLabel: _selectedSize,
                    );
                    _colorQty.updateAll((_, _) => 0);
                  } else {
                    cart.add(product, quantity: 1, sizeLabel: _selectedSize);
                  }
                  final messenger = ScaffoldMessenger.of(context);
                  messenger
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          widget.product.colors.isNotEmpty
                              ? 'Couleurs ajoutées au panier'
                              : 'Produit ajouté au panier',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(seconds: 2),
                        backgroundColor: AppColors.orange,
                      ),
                    );
                  _snackTimer?.cancel();
                  _snackTimer = Timer(const Duration(seconds: 2), () {
                    messenger.hideCurrentSnackBar();
                  });
                },
                child: const Text('Ajouter au panier'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _colorQtyRow(String color) {
    final qty = _colorQty[color] ?? 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color:
            qty > 0
                ? AppColors.orange.withValues(alpha: 0.06)
                : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: qty > 0 ? AppColors.orange : AppColors.beigeDark,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              color,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            iconSize: 22,
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.remove_circle_outline),
            onPressed:
                qty == 0
                    ? null
                    : () => setState(() => _colorQty[color] = qty - 1),
          ),
          SizedBox(
            width: 28,
            child: Text(
              '$qty',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            iconSize: 22,
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => setState(() => _colorQty[color] = qty + 1),
          ),
        ],
      ),
    );
  }

  Widget _gallery(Product product, {double height = 260}) {
    if (product.images.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Container(
          height: height,
          decoration: BoxDecoration(
            color: AppColors.beige,
            borderRadius: BorderRadius.circular(24),
          ),
          child: const Icon(
            Icons.image_outlined,
            size: 72,
            color: AppColors.textMuted,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: SizedBox(
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                itemCount: product.images.length,
                onPageChanged: (page) => setState(() => _galleryPage = page),
                itemBuilder:
                    (context, index) => CachedNetworkImage(
                      imageUrl: product.images[index],
                      fit: BoxFit.cover,
                      memCacheWidth: 1200,
                      placeholder:
                          (_, _) => const ColoredBox(
                            color: AppColors.beige,
                            child: Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                      errorWidget:
                          (_, _, _) => const ColoredBox(
                            color: AppColors.beige,
                            child: Center(
                              child: Icon(
                                Icons.image_outlined,
                                size: 64,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ),
                    ),
              ),
              if (product.images.length > 1)
                Positioned(
                  bottom: 14,
                  left: 0,
                  right: 0,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(product.images.length, (index) {
                      final selected = _galleryPage == index;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: selected ? 20 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color:
                              selected
                                  ? AppColors.orange
                                  : Colors.white.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      );
                    }),
                  ),
                ),
              Positioned(
                right: 12,
                top: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.52),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${_galleryPage + 1}/${product.images.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RatingSummary extends StatelessWidget {
  const _RatingSummary({required this.average, required this.count});

  final num average;
  final int count;

  @override
  Widget build(BuildContext context) {
    if (count == 0) {
      return const Text(
        'Aucun avis',
        style: TextStyle(fontSize: 13, color: AppColors.textMuted),
      );
    }
    final a = average.toDouble();
    return Row(
      children: [
        RatingStars(rating: a, size: 16),
        const SizedBox(width: 6),
        Text(
          a.toStringAsFixed(1),
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          count == 1 ? '(1 avis)' : '($count avis)',
          style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
        ),
      ],
    );
  }
}

/// Section complète « Avis clients » : résumé, liste et formulaire conditionné.
class _ReviewSection extends StatelessWidget {
  const _ReviewSection({
    required this.config,
    required this.reviews,
    required this.count,
    required this.average,
    required this.distribution,
    required this.eligible,
    this.eligibilityReason,
    required this.sort,
    required this.myReview,
    required this.error,
    required this.formRating,
    required this.commentCtrl,
    required this.submitting,
    required this.onSortChanged,
    required this.onRatingChanged,
    required this.onRetry,
    required this.onSubmit,
  });

  final _ProductDetailScreenState config;
  final List<ProductReview> reviews;
  final int count;
  final double average;
  final Map<String, int> distribution;
  final bool eligible;
  final String? eligibilityReason;
  final String sort;
  final ProductReview? myReview;
  final String? error;
  final int formRating;
  final TextEditingController commentCtrl;
  final bool submitting;
  final ValueChanged<String?> onSortChanged;
  final ValueChanged<int> onRatingChanged;
  final VoidCallback onRetry;
  final VoidCallback onSubmit;

  String _date(DateTime? d) {
    if (d == null) return '';
    final local = d.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(color: AppColors.beigeDark),
        const SizedBox(height: 16),
        const Text(
          'Avis clients',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        if (error != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Impossible de charger les avis.',
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textMuted,
                ),
              ),
              TextButton(onPressed: onRetry, child: const Text('Réessayer')),
            ],
          )
        else if (reviews.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Aucun avis pour le moment. Soyez le premier !',
              style: TextStyle(fontSize: 14, color: AppColors.textMuted),
            ),
          )
        else ...[
          _RatingSummary(average: average, count: count),
          const SizedBox(height: 12),
          if (count > 0)
            _ReviewBreakdown(distribution: distribution, count: count),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text(
                'Trier :',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: sort,
                items: const [
                  DropdownMenuItem(
                    value: 'recent',
                    child: Text('Les plus récents'),
                  ),
                  DropdownMenuItem(
                    value: 'highest',
                    child: Text('Les mieux notés'),
                  ),
                  DropdownMenuItem(
                    value: 'lowest',
                    child: Text('Les moins bien notés'),
                  ),
                ],
                onChanged: onSortChanged,
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final r in reviews)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.beigeDark.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      RatingStars(rating: r.rating.toDouble(), size: 15),
                      const SizedBox(width: 6),
                      Text(
                        ratingLabel(r.rating),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  if (r.verifiedPurchase)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: VerifiedPurchaseBadge(),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    r.comment?.isNotEmpty == true ? r.comment! : '',
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppColors.textPrimary,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${r.userName}${r.createdAt != null ? ' • ${_date(r.createdAt)}' : ''}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 8),
        if (!eligible)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.orange.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              eligibilityReason?.isNotEmpty == true
                  ? eligibilityReason!
                  : 'Vous pourrez laisser un avis après avoir acheté et reçu ce produit (commande livrée).',
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textMuted,
                height: 1.4,
              ),
            ),
          )
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.beigeDark.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.orange.withValues(alpha: 0.3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  myReview == null ? 'Votre avis' : 'Modifier mon avis',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                RatingStars(
                  rating: formRating.toDouble(),
                  size: 26,
                  tappable: true,
                  onTap: onRatingChanged,
                ),
                if (formRating > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      ratingLabel(formRating),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.orangeDark,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                TextField(
                  controller: commentCtrl,
                  maxLines: 3,
                  minLines: 2,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    hintText: 'Partagez votre expérience avec ce produit…',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(10)),
                    ),
                    contentPadding: EdgeInsets.all(12),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: submitting ? null : onSubmit,
                  child:
                      submitting
                          ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                          : Text(
                            myReview == null
                                ? 'Publier mon avis'
                                : 'Mettre à jour mon avis',
                          ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Répartition des notes sur 5 étoiles (barettes lisibles sur mobile).
class _ReviewBreakdown extends StatelessWidget {
  const _ReviewBreakdown({required this.distribution, required this.count});

  final Map<String, int> distribution;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.beigeDark.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          for (var star = 5; star >= 1; star--)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 34,
                    child: Text(
                      '$star ★',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.orangeDark,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Expanded(
                    child: LinearProgressIndicator(
                      value:
                          count == 0 ? 0 : (distribution['$star'] ?? 0) / count,
                      minHeight: 6,
                      backgroundColor: AppColors.beigeDark,
                      color: AppColors.orange,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 24,
                    child: Text(
                      '${distribution['$star'] ?? 0}',
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
