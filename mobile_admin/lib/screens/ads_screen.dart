import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../models.dart';
import '../theme.dart';

/// « Publicités & partenaires » : campagnes, fenêtres de diffusion,
/// bannières, cibles et statistiques réelles (visibilités, clics, CTR).
class AdsScreen extends StatefulWidget {
  const AdsScreen({super.key});

  @override
  State<AdsScreen> createState() => _AdsScreenState();
}

/// Statut lisible d'une campagne à un instant donné (testable).
String adStatus(AdCampaign ad, DateTime now) {
  if (!ad.isActive || !ad.partnerIsActive) return 'Désactivée';
  if (ad.startsAt != null && ad.startsAt!.isAfter(now)) return 'Programmée';
  if (ad.endsAt != null && ad.endsAt!.isBefore(now)) return 'Terminée';
  return 'En cours';
}

Color adStatusColor(String status) {
  switch (status) {
    case 'En cours':
      return AppColors.success;
    case 'Programmée':
      return Colors.blue;
    case 'Terminée':
      return AppColors.textMuted;
    default:
      return AppColors.error;
  }
}

class _AdsScreenState extends State<AdsScreen>
    with SingleTickerProviderStateMixin, AutoRefresh<AdsScreen> {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  AdsBoard? _board;
  List<Map<String, dynamic>> _products = const [];
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    try {
      final api = context.read<ApiClient>();
      final results = await Future.wait([
        api.get('/admin/ads', noCache: true),
        api.get('/admin/products', noCache: true).catchError((_) => []),
      ]);
      final board = AdsBoard.fromJson(results[0] as Map<String, dynamic>);
      final products = (results[1] as List)
          .map((p) => p as Map<String, dynamic>)
          .toList();
      if (!mounted) return;
      setState(() {
        _board = board;
        _products = products;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_board == null) _error = '$e';
      });
    }
  }

  @override
  Future<void> onAutoRefresh() => _load(silent: true);

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _load(silent: true);
      if (mounted && success.isNotEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmDelete(String title) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer $title ?'),
        content: const Text('Cette action est définitive.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final board = _board;
    if (board == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Publicités & partenaires')),
        body: Center(
          child: _error != null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Impossible de charger les publicités : $_error'),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _load,
                        child: const Text('Réessayer'),
                      ),
                    ],
                  ),
                )
              : const CircularProgressIndicator(),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Publicités & partenaires'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Campagnes', icon: Icon(Icons.campaign_outlined)),
            Tab(text: 'Partenaires', icon: Icon(Icons.handshake_outlined)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy
            ? null
            : () async {
                if (_tabs.index == 0) {
                  await _showAdDialog(null);
                } else {
                  await _showPartnerDialog(null);
                }
              },
        icon: const Icon(Icons.add),
        label: Text(_tabs.index == 0 ? 'Nouvelle publicité' : 'Nouveau partenaire'),
      ),
      body: RefreshIndicator(
              onRefresh: _load,
              child: TabBarView(
                controller: _tabs,
                children: [
                  _CampaignsTab(
                    board: board,
                    busy: _busy,
                    onEdit: (ad) => _showAdDialog(ad),
                    onToggle: (ad, active) => _run(() async {
                      await context.read<ApiClient>().put(
                            '/admin/ads/${ad.id}',
                            body: {...ad.toJson(), 'is_active': active},
                          );
                    }, active ? 'Publicité activée' : 'Publicité désactivée'),
                    onDelete: (ad) async {
                      if (!(await _confirmDelete('la publicité « ${ad.title} »'))) return;
                      await _run(() async {
                        await context.read<ApiClient>().delete('/admin/ads/${ad.id}');
                      }, 'Publicité supprimée');
                    },
                  ),
                  _PartnersTab(
                    board: board,
                    busy: _busy,
                    onEdit: (p) => _showPartnerDialog(p),
                    onDelete: (p) async {
                      if (!(await _confirmDelete('le partenaire « ${p.name} »'))) return;
                      await _run(() async {
                        await context.read<ApiClient>().delete('/admin/partners/${p.id}');
                      }, 'Partenaire supprimé');
                    },
                  ),
                ],
              ),
            ),
    );
  }

  Future<void> _showPartnerDialog(AdPartner? partner) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _PartnerDialog(partner: partner, busy: _busy),
    );
    if (result != true || !mounted) return;
    // Le dialogue a déjà enregistré via l'API.
    await _load(silent: true);
  }

  Future<void> _showAdDialog(AdCampaign? ad) async {
    final data = _board;
    if (data == null || data.partners.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Créez d’abord un partenaire avant d’ajouter une publicité.'),
        ),
      );
      _tabs.animateTo(1);
      return;
    }
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _AdDialog(
        ad: ad,
        partners: data.partners,
        products: _products,
        busy: _busy,
      ),
    );
    if (result != true || !mounted) return;
    await _load(silent: true);
  }
}

class _CampaignsTab extends StatelessWidget {
  const _CampaignsTab({
    required this.board,
    required this.busy,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
  });

  final AdsBoard board;
  final bool busy;
  final ValueChanged<AdCampaign> onEdit;
  final Future<void> Function(AdCampaign, bool) onToggle;
  final Future<void> Function(AdCampaign) onDelete;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        _KpiRow(board: board),
        const SizedBox(height: 16),
        if (board.ads.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Aucune campagne publicitaire. Ajoutez un partenaire puis une publicité '
                'pour diffusez vos offres sur l’accueil client.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          ...board.ads.map(
            (ad) => _CampaignCard(
              ad: ad,
              status: adStatus(ad, now),
              busy: busy,
              onEdit: () => onEdit(ad),
              onToggle: (v) => onToggle(ad, v),
              onDelete: () => onDelete(ad),
            ),
          ),
      ],
    );
  }
}

class _KpiRow extends StatelessWidget {
  const _KpiRow({required this.board});

  final AdsBoard board;

  @override
  Widget build(BuildContext context) {
    final items = [
      ('Actives', '${board.activeCampaigns}/${board.totalCampaigns}'),
      ('Partenaires', '${board.totalPartners}'),
      ('Visibilités', '${board.totalViews}'),
      ('Clics', '${board.totalClicks} · ${board.ctr.toStringAsFixed(1)}%'),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth < 500
            ? 2
            : constraints.maxWidth < 900
            ? 4
            : 4;
        return GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: cols == 2 ? 1.5 : 1.65,
          children: [
            for (final item in items)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _CampaignCard extends StatelessWidget {
  const _CampaignCard({
    required this.ad,
    required this.status,
    required this.busy,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
  });

  final AdCampaign ad;
  final String status;
  final bool busy;
  final VoidCallback onEdit;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final image = ApiClient.resolveMediaUrl(ad.imageUrl, ApiClient.baseUrl);
    final period = [
      if (ad.startsAt != null) 'Début ${_fmt(ad.startsAt)}',
      if (ad.endsAt != null) 'Fin ${_fmt(ad.endsAt)}',
    ].join('  •  ');
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 680;
            final thumb = ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: wide ? 150 : double.infinity,
                height: wide ? 96 : 130,
                child: Image.network(
                  image,
                  fit: BoxFit.cover,
                  loadingBuilder: (_, child, progress) => progress == null
                      ? child
                      : Container(color: AppColors.beigeDark),
                  errorBuilder: (_, _, _) => Container(
                    color: AppColors.orangeSoft,
                    child: const Icon(Icons.image_outlined,
                        color: AppColors.orangeDark),
                  ),
                ),
              ),
            );
            final info = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        ad.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: adStatusColor(status).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        status,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: adStatusColor(status),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${ad.partnerName} • ${ad.targetType == 'product'
                      ? 'Produit #${ad.targetProductId}'
                      : ad.targetType == 'url' ? 'Lien externe' : 'Sans lien'}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
                if (period.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    period,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 14,
                  children: [
                    _Stat('Visibilités', '${ad.stats.views}'),
                    _Stat('Clics', '${ad.stats.clicks}'),
                    _Stat('CTR', '${ad.stats.ctr.toStringAsFixed(1)}%'),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Text('Diffuser', style: TextStyle(fontSize: 12)),
                    Switch(
                      value: ad.isActive,
                      onChanged: busy ? null : onToggle,
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: busy ? null : onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      tooltip: 'Modifier la publicité',
                    ),
                    IconButton(
                      onPressed: busy ? null : onDelete,
                      icon: const Icon(Icons.delete_outline,
                          color: AppColors.error),
                      tooltip: 'Supprimer',
                    ),
                  ],
                ),
              ],
            );
            return wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      thumb,
                      const SizedBox(width: 14),
                      Expanded(child: info),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [thumb, const SizedBox(height: 10), info],
                  );
          },
        ),
      ),
    );
  }

  static String _fmt(DateTime? d) =>
      d == null ? '' : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
        Text(value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
      ],
    );
  }
}

class _PartnersTab extends StatelessWidget {
  const _PartnersTab({
    required this.board,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
  });

  final AdsBoard board;
  final bool busy;
  final ValueChanged<AdPartner> onEdit;
  final Future<void> Function(AdPartner) onDelete;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        if (board.partners.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Aucun partenaire enregistré.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          ...board.partners.map(
            (p) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: AppColors.orangeSoft,
                  child: Text(
                    p.name.isEmpty ? '?' : p.name[0].toUpperCase(),
                    style: const TextStyle(
                      color: AppColors.orangeDark,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                title: Text(
                  p.name,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  [
                    if (p.contactName != null) p.contactName!,
                    if (p.contactPhone != null) p.contactPhone!,
                    if (p.contactEmail != null) p.contactEmail!,
                    p.isActive ? 'Actif' : 'Inactif',
                  ].join(' • '),
                ),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      onPressed: busy ? null : () => onEdit(p),
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: 'Modifier',
                    ),
                    IconButton(
                      onPressed: busy ? null : () => onDelete(p),
                      icon: const Icon(Icons.delete_outline,
                          color: AppColors.error),
                      tooltip: 'Supprimer',
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Formulaire partenaire (création / modification).
class _PartnerDialog extends StatefulWidget {
  const _PartnerDialog({this.partner, required this.busy});

  final AdPartner? partner;
  final bool busy;

  @override
  State<_PartnerDialog> createState() => _PartnerDialogState();
}

class _PartnerDialogState extends State<_PartnerDialog> {
  late final TextEditingController _name;
  late final TextEditingController _contact;
  late final TextEditingController _phone;
  late final TextEditingController _email;
  late final TextEditingController _website;
  late final TextEditingController _notes;
  late bool _active;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final p = widget.partner;
    _name = TextEditingController(text: p?.name ?? '');
    _contact = TextEditingController(text: p?.contactName ?? '');
    _phone = TextEditingController(text: p?.contactPhone ?? '');
    _email = TextEditingController(text: p?.contactEmail ?? '');
    _website = TextEditingController(text: p?.website ?? '');
    _notes = TextEditingController(text: p?.notes ?? '');
    _active = p?.isActive ?? true;
  }

  @override
  void dispose() {
    for (final c in [_name, _contact, _phone, _email, _website, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().length < 2) {
      setState(() => _error = 'Le nom du partenaire est requis (2 caractères min.).');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = {
      'name': _name.text.trim(),
      'contact_name': _contact.text.trim().isEmpty ? null : _contact.text.trim(),
      'contact_phone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
      'contact_email': _email.text.trim().isEmpty ? null : _email.text.trim(),
      'website': _website.text.trim().isEmpty ? null : _website.text.trim(),
      'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      'is_active': _active,
    };
    try {
      final api = context.read<ApiClient>();
      if (widget.partner == null) {
        await api.post('/admin/partners', body: body);
      } else {
        await api.put('/admin/partners/${widget.partner!.id}', body: body);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _saving = false; _error = '$e'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.partner == null ? 'Nouveau partenaire' : 'Modifier le partenaire'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _field(_name, 'Nom du partenaire *'),
              _field(_contact, 'Nom du contact'),
              _field(_phone, 'Téléphone'),
              _field(_email, 'E-mail'),
              _field(_website, 'Site web (https://…)'),
              _field(_notes, 'Notes internes'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Partenaire actif'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
              if (_error != null)
                Text(_error!, style: const TextStyle(color: AppColors.error)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _saving || widget.busy ? null : _save,
          child: _saving
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Enregistrer'),
        ),
      ],
    );
  }
}

/// Formulaire campagne publicitaire (image, dates, cible, activation).
class _AdDialog extends StatefulWidget {
  const _AdDialog({
    this.ad,
    required this.partners,
    required this.products,
    required this.busy,
  });

  final AdCampaign? ad;
  final List<AdPartner> partners;
  final List<Map<String, dynamic>> products;
  final bool busy;

  @override
  State<_AdDialog> createState() => _AdDialogState();
}

class _AdDialogState extends State<_AdDialog> {
  late int _partnerId;
  late final TextEditingController _title;
  late final TextEditingController _subtitle;
  late final TextEditingController _cta;
  late final TextEditingController _targetUrl;
  late String _targetType;
  int? _targetProductId;
  late String _imageUrl;
  DateTime? _startsAt;
  DateTime? _endsAt;
  late bool _active;
  late int _sortOrder;
  bool _uploading = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final ad = widget.ad;
    _partnerId = ad?.partnerId ?? widget.partners.first.id;
    _title = TextEditingController(text: ad?.title ?? '');
    _subtitle = TextEditingController(text: ad?.subtitle ?? '');
    _cta = TextEditingController(text: ad?.ctaLabel ?? 'Voir l’offre');
    _targetUrl = TextEditingController(text: ad?.targetUrl ?? '');
    _targetType = ad?.targetType ?? 'none';
    _targetProductId = ad?.targetProductId;
    _imageUrl = ad?.imageUrl ?? '';
    _startsAt = ad?.startsAt;
    _endsAt = ad?.endsAt;
    _active = ad?.isActive ?? true;
    _sortOrder = ad?.sortOrder ?? 0;
  }

  @override
  void dispose() {
    _title.dispose();
    _subtitle.dispose();
    _cta.dispose();
    _targetUrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    setState(() { _uploading = true; _error = null; });
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 88,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final api = context.read<ApiClient>();
      final res = await api.uploadImage(
            bytes,
            filename: picked.name,
          );
      if (!mounted) return;
      setState(() => _imageUrl = (res['url'] ?? '').toString());
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<DateTime?> _pickDate(DateTime? initial) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
    );
    if (picked == null) return null;
    if (!context.mounted) return null;
    final time = await showTimePicker(
      // ignore: use_build_context_synchronously
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial ?? now),
    );
    return DateTime(
      picked.year,
      picked.month,
      picked.day,
      time?.hour ?? 0,
      time?.minute ?? 0,
    );
  }

  Future<void> _save() async {
    if (_title.text.trim().length < 2) {
      setState(() => _error = 'Le titre est requis (2 caractères min.).');
      return;
    }
    if (_imageUrl.trim().isEmpty) {
      setState(() => _error = 'Ajoutez une image promotionnelle.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    final body = {
      'partner_id': _partnerId,
      'title': _title.text.trim(),
      'subtitle': _subtitle.text.trim().isEmpty ? null : _subtitle.text.trim(),
      'image_url': _imageUrl.trim(),
      'cta_label': _cta.text.trim().isEmpty ? 'Voir l’offre' : _cta.text.trim(),
      'target_type': _targetType,
      'target_product_id': _targetType == 'product' ? _targetProductId : null,
      'target_url': _targetType == 'url' ? _targetUrl.text.trim() : null,
      'starts_at': _startsAt?.toUtc().toIso8601String(),
      'ends_at': _endsAt?.toUtc().toIso8601String(),
      'is_active': _active,
      'sort_order': _sortOrder,
    };
    try {
      final api = context.read<ApiClient>();
      if (widget.ad == null) {
        await api.post('/admin/ads', body: body);
      } else {
        await api.put('/admin/ads/${widget.ad!.id}', body: body);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _saving = false; _error = '$e'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.ad == null
          ? 'Nouvelle publicité'
          : 'Modifier la publicité'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: _partnerId,
                decoration: const InputDecoration(labelText: 'Partenaire *'),
                items: widget.partners
                    .map((p) => DropdownMenuItem<int>(
                          value: p.id,
                          child: Text(p.name),
                        ))
                    .toList(),
                onChanged: (v) => setState(() => _partnerId = v!),
              ),
              const SizedBox(height: 10),
              _field(_title, 'Titre de l’offre *'),
              _field(_subtitle, 'Sous-titre'),
              const SizedBox(height: 10),
              _ImagePickerRow(
                imageUrl: _imageUrl,
                uploading: _uploading,
                onPick: _pickImage,
              ),
              const SizedBox(height: 10),
              _field(_cta, 'Libellé du bouton'),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _targetType,
                decoration: const InputDecoration(labelText: 'Cible au clic'),
                items: const [
                  DropdownMenuItem(value: 'none', child: Text('Aucune')),
                  DropdownMenuItem(value: 'product', child: Text('Fiche produit')),
                  DropdownMenuItem(value: 'url', child: Text('Lien externe')),
                ],
                onChanged: (v) => setState(() => _targetType = v!),
              ),
              if (_targetType == 'product') ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<int?>(
                  initialValue: _targetProductId,
                  decoration: const InputDecoration(labelText: 'Produit'),
                  items: widget.products
                      .map((p) => DropdownMenuItem<int?>(
                            value: p['id'] as int,
                            child: Text((p['name'] ?? '').toString()),
                          ))
                      .toList(),
                  onChanged: (v) => setState(() => _targetProductId = v),
                ),
              ],
              if (_targetType == 'url') ...[
                const SizedBox(height: 10),
                _field(_targetUrl, 'URL https://…'),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _DateButton(
                      label: 'Début',
                      date: _startsAt,
                      onPick: () async {
                        final picked = await _pickDate(_startsAt);
                        if (mounted) setState(() => _startsAt = picked);
                      },
                      onClear: () => setState(() => _startsAt = null),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DateButton(
                      label: 'Fin',
                      date: _endsAt,
                      onPick: () async {
                        final picked = await _pickDate(_endsAt);
                        if (mounted) setState(() => _endsAt = picked);
                      },
                      onClear: () => setState(() => _endsAt = null),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('Priorité d’affichage'),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 70,
                    child: TextFormField(
                      initialValue: '$_sortOrder',
                      keyboardType: TextInputType.number,
                      onChanged: (v) =>
                          _sortOrder = int.tryParse(v.trim()) ?? 0,
                    ),
                  ),
                  const Spacer(),
                  const Text('Active'),
                  Switch(
                    value: _active,
                    onChanged: (v) => setState(() => _active = v),
                  ),
                ],
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: AppColors.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _saving || _uploading || widget.busy ? null : _save,
          child: _saving
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Enregistrer'),
        ),
      ],
    );
  }
}

Widget _field(TextEditingController controller, String label) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
        ),
        maxLines: label.contains('Notes') ? 2 : 1,
      ),
    );

class _ImagePickerRow extends StatelessWidget {
  const _ImagePickerRow({
    required this.imageUrl,
    required this.uploading,
    required this.onPick,
  });

  final String imageUrl;
  final bool uploading;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final url = ApiClient.resolveMediaUrl(imageUrl, ApiClient.baseUrl);
    return Row(
      children: [
        Container(
          width: 96,
          height: 60,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.beigeDark,
            borderRadius: BorderRadius.circular(10),
          ),
          child: imageUrl.isNotEmpty
              ? Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined),
                )
              : const Icon(Icons.image_outlined, color: AppColors.textMuted),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: uploading ? null : onPick,
            icon: uploading
                ? const SizedBox(
                    height: 14,
                    width: 14,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.upload_outlined),
            label: Text(imageUrl.isEmpty
                ? 'Choisir une bannière'
                : 'Changer la bannière'),
          ),
        ),
      ],
    );
  }
}

class _DateButton extends StatelessWidget {
  const _DateButton({
    required this.label,
    required this.date,
    required this.onPick,
    required this.onClear,
  });

  final String label;
  final DateTime? date;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              date == null
                  ? 'Non définie'
                  : '${date!.day.toString().padLeft(2, '0')}/${date!.month.toString().padLeft(2, '0')}/${date!.year}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
            onPressed: onPick,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
          if (date != null)
            IconButton(
              icon: const Icon(Icons.close, size: 16),
              onPressed: onClear,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
        ],
      ),
    );
  }
}
