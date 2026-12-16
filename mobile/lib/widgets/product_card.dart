import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';

class ProductCard extends StatelessWidget {
  const ProductCard({
    super.key,
    required this.product,
    this.onTap,
    this.compact = false,
  });

  final Product product;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(compact ? 20 : 24);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.975, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder:
          (context, value, child) => Opacity(
            opacity: value,
            child: Transform.translate(
              offset: Offset(0, 8 * (1 - value)),
              child: Transform.scale(scale: value, child: child),
            ),
          ),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: AppColors.beigeDark),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          splashColor: AppColors.orange.withValues(alpha: 0.08),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _image(),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    compact ? 10 : 13,
                    compact ? 9 : 12,
                    compact ? 10 : 13,
                    compact ? 8 : 11,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 12 : 14,
                          height: 1.22,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      if (product.hasDiscount) ...[
                        Text(
                          formatXof(product.priceXof),
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: compact ? 10 : 11,
                            color: AppColors.textMuted,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                        const SizedBox(height: 1),
                      ],
                      Text(
                        formatXof(product.priceEligible),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 13 : 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (!compact) ...[
                        const SizedBox(height: 5),
                        Row(
                          children: [
                            const Icon(
                              Icons.inventory_2_outlined,
                              size: 13,
                              color: AppColors.textMuted,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                'Disponible en Côte d\'Ivoire',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      SizedBox(height: compact ? 7 : 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              compact ? 'Découvrir' : 'Voir le produit',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compact ? 11 : 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.orangeDark,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: compact ? 15 : 17,
                            color: AppColors.orangeDark,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _image() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final imageHeight =
            compact
                ? 104.0
                : (constraints.maxWidth * 0.72).clamp(118.0, 190.0).toDouble();
        return SizedBox(
          height: imageHeight,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (product.images.isNotEmpty)
                CachedNetworkImage(
                  imageUrl:
                      product.thumbImages.isNotEmpty
                          ? product.thumbImages.first
                          : product.images.first,
                  fit: BoxFit.cover,
                  memCacheWidth: compact ? 300 : 480,
                  maxWidthDiskCache: compact ? 480 : 800,
                  filterQuality: FilterQuality.medium,
                  placeholder: (context, url) => const _ImageFallback(),
                  errorWidget: (context, url, error) => const _ImageFallback(),
                )
              else
                const _ImageFallback(),
              if (product.isFlashActive ||
                  product.hasDiscount ||
                  product.isPopular)
                Positioned(
                  top: 9,
                  left: 9,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (product.isFlashActive)
                        _ProductBadge(
                          label: 'OFFRE FLASH  −${product.discount}%',
                          color: AppColors.orange,
                        )
                      else if (product.hasDiscount)
                        _ProductBadge(
                          label: '−${product.discount}%',
                          color: AppColors.orange,
                        ),
                      if (!product.isFlashActive && product.isPopular)
                        const _ProductBadge(
                          label: 'POPULAIRE',
                          color: AppColors.textPrimary,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ProductBadge extends StatelessWidget {
  const _ProductBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(9),
        boxShadow: const [
          BoxShadow(
            color: Color(0x16000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.25,
        ),
      ),
    );
  }
}

class _ImageFallback extends StatelessWidget {
  const _ImageFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.beige,
      alignment: Alignment.center,
      child: Container(
        width: 48,
        height: 48,
        decoration: const BoxDecoration(
          color: AppColors.orangeSoft,
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.shopping_bag_outlined,
          size: 23,
          color: AppColors.orangeDark,
        ),
      ),
    );
  }
}
