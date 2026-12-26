import 'dart:async';
import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/responsive.dart';
import '../models.dart';
import '../theme.dart';

/// Emplacement publicitaire dédié aux partenaires sur la page d'accueil.
///
/// - Carrousel à défilement automatique (5 s) + navigation manuelle.
/// - Chaque emplacement est clairement identifié « Publicité ».
/// - Visibilités et clics sont remontés au serveur (dédupliqués par visiteur/jour).
class PartnerAdsCarousel extends StatefulWidget {
  const PartnerAdsCarousel({
    super.key,
    required this.ads,
    required this.onOpen,
    this.autoPlay = true,
  });

  final List<AdCampaign> ads;
  final ValueChanged<AdCampaign> onOpen;
  final bool autoPlay;

  @override
  State<PartnerAdsCarousel> createState() => _PartnerAdsCarouselState();
}

class _PartnerAdsCarouselState extends State<PartnerAdsCarousel>
    with WidgetsBindingObserver {
  static const _interval = Duration(seconds: 5);

  final PageController _controller = PageController();
  final Set<int> _recordedViews = {};
  final String _visitorKey =
      'av-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(100000)}';
  Timer? _timer;
  int _page = 0;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startAutoPlay();
    WidgetsBinding.instance.addPostFrameCallback((_) => _markView(0));
  }

  @override
  void didUpdateWidget(PartnerAdsCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ads.length != oldWidget.ads.length ||
        widget.ads.first.id != oldWidget.ads.first.id) {
      _recordedViews.clear();
      _page = 0;
      _startAutoPlay();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    if (_appActive) {
      _startAutoPlay();
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _startAutoPlay() {
    _timer?.cancel();
    if (!widget.autoPlay || !mounted || widget.ads.length < 2 || !_appActive) {
      return;
    }
    _timer = Timer.periodic(_interval, (_) => _next());
  }

  void _goTo(int index) {
    if (widget.ads.isEmpty || !mounted) return;
    final target = index % widget.ads.length;
    _controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
    _page = target;
    _markView(target);
    _startAutoPlay(); // le défilement manuel relance le délai
    if (mounted) setState(() {});
  }

  void _next() => _goTo(_page + 1);
  void _previous() => _goTo(_page - 1);

  Future<void> _record(AdCampaign ad, String event) async {
    try {
      await context.read<ApiClient>().post(
            '/ads/${ad.id}/$event',
            body: {'visitor_key': _visitorKey},
            auth: false,
          );
    } catch (_) {
      // Les statistiques ne doivent jamais bloquer la consultation des offres.
    }
  }

  void _markView(int index) {
    if (index < 0 || index >= widget.ads.length) return;
    final ad = widget.ads[index];
    if (_recordedViews.add(ad.id)) {
      _record(ad, 'view');
    }
  }

  void _open(AdCampaign ad) {
    _record(ad, 'click');
    widget.onOpen(ad);
  }

  @override
  Widget build(BuildContext context) {
    final ads = widget.ads;
    if (ads.isEmpty) return const SizedBox.shrink();
    final current = ads[_page.clamp(0, ads.length - 1)];

    return CenteredWidth(
      maxWidth: 1440,
      expandHeight: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.campaign_outlined,
                    size: 15,
                    color: AppColors.orangeDark,
                  ),
                  const SizedBox(width: 6),
                  const Flexible(
                    child: Text(
                      'Offres de nos partenaires',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.beigeDark.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'PUBLICITÉ',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final height =
                    (constraints.maxWidth * 0.34).clamp(146.0, 210.0).toDouble();
                return SizedBox(
                  height: height,
                  child: Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: PageView.builder(
                          controller: _controller,
                          itemCount: ads.length,
                          onPageChanged: (page) {
                            if (!mounted) return;
                            setState(() => _page = page);
                            _markView(page);
                            _startAutoPlay();
                          },
                          itemBuilder: (context, index) =>
                              _AdSlide(
                                ad: ads[index],
                                onTap: () => _open(ads[index]),
                              ),
                        ),
                      ),
                      if (ads.length > 1) ...[
                        Positioned(
                          left: 8,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _NavArrow(
                              icon: Icons.chevron_left,
                              onTap: _previous,
                            ),
                          ),
                        ),
                        Positioned(
                          right: 8,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _NavArrow(
                              icon: Icons.chevron_right,
                              onTap: _next,
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 10,
                          left: 0,
                          right: 0,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: List.generate(ads.length, (i) {
                              final selected = i == _page;
                              return GestureDetector(
                                onTap: () => _goTo(i),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 3),
                                  width: selected ? 18 : 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? AppColors.orange
                                        : Colors.white.withValues(alpha: 0.75),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '${current.partnerName} • Publicité partenaire',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textMuted,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AdSlide extends StatelessWidget {
  const _AdSlide({required this.ad, required this.onTap});

  final AdCampaign ad;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF2A2419),
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CachedNetworkImage(
              imageUrl: ad.imageUrl,
              fit: BoxFit.cover,
              memCacheWidth: 900,
              placeholder: (_, _) => Container(color: AppColors.beige),
              errorWidget: (_, _, _) => Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppColors.orangeDark, AppColors.orange],
                  ),
                ),
                child: const Icon(
                  Icons.campaign_outlined,
                  size: 48,
                  color: Colors.white,
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerRight,
                  end: Alignment.centerLeft,
                  colors: [Color(0xD9000000), Color(0x66000000), Color(0x11000000)],
                ),
              ),
            ),
            Positioned(
              top: 10,
              left: 12,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'PUBLICITÉ',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 14,
              bottom: 22,
              left: 44,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    ad.partnerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    ad.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                    ),
                  ),
                  if (ad.subtitle != null && ad.subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      ad.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.orange,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      ad.ctaLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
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

class _NavArrow extends StatelessWidget {
  const _NavArrow({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.42),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}
