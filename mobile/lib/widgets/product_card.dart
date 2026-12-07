import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';

class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.product, this.onTap, this.compact = false});

  final Product product;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.beigeLight,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.beigeDark, width: 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _image(),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(product.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    if (product.hasDiscount) ...[
                      Text(formatXof(product.priceXof),
                          style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textMuted,
                              decoration: TextDecoration.lineThrough)),
                      Text(formatXof(product.priceEligible),
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.orangeDark)),
                    ] else
                      Text(formatXof(product.priceXof),
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary)),
                    const Spacer(),
                    if (!compact) ...[
                      Row(children: [
                        const Icon(Icons.schedule,
                            size: 12, color: AppColors.textMuted),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(product.deliveryDelayText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.textMuted)),
                        ),
                      ]),
                      const SizedBox(height: 6),
                    ] else
                      const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      height: compact ? 26 : 32,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: Size(0, compact ? 26 : 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          textStyle: TextStyle(
                              fontSize: compact ? 11 : 13,
                              fontWeight: FontWeight.w700),
                        ),
                        onPressed: onTap,
                        child: const Text('Achetez'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _image() {
    return SizedBox(
      height: compact ? 80 : 118,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (product.images.isNotEmpty)
            CachedNetworkImage(
              imageUrl: product.thumbImages.isNotEmpty
                  ? product.thumbImages.first
                  : product.images.first,
              fit: BoxFit.cover,
              memCacheWidth: 280,
              maxWidthDiskCache: 560,
              filterQuality: FilterQuality.low,
              placeholder: (context, url) => const _ImageFallback(),
              errorWidget: (context, url, error) => const _ImageFallback(),
            )
          else
            const _ImageFallback(),
          if (product.isFlashActive)
            Positioned(
              left: 6,
              top: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                    color: AppColors.orange, borderRadius: BorderRadius.circular(6)),
                child: Text('-${product.discount}%',
                    style: const TextStyle(
                        color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
              ),
            ),
          if (product.isPopular)
            Positioned(
              right: 6,
              top: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(6)),
                child: const Text('POPULAIRE',
                    style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w700)),
              ),
            ),
        ],
      ),
    );
  }
}

class _ImageFallback extends StatelessWidget {
  const _ImageFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.beigeDark.withValues(alpha: 0.4),
      child: const Center(
        child: Icon(Icons.image_outlined, size: 42, color: AppColors.textMuted),
      ),
    );
  }
}