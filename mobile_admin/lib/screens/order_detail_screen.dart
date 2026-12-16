import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../core/external_links.dart';
import '../models.dart';
import '../theme.dart';
import '../whatsapp.dart';

class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({super.key, required this.orderId});

  final int orderId;

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen>
    with AutoRefresh<OrderDetailScreen> {
  static const _fetchTimeout = Duration(seconds: 20);

  late Future<OrderInfo> _future;
  String? _fingerprint;

  /// Incrémenté à chaque rechargement manuel : une réponse automatique
  /// partie avant une action (statut, paiement, expédition) est ignorée.
  int _manualReloads = 0;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<dynamic> _fetchRaw() => context.read<ApiClient>().get(
    '/admin/orders/${widget.orderId}',
    noCache: true,
    timeout: _fetchTimeout,
  );

  Future<OrderInfo> _load() async {
    final res = await _fetchRaw();
    _fingerprint = jsonEncode(res);
    return OrderInfo.fromJson((res as Map).cast<String, dynamic>());
  }

  /// L'admin est en train de saisir du texte : on ne remplace surtout pas
  /// le contenu sous ses doigts.
  bool get _typing {
    final focus = FocusManager.instance.primaryFocus;
    return focus != null && focus.context?.widget is EditableText;
  }

  /// Recharge le détail en arrière-plan (statuts, paiements, expédition
  /// modifiés depuis un autre appareil) sans clignotement.
  @override
  Future<void> onAutoRefresh() async {
    if (_typing) return;
    final guard = _manualReloads;
    final res = await _fetchRaw();
    if (!mounted || guard != _manualReloads) return;
    final fingerprint = jsonEncode(res);
    if (fingerprint == _fingerprint) return;
    _fingerprint = fingerprint;
    setState(
      () =>
          _future = Future.value(
            OrderInfo.fromJson((res as Map).cast<String, dynamic>()),
          ),
    );
  }

  Future<void> _reload() {
    _manualReloads++;
    final future = _load();
    setState(() => _future = future);
    return future.then<void>((_) {}, onError: (_) {});
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _save(OrderInfo order, String newStatus, String? note) async {
    try {
      final body = <String, dynamic>{'status': newStatus};
      if (note != null && note.isNotEmpty) body['note'] = note;
      await context.read<ApiClient>().put(
        '/admin/orders/${order.id}/status',
        body: body,
      );
      _reload();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _saveTracking(
    OrderInfo order,
    String newStatus,
    String? note,
  ) async {
    try {
      final body = <String, dynamic>{'status': newStatus};
      if (note != null && note.isNotEmpty) body['note'] = note;
      await context.read<ApiClient>().put(
        '/admin/orders/${order.id}/tracking',
        body: body,
      );
      _reload();
      _snack('Suivi client mis à jour');
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _advanceTracking(OrderInfo order) async {
    final next = nextTrackingStatus(order.trackingStatus);
    if (next == null) {
      _snack('Le colis est déjà à la dernière étape');
      return;
    }
    await _saveTracking(order, next, null);
  }

  Future<void> _confirmPayment(Payment p) async {
    try {
      await context.read<ApiClient>().post('/admin/payments/${p.id}/confirm');
      _reload();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _rejectPayment(Payment p) async {
    try {
      await context.read<ApiClient>().post('/admin/payments/${p.id}/reject');
      _reload();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<bool> _saveShipment(
    OrderInfo order,
    int companyId,
    String pickupCode,
    String? note,
  ) async {
    try {
      final body = <String, dynamic>{
        'company_id': companyId,
        'pickup_code': pickupCode,
      };
      if (note != null && note.isNotEmpty) body['note'] = note;
      await context.read<ApiClient>().put(
        '/admin/orders/${order.id}/shipment',
        body: body,
      );
      _reload();
      _snack('Expédition enregistrée avec le code fourni par la compagnie');
      return true;
    } catch (e) {
      _snack('$e');
      return false;
    }
  }

  Future<void> _sendTransportReceipt(OrderInfo order) async {
    final company = (order.company?.name ?? '').trim();
    final pickupCode = (order.pickupCode ?? '').trim();
    if (company.isEmpty || pickupCode.isEmpty) {
      _snack(
        'Enregistrez d\'abord l\'expédition (compagnie + code fourni par elle)',
      );
      return;
    }
    final rawNumber = order.user?.whatsappNumber ?? order.user?.phone;
    final number = normalizeWhatsAppNumber(rawNumber);
    if (number.isEmpty) {
      _snack('Aucun numéro WhatsApp pour ce client');
      return;
    }

    final api = context.read<ApiClient>();
    await loadPlaceNames(api);
    if (!mounted) return;
    final message = buildTransportReceiptMessage(
      clientName: order.user?.fullName ?? '',
      orderCode: order.code,
      company: company,
      pickupCode: pickupCode,
      city: cityName(order.cityId),
    );

    final ctrl = TextEditingController(text: message);
    final send = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Envoyer le reçu au client'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'À : ${order.user?.fullName ?? 'Client'} — wa.me/$number',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  maxLines: 10,
                  minLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'Reçu de transport',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Envoyer'),
              ),
            ],
          ),
    );
    if (send != true || !mounted) return;
    final finalMessage = ctrl.text.trim().isEmpty ? message : ctrl.text.trim();
    await openExternal(
      'https://wa.me/$number?text=${Uri.encodeComponent(finalMessage)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Détail de la commande')),
      body: FutureBuilder<OrderInfo>(
        future: _future,
        builder: (context, snap) {
          // Pendant un rechargement, on garde le détail déjà affiché.
          if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${snap.error}'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _reload,
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            );
          }
          final o = snap.data!;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _PaidOrderSummaryCard(
                order: o,
                onConfirm: _confirmPayment,
                onReject: _rejectPayment,
              ),
              Text(
                o.code,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Passée le ${formatDate(o.createdAt)}',
                style: const TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 16),
              _section('Client', [
                _row(Icons.person_outline, o.user?.fullName ?? '—'),
                if (o.user?.phone != null)
                  _row(Icons.phone_outlined, o.user!.phone!),
                if (o.user?.email != null)
                  _row(Icons.mail_outline, o.user!.email!),
              ]),
              _section('Article(s)', [
                ...o.items.map(
                  (it) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${it.quantity} × ${it.productName}'
                            '${it.sizeLabel != null ? ' (${it.sizeLabel})' : ''}'
                            '${it.colorLabel != null ? ' — ${it.colorLabel}' : ''}',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        Text(
                          formatXof(it.lineTotalXof),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 14),
                _totalRow('Total produits', o.totalProductXof),
                if (o.shippingFeeXof != null)
                  _totalRow(
                    'Transport enregistré (historique)',
                    o.shippingFeeXof,
                  ),
              ]),
              _section('Paiements', [
                if (o.payments.isEmpty)
                  const Text(
                    'Aucun paiement enregistré',
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                ...o.payments.map(
                  (p) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${p.type == 'product' ? 'Produit' : 'Transport (historique)'} · ${p.method == 'orange_money' ? 'Orange Money' : 'Wave'}',
                                style: const TextStyle(fontSize: 13),
                              ),
                              if (p.operatorTransactionId != null)
                                Text(
                                  'Code client : ${p.operatorTransactionId}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Text(
                          formatXof(p.amountXof),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (p.status == 'pending' && p.type == 'product')
                          TextButton(
                            onPressed: () => _confirmPayment(p),
                            child: const Text('Confirmer'),
                          )
                        else if (p.type == 'shipping')
                          const Text(
                            'Historique · réglé à la compagnie',
                            style: TextStyle(fontSize: 11),
                          )
                        else
                          Icon(
                            p.status == 'success'
                                ? Icons.check_circle
                                : Icons.pending_outlined,
                            color:
                                p.status == 'success'
                                    ? Colors.green
                                    : AppColors.textMuted,
                            size: 20,
                          ),
                      ],
                    ),
                  ),
                ),
              ]),
              _section('Expédition et reçu de transport', [
                const Text(
                  'La compagnie partenaire génère elle-même le code de '
                  'récupération. Saisissez ici le code exact qu\'elle vous a '
                  'communiqué : AngeValencia ne le crée jamais et ne le '
                  'modifie pas.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 10),
                if (o.hasTransportReceipt) ...[
                  _TransportReceiptPreview(order: o),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _sendTransportReceipt(o),
                      icon: const Icon(Icons.chat_outlined),
                      label: const Text('Envoyer le reçu au client (WhatsApp)'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Divider(height: 1),
                  const SizedBox(height: 14),
                ],
                ShipmentEditor(
                  order: o,
                  onSave:
                      (companyId, pickupCode, note) =>
                          _saveShipment(o, companyId, pickupCode, note),
                ),
              ]),
              _section('Suivi de la commande (client)', [
                TrackingEditor(
                  order: o,
                  onAdvance: () => _advanceTracking(o),
                  onSave: (status, note) => _saveTracking(o, status, note),
                ),
              ]),
              _section('Historique du suivi (interne)', [
                if (o.trackingHistory.isEmpty)
                  const Text(
                    'Aucun changement enregistré',
                    style: TextStyle(color: AppColors.textMuted),
                  )
                else
                  ...o.trackingHistory.reversed.map(
                    (event) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.history,
                            size: 17,
                            color: AppColors.orange,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  trackingLabel(event.status),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (event.note != null &&
                                    event.note!.trim().isNotEmpty)
                                  Text(
                                    event.note!,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                Text(
                                  [
                                    if (event.changedAt != null)
                                      formatDate(event.changedAt),
                                    if (event.changedByName != null)
                                      event.changedByName!,
                                  ].join(' · '),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ]),
              _section('Statut de commande', [
                const Text(
                  'Section existante pour le transport et le paiement. '
                  'Le suivi client ci-dessus est indépendant.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 10),
                StatusEditor(
                  order: o,
                  onSave: (status, note) => _save(o, status, note),
                ),
              ]),
              const SizedBox(height: 24),
            ],
          );
        },
      ),
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      color: AppColors.beigeLight,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.beigeDark.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppColors.orange,
              ),
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _row(IconData icon, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Icon(icon, size: 16, color: AppColors.textMuted),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
      ],
    ),
  );

  Widget _totalRow(String label, int? amount) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        Text(
          amount != null ? formatXof(amount) : '—',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ],
    ),
  );
}

class _TransportReceiptPreview extends StatelessWidget {
  const _TransportReceiptPreview({required this.order});

  final OrderInfo order;

  @override
  Widget build(BuildContext context) {
    final company = order.company;
    final pickupCode = (order.pickupCode ?? '').trim();
    if (company == null || pickupCode.isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.orange, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.confirmation_number_outlined,
                color: AppColors.orangeDark,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Reçu de transport',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                ),
              ),
              Text(
                order.code,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Compagnie de transport',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          Text(
            company.name,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.orange,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Code de récupération',
                  style: TextStyle(color: Colors.white, fontSize: 12),
                ),
                const SizedBox(height: 3),
                SelectableText(
                  pickupCode,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Code généré par la compagnie. Le gérant de la gare le vérifie '
            'dans le système de sa compagnie, sans utiliser AngeValencia.',
            style: TextStyle(
              fontSize: 11.5,
              fontStyle: FontStyle.italic,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class ShipmentEditor extends StatefulWidget {
  const ShipmentEditor({super.key, required this.order, required this.onSave});

  final OrderInfo order;
  final Future<bool> Function(int, String, String?) onSave;

  @override
  State<ShipmentEditor> createState() => _ShipmentEditorState();
}

class _ShipmentEditorState extends State<ShipmentEditor> {
  static const _partnerNames = {'UTB', 'CTE', 'SBTA'};

  final _codeCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  List<TransportCompany> _companies = const [];
  int? _companyId;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _codeCtrl.text = widget.order.pickupCode ?? '';
    _loadCompanies();
  }

  @override
  void didUpdateWidget(covariant ShipmentEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order.companyId != widget.order.companyId ||
        oldWidget.order.pickupCode != widget.order.pickupCode) {
      _codeCtrl.text = widget.order.pickupCode ?? '';
      if (_companies.any((c) => c.id == widget.order.companyId)) {
        _companyId = widget.order.companyId;
      }
    }
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCompanies() async {
    try {
      final api = context.read<ApiClient>();
      final cityId = widget.order.cityId;
      final List<TransportCompany> companies;
      if (cityId != null) {
        final res = await api.get('/transport/cities/$cityId/companies');
        final list = ((res as Map)['companies'] as List? ?? const []);
        companies =
            list
                .map(
                  (c) => TransportCompany.fromJson(
                    (c as Map).cast<String, dynamic>(),
                  ),
                )
                .toList();
      } else {
        final res = await api.get('/transport/companies');
        companies =
            (res as List)
                .map(
                  (c) => TransportCompany.fromJson(
                    (c as Map).cast<String, dynamic>(),
                  ),
                )
                .toList();
      }
      final partners =
          companies.where((c) => _partnerNames.contains(c.name)).toList()
            ..sort((a, b) => a.priority.compareTo(b.priority));
      if (!mounted) return;
      setState(() {
        _companies = partners;
        _companyId =
            partners.any((c) => c.id == widget.order.companyId)
                ? widget.order.companyId
                : (partners.isEmpty ? null : partners.first.id);
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _submit() async {
    final companyId = _companyId;
    final pickupCode = _codeCtrl.text.trim();
    if (companyId == null) {
      _snack('Choisissez la compagnie qui a reçu le colis');
      return;
    }
    if (pickupCode.isEmpty) {
      _snack('Saisissez le code exact fourni par la compagnie');
      return;
    }
    setState(() => _saving = true);
    try {
      final note = _noteCtrl.text.trim();
      await widget.onSave(companyId, pickupCode, note.isEmpty ? null : note);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 10),
        child: LinearProgressIndicator(),
      );
    }
    if (_companies.isEmpty) {
      return Row(
        children: [
          Expanded(
            child: Text(
              _error ?? 'Aucune compagnie partenaire disponible',
              style: const TextStyle(fontSize: 12, color: AppColors.error),
            ),
          ),
          TextButton(
            onPressed: () {
              setState(() {
                _loading = true;
                _error = null;
              });
              _loadCompanies();
            },
            child: const Text('Réessayer'),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<int>(
          key: ValueKey(_companyId),
          initialValue: _companyId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Compagnie de transport',
            helperText: 'UTB, CTE ou SBTA — une seule compagnie par expédition',
          ),
          items:
              _companies
                  .map(
                    (c) => DropdownMenuItem(value: c.id, child: Text(c.name)),
                  )
                  .toList(),
          onChanged: (value) {
            if (value != null) setState(() => _companyId = value);
          },
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _codeCtrl,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            labelText: 'Code de récupération communiqué par la compagnie',
            hintText: 'Saisir le code exact, sans le modifier',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _noteCtrl,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Note interne (optionnelle)',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _saving ? null : _submit,
            icon: const Icon(Icons.local_shipping_outlined),
            label: Text(
              widget.order.hasTransportReceipt
                  ? 'Corriger l\'expédition'
                  : 'Enregistrer l\'expédition',
            ),
          ),
        ),
      ],
    );
  }
}

class TrackingEditor extends StatefulWidget {
  const TrackingEditor({
    super.key,
    required this.order,
    required this.onAdvance,
    required this.onSave,
  });

  final OrderInfo order;
  final Future<void> Function() onAdvance;
  final Future<void> Function(String status, String? note) onSave;

  @override
  State<TrackingEditor> createState() => _TrackingEditorState();
}

class _TrackingEditorState extends State<TrackingEditor> {
  late String _status;
  final _noteCtrl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _status =
        trackingSteps.contains(widget.order.trackingStatus)
            ? widget.order.trackingStatus
            : trackingSteps.first;
  }

  @override
  void didUpdateWidget(covariant TrackingEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order.trackingStatus != widget.order.trackingStatus) {
      _status =
          trackingSteps.contains(widget.order.trackingStatus)
              ? widget.order.trackingStatus
              : trackingSteps.first;
    }
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _saving = true);
    try {
      await action();
      _noteCtrl.clear();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.order.trackingStatus;
    final canAdvance = nextTrackingStatus(current) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            const Text(
              'Statut actuel :',
              style: TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.orange,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                trackingLabel(current),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                _saving || !canAdvance ? null : () => _run(widget.onAdvance),
            icon: const Icon(Icons.arrow_forward),
            label: Text(
              canAdvance
                  ? 'Passer à l\'étape suivante'
                  : 'Dernière étape atteinte',
            ),
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: ValueKey(_status),
          initialValue: _status,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Corriger le statut'),
          items:
              trackingSteps
                  .map(
                    (step) => DropdownMenuItem(
                      value: step,
                      child: Text(trackingLabel(step)),
                    ),
                  )
                  .toList(),
          onChanged: (value) {
            if (value != null) setState(() => _status = value);
          },
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _noteCtrl,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Note interne (optionnelle)',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed:
                _saving
                    ? null
                    : () => _run(
                      () => widget.onSave(
                        _status,
                        _noteCtrl.text.trim().isEmpty
                            ? null
                            : _noteCtrl.text.trim(),
                      ),
                    ),
            child:
                _saving
                    ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                    : const Text('Enregistrer le suivi'),
          ),
        ),
      ],
    );
  }
}

class StatusEditor extends StatefulWidget {
  const StatusEditor({super.key, required this.order, required this.onSave});

  final OrderInfo order;
  final Future<void> Function(String status, String? note) onSave;

  @override
  State<StatusEditor> createState() => _StatusEditorState();
}

class _StatusEditorState extends State<StatusEditor> {
  late String _status;
  final _noteCtrl = TextEditingController();
  bool _saving = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _status = normalizeOrderStatus(widget.order.status);
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _sendWhatsApp() async {
    final order = widget.order;
    final rawNumber = order.user?.whatsappNumber ?? order.user?.phone;
    final number = normalizeWhatsAppNumber(rawNumber);
    if (number.isEmpty) {
      _snack('Aucun numéro WhatsApp pour ce client');
      return;
    }
    setState(() => _sending = true);
    final api = context.read<ApiClient>();
    await loadPlaceNames(api);
    final message = buildWhatsAppMessage(
      _status,
      clientName: order.user?.fullName ?? '',
      orderCode: order.code,
      city: cityName(order.cityId),
      company: order.company?.name ?? companyName(order.companyId),
      pickupCode: order.pickupCode,
    );
    if (!mounted) return;
    setState(() => _sending = false);

    final ctrl = TextEditingController(text: message);
    final send = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Envoyer sur WhatsApp'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'À : ${order.user?.fullName ?? 'Client'} — '
                  'wa.me/$number',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  maxLines: 8,
                  minLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Message',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Envoyer'),
              ),
            ],
          ),
    );
    if (send != true || !mounted) return;
    final finalMessage = ctrl.text.trim().isEmpty ? message : ctrl.text.trim();
    await openExternal(
      'https://wa.me/$number?text=${Uri.encodeComponent(finalMessage)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final requiresReceipt =
        _status == 'remise_transporteur' || _status == 'disponible_agence';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _status,
          decoration: const InputDecoration(labelText: 'Changer le statut'),
          isExpanded: true,
          items:
              orderWorkflowStatusLabels.entries
                  .map(
                    (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                  )
                  .toList(),
          onChanged: (v) => setState(() => _status = v ?? _status),
        ),
        if (requiresReceipt) ...[
          const SizedBox(height: 10),
          if (!widget.order.hasTransportReceipt) ...[
            const Text(
              'Enregistrez d\'abord l\'expédition ci-dessus : la compagnie '
              'partenaire et le code de récupération qu\'elle a fourni.',
              style: TextStyle(fontSize: 12, color: AppColors.error),
            ),
            const SizedBox(height: 8),
          ],
          const Text(
            'Le client règle les frais directement à la compagnie lors du retrait.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: _noteCtrl,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Note (optionnelle)',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed:
                _saving
                    ? null
                    : () async {
                      setState(() => _saving = true);
                      await widget
                          .onSave(_status, _noteCtrl.text.trim())
                          .whenComplete(() {
                            if (mounted) setState(() => _saving = false);
                          });
                    },
            child:
                _saving
                    ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                    : const Text('Enregistrer le statut'),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _sending ? null : _sendWhatsApp,
            icon:
                _sending
                    ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                    : const Icon(Icons.chat),
            label: Text(
              _sending
                  ? 'Préparation…'
                  : 'Envoyer sur WhatsApp (statut choisi)',
            ),
          ),
        ),
      ],
    );
  }
}

/// Commande payée : TOUT sur un seul écran, compact.
/// COMMANDE + PAIEMENT + ACTION, sans détail technique.
class _PaidOrderSummaryCard extends StatelessWidget {
  const _PaidOrderSummaryCard({
    required this.order,
    required this.onConfirm,
    required this.onReject,
  });

  final OrderInfo order;
  final void Function(Payment) onConfirm;
  final void Function(Payment) onReject;

  @override
  Widget build(BuildContext context) {
    final o = order;

    // Paiement produit concerné (commande payée).
    Payment? payment;
    for (final p in o.payments) {
      if (p.type == 'product') {
        payment = p;
        break;
      }
    }
    final total = o.totalProductXof;
    final received =
        payment == null
            ? total
            : (payment!.amountReceivedXof ?? payment!.amountXof);
    final mismatch = received != total;

    final clientName = o.user?.fullName ?? '—';
    final clientNumber = o.user?.phone ?? o.user?.whatsappNumber ?? '—';
    final payerNumber = payment?.payerNumber ?? o.user?.phone ?? '—';
    final txCode = (payment?.operatorTransactionId ?? '').trim();
    final uniqueCode = (o.uniqueCode ?? o.code).trim();

    final styleSmall = const TextStyle(fontSize: 12);
    final styleBold = const TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
    );

    Widget row(String k, String v, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(k, style: styleSmall)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              v,
              style: styleBold.copyWith(color: color),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );

    Widget title(String t) => Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Text(
        t,
        style: const TextStyle(
          fontWeight: FontWeight.w900,
          fontSize: 12,
          letterSpacing: 0.5,
        ),
      ),
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      color: AppColors.beigeLight,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.orange.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ---------------- COMMANDE ----------------
            title('COMMANDE'),
            row('Nom du client', clientName),
            row('Numéro d\'inscription', clientNumber),
            const SizedBox(height: 4),
            ...o.items.map(
              (it) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 1.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        '${it.quantity} × ${it.productName}${it.sizeLabel != null ? ' (${it.sizeLabel})' : ''}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    Text(
                      '${formatXof(it.unitPriceXof)} / u',
                      style: styleSmall,
                    ),
                    const SizedBox(width: 8),
                    Text(formatXof(it.lineTotalXof), style: styleBold),
                  ],
                ),
              ),
            ),
            const Divider(height: 10),
            row(
              'Total de la commande',
              formatXof(total),
              color: AppColors.orangeDark,
            ),

            // ---------------- PAIEMENT ----------------
            title('PAIEMENT'),
            row('Numéro qui a payé', payerNumber),
            row(
              'Montant reçu',
              formatXof(received),
              color: mismatch ? Colors.red : null,
            ),
            row(
              'Code transaction Wave / Orange',
              txCode.isEmpty ? '—' : txCode,
            ),
            row('Code unique', uniqueCode, color: AppColors.orangeDark),

            if (mismatch)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red),
                  ),
                  child: const Text(
                    'Attention, montant différent !',
                    style: TextStyle(
                      color: Colors.red,
                      fontWeight: FontWeight.w900,
                      fontSize: 13,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),

            // ---------------- ACTION ----------------
            title('ACTION'),
            if (payment == null)
              const Text(
                'Aucun paiement produit enregistré',
                style: TextStyle(fontSize: 12),
              )
            else if (payment.status != 'pending')
              Text(
                'Paiement produit : ${payment.status == 'success' ? 'confirmé' : payment.status}',
                style: const TextStyle(fontSize: 12),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => onConfirm(payment!),
                      icon: const Icon(Icons.check, size: 18),
                      label: const Text('Confirmer'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => onReject(payment!),
                      icon: const Icon(Icons.close, size: 18),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red,
                      ),
                      label: const Text('Refuser'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
