import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../core/responsive.dart';
import '../models.dart';
import '../theme.dart';

/// « Avis clients » : liste, statistiques, filtres et modération avec motif.
///
/// Les avis ne sont jamais supprimés pour leur note : un avis négatif est
/// conservé et ne peut être que masqué avec un motif explicite.
class ReviewsScreen extends StatefulWidget {
  const ReviewsScreen({super.key});

  @override
  State<ReviewsScreen> createState() => _ReviewsScreenState();
}

/// Filtres applicables localement sur le payload complet (tests inclus).
List<Review> filterReviews(
  List<Review> reviews, {
  String hiddenFilter = 'all',
  bool verifiedOnly = false,
  int? rating,
  String query = '',
}) {
  final needle = query.trim().toLowerCase();
  return reviews.where((r) {
    if (hiddenFilter == 'visible' && r.isHidden) return false;
    if (hiddenFilter == 'hidden' && !r.isHidden) return false;
    if (verifiedOnly && !r.verifiedPurchase) return false;
    if (rating != null && r.rating != rating) return false;
    if (needle.isNotEmpty &&
        !(r.comment ?? '').toLowerCase().contains(needle) &&
        !(r.productName).toLowerCase().contains(needle) &&
        !(r.userName).toLowerCase().contains(needle)) {
      return false;
    }
    return true;
  }).toList();
}

class _ReviewsScreenState extends State<ReviewsScreen>
    with AutoRefresh<ReviewsScreen> {
  static const _fetchTimeout = Duration(seconds: 20);

  ReviewBoard? _board;
  String? _error;
  bool _loading = true;
  bool _fetching = false;
  bool _busy = false;

  String _hiddenFilter = 'all';
  bool _verifiedOnly = false;
  int? _rating;
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (_fetching) return;
    _fetching = true;
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final res = await context.read<ApiClient>().get(
        '/admin/reviews',
        noCache: true,
        timeout: _fetchTimeout,
      );
      final board = ReviewBoard.fromJson(res as Map<String, dynamic>);
      if (!mounted) return;
      setState(() {
        _board = board;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_board == null) _error = '$e';
      });
    } finally {
      _fetching = false;
    }
  }

  @override
  Future<void> onAutoRefresh() => _load(silent: true);

  Future<void> _moderate(Review review, bool hide) async {
    String reason = '';
    if (hide) {
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) => _ReasonDialog(initial: review.hiddenReason ?? ''),
      );
      if (result == null || !mounted) return;
      reason = result.trim();
      if (reason.isEmpty) return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await context.read<ApiClient>().put(
        '/admin/reviews/${review.id}/moderation',
        body: {'is_hidden': hide, 'reason': reason},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(hide ? 'Avis masqué avec motif' : 'Avis rétabli'),
        ),
      );
      await _load(silent: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Avis clients'),
        actions: [
          IconButton(
            tooltip: 'Recharger',
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _board == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _board == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$_error', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _load(),
                child: const Text('Réessayer'),
              ),
            ],
          ),
        ),
      );
    }
    final board = _board!;
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          _StatsStrip(board: board),
          const SizedBox(height: 16),
          _Filters(
            hiddenFilter: _hiddenFilter,
            verifiedOnly: _verifiedOnly,
            rating: _rating,
            searchCtrl: _searchCtrl,
            onHiddenChanged: (v) => setState(() => _hiddenFilter = v),
            onVerifiedChanged: (v) => setState(() => _verifiedOnly = v),
            onRatingChanged: (v) => setState(() => _rating = v),
            onSearchChanged: () => setState(() {}),
          ),
          const SizedBox(height: 8),
          if (board.stats.isNotEmpty) ...[
            const Text(
              'Notes moyennes par produit',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            _ProductStats(stats: board.stats),
            const SizedBox(height: 16),
          ],
          Text(
            'Tous les avis (${board.total})',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          ..._buildReviews(board.reviews),
        ],
      ),
    );
  }

  List<Widget> _buildReviews(List<Review> all) {
    final reviews = filterReviews(
      all,
      hiddenFilter: _hiddenFilter,
      verifiedOnly: _verifiedOnly,
      rating: _rating,
      query: _searchCtrl.text,
    );
    if (reviews.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: Text('Aucun avis pour ces filtres')),
        ),
      ];
    }
    return [
      for (final r in reviews)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _ReviewCard(
            review: r,
            busy: _busy,
            onModerate: () => _moderate(r, !r.isHidden),
          ),
        ),
    ];
  }
}

class _StatsStrip extends StatelessWidget {
  const _StatsStrip({required this.board});

  final ReviewBoard board;

  @override
  Widget build(BuildContext context) {
    final cards = <(String, String, Color)>[
      ('Avis reçus', '${board.total}', AppColors.orange),
      (
        'Note moyenne',
        board.averageAll != null ? board.averageAll!.toStringAsFixed(1) : '—',
        AppColors.success,
      ),
      ('Avis masqués', '${board.hiddenCount}', AppColors.error),
      ('Produits notés', '${board.stats.length}', const Color(0xFF1565C0)),
    ];
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final (label, value, color) in cards)
          SizedBox(
            width: 128,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.beigeLight,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.beigeDark),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.hiddenFilter,
    required this.verifiedOnly,
    required this.rating,
    required this.searchCtrl,
    required this.onHiddenChanged,
    required this.onVerifiedChanged,
    required this.onRatingChanged,
    required this.onSearchChanged,
  });

  final String hiddenFilter;
  final bool verifiedOnly;
  final int? rating;
  final TextEditingController searchCtrl;
  final ValueChanged<String> onHiddenChanged;
  final ValueChanged<bool> onVerifiedChanged;
  final ValueChanged<int?> onRatingChanged;
  final VoidCallback onSearchChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final f in const ['all', 'visible', 'hidden']) ...[
                FilterChip(
                  label: Text(
                    {
                      'all': 'Tous',
                      'visible': 'Visibles',
                      'hidden': 'Masqués',
                    }[f]!,
                  ),
                  selected: hiddenFilter == f,
                  onSelected: (_) => onHiddenChanged(f),
                ),
                const SizedBox(width: 8),
              ],
              FilterChip(
                label: const Text('Achat vérifié'),
                selected: verifiedOnly,
                onSelected: onVerifiedChanged,
              ),
              const SizedBox(width: 8),
              DropdownButton<int?>(
                value: rating,
                hint: const Text('Note'),
                items: const [
                  DropdownMenuItem<int?>(
                    value: null,
                    child: Text('Toutes notes'),
                  ),
                  DropdownMenuItem<int?>(value: 1, child: Text('1 étoile')),
                  DropdownMenuItem<int?>(value: 2, child: Text('2 étoiles')),
                  DropdownMenuItem<int?>(value: 3, child: Text('3 étoiles')),
                  DropdownMenuItem<int?>(value: 4, child: Text('4 étoiles')),
                  DropdownMenuItem<int?>(value: 5, child: Text('5 étoiles')),
                ],
                onChanged: onRatingChanged,
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: searchCtrl,
          onChanged: (_) => onSearchChanged(),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Rechercher un produit, un commentaire, un client',
          ),
        ),
      ],
    );
  }
}

class _ProductStats extends StatelessWidget {
  const _ProductStats({required this.stats});

  final List<ReviewStats> stats;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 136,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: stats.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final s = stats[i];
          return Container(
            width: 190,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.beige,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.beigeDark),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.productName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.star,
                      size: 15,
                      color: AppColors.orangeDark,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      s.average != null ? s.average!.toStringAsFixed(1) : '—',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '(${s.count})',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Text(
                  '1★ ${s.distribution['1'] ?? 0}  ·  3★ ${s.distribution['3'] ?? 0}  ·  5★ ${s.distribution['5'] ?? 0}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.review,
    required this.busy,
    required this.onModerate,
  });

  final Review review;
  final bool busy;
  final VoidCallback onModerate;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.beigeLight,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: review.isHidden ? AppColors.error : AppColors.beigeDark,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  review.productName,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              if (review.isHidden)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'Masqué',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.error,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var i = 1; i <= 5; i++)
                Icon(
                  i <= review.rating ? Icons.star : Icons.star_border,
                  size: 15,
                  color: AppColors.orangeDark,
                ),
              const SizedBox(width: 6),
              Text(
                review.ratingLabel ?? reviewRatingLabel(review.rating),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (review.comment != null && review.comment!.isNotEmpty)
            Text(review.comment!, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                review.userName,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
              if (review.verifiedPurchase)
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.verified_outlined,
                      size: 14,
                      color: AppColors.success,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Achat vérifié',
                      style: TextStyle(fontSize: 11, color: AppColors.success),
                    ),
                  ],
                ),
              if (review.createdAt != null)
                Text(
                  formatDate(review.createdAt),
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
            ],
          ),
          if (review.isHidden && review.hiddenReason != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.beige,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Motif : ${review.hiddenReason}',
                style: const TextStyle(fontSize: 12, color: AppColors.error),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: busy ? null : onModerate,
              icon: Icon(
                review.isHidden
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 16,
              ),
              label: Text(review.isHidden ? 'Rétablir' : 'Masquer avec motif'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Dialogue de masquage : le motif est obligatoire, jamais la note.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.initial});

  final String initial;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ctrl.text = widget.initial;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Masquer cet avis'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Indiquez un motif (injure, publicité, information fausse…). '
            'Une note négative seule n’est pas un motif de masquage.',
            style: TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            maxLines: 3,
            maxLength: 500,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Motif de modération'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed:
              _ctrl.text.trim().isEmpty
                  ? null
                  : () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: const Text('Masquer'),
        ),
      ],
    );
  }
}
