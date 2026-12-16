import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../core/responsive.dart';
import '../theme.dart';

/// ROBOT INTELLIGENT DE STOCK — rubrique administrateur.
///
/// Robot autonome en arrière-plan : surveillance, analyse, prévisions,
/// alertes, réapprovisionnement (validation admin obligatoire), inventaire,
/// journal append-only, rapports. L'administrateur conserve le contrôle des
/// achats et des dépenses. Design premium AngeValencia conservé.
class StockRobotScreen extends StatefulWidget {
  const StockRobotScreen({super.key});

  @override
  State<StockRobotScreen> createState() => _StockRobotScreenState();
}

class _StockRobotScreenState extends State<StockRobotScreen>
    with SingleTickerProviderStateMixin, AutoRefresh<StockRobotScreen> {
  late final TabController _tab;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  Map<String, dynamic> _status = {};
  List<dynamic> _critical = [];
  List<dynamic> _soonOut = [];
  List<dynamic> _bestSellers = [];
  List<dynamic> _stagnant = [];
  List<dynamic> _dormant = [];
  List<dynamic> _predictions = [];
  List<dynamic> _proposals = [];
  List<dynamic> _alerts = [];
  List<dynamic> _movements = [];
  List<dynamic> _anomalies = [];
  List<dynamic> _returns = [];
  Map<String, dynamic> _daily = {};
  Map<String, dynamic> _weekly = {};
  Map<String, dynamic> _monthly = {};

  static const _tabs = [
    'Vue d’ensemble',
    'Critiques',
    'Ventes',
    'Prévisions',
    'Réappro.',
    'Alertes',
    'Retours',
    'Historique',
    'Inventaire',
    'Rapports',
  ];

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: _tabs.length, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<T> _get<T>(ApiClient api, String path, T fallback) async {
    try {
      final res = await api.get(path, noCache: true);
      return (res as T?) ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  /// Rafraîchissement du robot : plus lent (beaucoup de données) et
  /// silencieux (jamais de spinner ni de perte de saisie en cours).
  @override
  Duration get autoRefreshInterval => const Duration(seconds: 60);

  @override
  Future<void> onAutoRefresh() async {
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && focus.context?.widget is EditableText) return;
    await _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    final api = context.read<ApiClient>();
    if (!silent) setState(() { _loading = true; _error = null; });
    try {
      const base = '/admin/stock-robot';
      // En mode silencieux, l'échec d'un endpoint conserve la valeur déjà
      // affichée au lieu de vider la section.
      final results = await Future.wait([
        _get<Map<String, dynamic>>(api, '$base/status', silent ? _status : {}),
        _get<List<dynamic>>(api, '$base/critical', silent ? _critical : []),
        _get<List<dynamic>>(api, '$base/soon-out', silent ? _soonOut : []),
        _get<List<dynamic>>(api, '$base/best-sellers', silent ? _bestSellers : []),
        _get<List<dynamic>>(api, '$base/stagnant', silent ? _stagnant : []),
        _get<List<dynamic>>(api, '$base/dormant', silent ? _dormant : []),
        _get<List<dynamic>>(api, '$base/stockout-predictions', silent ? _predictions : []),
        _get<List<dynamic>>(api, '$base/proposals?status=pending_approval', silent ? _proposals : []),
        _get<List<dynamic>>(api, '$base/alerts?status=open', silent ? _alerts : []),
        _get<Map<String, dynamic>>(api, '$base/movements?limit=100', silent ? {'items': _movements} : {}),
        _get<List<dynamic>>(api, '$base/anomalies', silent ? _anomalies : []),
        _get<List<dynamic>>(api, '$base/returns', silent ? _returns : []),
        _get<Map<String, dynamic>>(api, '$base/reports/daily', silent ? _daily : {}),
        _get<Map<String, dynamic>>(api, '$base/reports/weekly', silent ? _weekly : {}),
        _get<Map<String, dynamic>>(api, '$base/reports/monthly', silent ? _monthly : {}),
      ]);
      if (!mounted) return;
      setState(() {
        _status = results[0] as Map<String, dynamic>;
        _critical = results[1] as List<dynamic>;
        _soonOut = results[2] as List<dynamic>;
        _bestSellers = results[3] as List<dynamic>;
        _stagnant = results[4] as List<dynamic>;
        _dormant = results[5] as List<dynamic>;
        _predictions = results[6] as List<dynamic>;
        _proposals = results[7] as List<dynamic>;
        _alerts = results[8] as List<dynamic>;
        final mv = results[9] as Map<String, dynamic>;
        _movements = (mv['items'] as List<dynamic>?) ?? _movements;
        _anomalies = results[10] as List<dynamic>;
        _returns = results[11] as List<dynamic>;
        _daily = results[12] as Map<String, dynamic>;
        _weekly = results[13] as Map<String, dynamic>;
        _monthly = results[14] as Map<String, dynamic>;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        // Silencieux : les données déjà affichées restent en place.
        if (!silent) _error = e.toString();
      });
    }
  }

  Future<void> _action(String path) async {
    final api = context.read<ApiClient>();
    setState(() => _busy = true);
    try {
      await api.post(path, body: {});
      await _load();
    } catch (e) {
      if (mounted) _snack(e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.error : AppColors.success,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ROBOT INTELLIGENT DE STOCK'),
        bottom: TabBar(
          controller: _tab,
          isScrollable: true,
          tabs: _tabs.map((t) => Tab(text: t)).toList(),
        ),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _errorView()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: TabBarView(controller: _tab, children: [
                    _overview(),
                    _critiquesView(),
                    _ventes(),
                    _metricList(_predictions, empty: 'Aucune prévision de rupture (données insuffisantes ou stock sain)'),
                    _reappro(),
                    _alertsView(),
                    _returnsView(),
                    _historyView(),
                    _inventoryView(),
                    _reportsView(),
                  ]),
                ),
    );
  }

  Widget _errorView() => ListView(children: [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Icon(Icons.error_outline, color: AppColors.error, size: 40),
            const SizedBox(height: 12),
            Text(_error ?? 'Erreur', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('Réessayer')),
          ]),
        ),
      ]);

  // ---------------- Vue d'ensemble ----------------
  Widget _overview() {
    final s = _status;
    final status = (s['robot_status'] ?? 'active').toString();
    final isRunning = s['is_running'] == true;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _section('État du robot', [
          _row('Statut', _statusLabel(status)),
          _row('Fonctionnement', isRunning ? 'En cours (arrière-plan)' : 'Arrêté'),
          _row('Cycles effectués', '${s['ticks_count'] ?? 0}'),
          _row('Redémarrages', '${s['restarts_count'] ?? 0}'),
          _row('Dernier cycle', '${s['last_tick_at'] ?? '—'}'),
          _row('Durée dernier cycle', '${s['last_tick_duration_ms'] ?? 0} ms'),
          _row('Intervalle', '${s['tick_interval_seconds'] ?? '—'} s'),
          if (s['last_error'] != null) _row('Dernière erreur', '${s['last_error']}', color: AppColors.error),
        ], icon: Icons.smart_toy_outlined, color: _statusColor(status)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: FilledButton.icon(
            onPressed: _busy ? null : () => _action('/admin/stock-robot/start'),
            icon: const Icon(Icons.play_arrow), label: const Text('Activer'))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(
            onPressed: _busy ? null : () => _action('/admin/stock-robot/suspend'),
            icon: const Icon(Icons.pause), label: const Text('Suspendre'))),
        ]),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: _busy ? null : () => _action('/admin/stock-robot/tick'),
          icon: const Icon(Icons.bolt), label: const Text('Lancer un cycle maintenant'))),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: AppResponsive.tileColumns(
              MediaQuery.sizeOf(context).width - 32),
          shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 1.5,
          children: [
            _kpi('Produits surveillés', '${s['total_products_monitored'] ?? 0}', Icons.inventory_2_outlined),
            _kpi('Variantes', '${s['total_variants_monitored'] ?? 0}', Icons.style_outlined),
            _kpi('Stock disponible', '${s['total_available'] ?? 0}', Icons.check_circle_outline, color: AppColors.success),
            _kpi('Stock réservé', '${s['total_reserved'] ?? 0}', Icons.lock_outline, color: AppColors.orange),
            _kpi('Stock physique', '${s['total_on_hand'] ?? 0}', Icons.warehouse_outlined),
            _kpi('Stock critique', '${s['critical_count'] ?? 0}', Icons.warning_amber_outlined, color: AppColors.error),
            _kpi('Bientôt épuisé', '${s['soon_out_count'] ?? 0}', Icons.hourglass_bottom, color: AppColors.orangeDark),
            _kpi('Top ventes', '${s['fast_moving_count'] ?? 0}', Icons.local_fire_department_outlined, color: AppColors.orange),
            _kpi('Stagnants', '${s['stagnant_count'] ?? 0}', Icons.trending_down, color: AppColors.textMuted),
            _kpi('Dormants', '${s['dormant_count'] ?? 0}', Icons.bedtime_outlined, color: AppColors.textMuted),
            _kpi('Alertes ouvertes', '${s['open_alerts'] ?? 0}', Icons.notifications_active_outlined, color: AppColors.error),
            _kpi('À valider', '${s['pending_proposals'] ?? 0}', Icons.approval_outlined, color: AppColors.orange),
            _kpi('Réservations', '${s['active_reservations'] ?? 0}', Icons.bookmark_outline),
            _kpi('Mouvements', '${s['total_movements'] ?? 0}', Icons.receipt_long_outlined),
            _kpi('Retours à valider', '${s['pending_returns'] ?? 0}', Icons.assignment_return_outlined),
            _kpi('Critiques', '${s['critical_alerts'] ?? 0}', Icons.priority_high, color: AppColors.error),
          ],
        ),
      ],
    );
  }

  // ---------------- Ventes ----------------
  Widget _ventes() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('Produits les plus vendus', Icons.local_fire_department_outlined),
        ..._metricCards(_bestSellers, empty: 'Aucune vente réelle enregistrée'),
        const SizedBox(height: 16),
        const _SectionTitle('Produits qui stagnent', Icons.trending_down),
        ..._metricCards(_stagnant, empty: 'Aucun produit qui stagne'),
        const SizedBox(height: 16),
        const _SectionTitle('Stocks dormants', Icons.bedtime_outlined),
        ..._metricCards(_dormant, empty: 'Aucun stock dormant'),
      ],
    );
  }

  Widget _critiquesView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('Stock critique', Icons.warning_amber_outlined),
        ..._metricCards(_critical, empty: 'Aucun produit en stock critique'),
        const SizedBox(height: 16),
        const _SectionTitle('Bientôt épuisé', Icons.hourglass_bottom),
        ..._metricCards(_soonOut, empty: 'Aucun produit bientôt épuisé'),
      ],
    );
  }

  Widget _metricList(List<dynamic> items, {required String empty}) =>
      ListView(padding: const EdgeInsets.all(16), children: _metricCards(items, empty: empty));

  List<Widget> _metricCards(List<dynamic> items, {required String empty}) {
    if (items.isEmpty) return [_empty(empty)];
    return items.map((e) => _metricCard(e as Map<String, dynamic>)).toList();
  }

  Widget _metricCard(Map<String, dynamic> m) {
    final name = m['product_name'] ?? '—';
    final variant = m['variant_label'] as String?;
    final available = m['available'] ?? 0;
    final reserved = m['reserved'] ?? 0;
    final onHand = m['on_hand'] ?? 0;
    final vel = (m['velocity_per_day'] ?? 0);
    final days = m['days_of_stock'];
    final predicted = m['predicted_stockout_date'];
    final critical = m['critical'] == true;
    final dataOk = m['data_sufficient'] == true;
    return _card([
      Row(children: [
        Expanded(child: Text(name.toString(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
        _pill(critical ? 'critique' : (m['soon_out'] == true ? 'bientôt épuisé' : 'ok'),
            critical ? AppColors.error : (m['soon_out'] == true ? AppColors.orange : AppColors.success)),
      ]),
      if (variant != null && variant.isNotEmpty) Text(variant, style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        _chip('Dispo: $available'), _chip('Réservé: $reserved'), _chip('Physique: $onHand'),
        _chip('Vitesse: ${_fmtNum(vel)}/j'), _chip('Vendus 30j: ${m['units_sold_30d'] ?? 0}'),
        if (days != null) _chip('Rupture ~${_fmtNum(days)} j'),
        if (m['recommended_reorder_qty'] != null && (m['recommended_reorder_qty'] as int) > 0)
          _chip('Réappro: ${m['recommended_reorder_qty']}'),
        _chip(dataOk ? 'données suffisantes' : 'données insuffisantes'),
      ]),
      if (predicted != null) Padding(padding: const EdgeInsets.only(top: 6),
          child: Text('Rupture prévue : $predicted', style: const TextStyle(fontSize: 11, color: AppColors.textMuted))),
    ]);
  }

  // ---------------- Réapprovisionnement ----------------
  Widget _reappro() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('Recommandations de réapprovisionnement', Icons.approval_outlined),
        const Padding(padding: EdgeInsets.only(bottom: 12),
          child: Text('Le robot propose ; l’administrateur autorise. Aucun achat, paiement ou engagement de dépense automatique.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12))),
        if (_proposals.isEmpty) _empty('Aucune proposition en attente'),
        ..._proposals.map((e) {
          final p = e as Map<String, dynamic>;
          return _card([
            Row(children: [
              Expanded(child: Text(p['product_name']?.toString() ?? '—', style: const TextStyle(fontWeight: FontWeight.w800))),
              _pill('en attente', AppColors.orange),
            ]),
            if ((p['variant_label'] ?? '').toString().isNotEmpty) Text(p['variant_label'].toString(), style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              _chip('Dispo: ${p['current_available']}'),
              _chip('Réservé: ${p['reserved']}'),
              _chip('Vitesse: ${_fmtNum(p['velocity_per_day'])}/j'),
              if (p['days_of_stock'] != null) _chip('Couverture ~${_fmtNum(p['days_of_stock'])} j'),
              _chip('Délai: ${p['lead_time_days']} j'),
              _chip('Sécurité: ${p['safety_stock']}'),
              _chip('Point réappro: ${p['reorder_point']}'),
            ]),
            const SizedBox(height: 8),
            Text('Quantité recommandée : ${p['recommended_quantity']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AppColors.orangeDark)),
            if (p['reason'] != null) Text(p['reason'].toString(), style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: FilledButton.icon(onPressed: () => _decide(p['id'], 'approve'), icon: const Icon(Icons.check), label: const Text('Approuver'))),
              const SizedBox(width: 10),
              Expanded(child: OutlinedButton.icon(onPressed: () => _decide(p['id'], 'reject'), icon: const Icon(Icons.close), label: const Text('Rejeter'))),
            ]),
          ]);
        }),
      ],
    );
  }

  Future<void> _decide(dynamic id, String action) async {
    final api = context.read<ApiClient>();
    try {
      await api.post('/admin/stock-robot/proposals/$id/$action', body: {});
      _snack(action == 'approve' ? 'Proposition approuvée (aucun achat automatique)' : 'Proposition rejetée');
      await _load();
    } catch (e) { _snack(e.toString(), error: true); }
  }

  // ---------------- Alertes ----------------
  Widget _alertsView() {
    final anomalies = _anomalies;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('Alertes', Icons.notifications_active_outlined),
        if (_alerts.isEmpty) _empty('Aucune alerte ouverte'),
        ..._alerts.map((e) {
          final a = e as Map<String, dynamic>;
          return _card([
            Row(children: [
              Expanded(child: Text(a['title']?.toString() ?? '—', style: const TextStyle(fontWeight: FontWeight.w800))),
              _pill(a['severity']?.toString() ?? '', a['severity'] == 'critical' ? AppColors.error : AppColors.orange),
            ]),
            if (a['product_name'] != null) Text(a['product_name'].toString(), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            if (a['message'] != null) Text(a['message'].toString(), style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            TextButton(onPressed: () => _ackAlert(a['id']), child: const Text('Acquitter')),
          ]);
        }),
        const SizedBox(height: 16),
        const _SectionTitle('Anomalies & mouvements inhabituels', Icons.report_gmailerrorred_outlined),
        if (anomalies.isEmpty) _empty('Aucune anomalie'),
        ..._anomalies.map((e) {
          final a = e as Map<String, dynamic>;
          final an = a['anomaly'] as Map<String, dynamic>?;
          return _card([
            Text(a['product_name']?.toString() ?? '—', style: const TextStyle(fontWeight: FontWeight.w800)),
            Text(an?['message']?.toString() ?? '', style: const TextStyle(fontSize: 12)),
          ]);
        }),
      ],
    );
  }

  Future<void> _ackAlert(dynamic id) async {
    final api = context.read<ApiClient>();
    try { await api.post('/admin/stock-robot/alerts/$id/acknowledge', body: {}); await _load(); }
    catch (e) { _snack(e.toString(), error: true); }
  }

  // ---------------- Retours ----------------
  Widget _returnsView() {
    final pending = _returns.where((r) => (r as Map)['status'] == 'pending_validation').toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('Retours à valider', Icons.assignment_return_outlined),
        const Padding(padding: EdgeInsets.only(bottom: 12),
          child: Text('Réintégration du stock uniquement après validation de l’état du produit.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12))),
        if (_returns.isEmpty) _empty('Aucun retour'),
        ..._returns.map((e) {
          final r = e as Map<String, dynamic>;
          final isPending = r['status'] == 'pending_validation';
          return _card([
            Row(children: [
              Expanded(child: Text(r['product_name']?.toString() ?? '—', style: const TextStyle(fontWeight: FontWeight.w800))),
              _pill(r['status']?.toString() ?? '', isPending ? AppColors.orange : AppColors.success),
            ]),
            Text('Commande #${r['order_id']} · Qté ${r['quantity']} · réintégré ${r['reintegrated_quantity']}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            if (isPending) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                FilledButton(onPressed: () => _validateReturn(r['id'], 'good'), child: const Text('État correct → réintégrer')),
                OutlinedButton(onPressed: () => _validateReturn(r['id'], 'damaged'), child: const Text('Endommagé')),
                OutlinedButton(onPressed: () => _validateReturn(r['id'], 'defective'), child: const Text('Défectueux')),
                OutlinedButton(onPressed: () => _validateReturn(r['id'], 'missing'), child: const Text('Manquant')),
              ]),
            ],
          ]);
        }),
        Text('En attente : ${pending.length}', style: const TextStyle(color: AppColors.textMuted)),
      ],
    );
  }

  Future<void> _validateReturn(dynamic id, String condition) async {
    final api = context.read<ApiClient>();
    try { await api.post('/admin/stock-robot/returns/$id/validate', body: {'condition': condition}); await _load(); }
    catch (e) { _snack(e.toString(), error: true); }
  }

  // ---------------- Historique ----------------
  Widget _historyView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('Historique des mouvements (append-only)', Icons.history),
        if (_movements.isEmpty) _empty('Aucun mouvement'),
        ..._movements.map((e) {
          final m = e as Map<String, dynamic>;
          return _card([
            Row(children: [
              Expanded(child: Text(m['product_name']?.toString() ?? '—', style: const TextStyle(fontWeight: FontWeight.w700))),
              _pill(m['movement_type']?.toString() ?? '', AppColors.orange),
            ]),
            Text('${m['created_at'] ?? ''} · origine ${m['origin'] ?? ''}', style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
            const SizedBox(height: 4),
            Text('Qté ${m['quantity']} · physique ${m['on_hand_before']}→${m['on_hand_after']} · réservé ${m['reserved_before']}→${m['reserved_after']}', style: const TextStyle(fontSize: 12)),
            if (m['justification'] != null) Text(m['justification'].toString(), style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
            if (m['actor_name'] != null) Text('Par ${m['actor_name']}', style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          ]);
        }),
      ],
    );
  }

  // ---------------- Inventaire ----------------
  Widget _inventoryView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('Inventaire permanent & physique', Icons.fact_check_outlined),
        _card([
          const Text('Inventaire permanent', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          _row('Stock physique total', '${_status['total_on_hand'] ?? 0}'),
          _row('Stock réservé total', '${_status['total_reserved'] ?? 0}'),
          _row('Stock disponible total', '${_status['total_available'] ?? 0}'),
          _row('Mouvements tracés', '${_status['total_movements'] ?? 0}'),
          const SizedBox(height: 8),
          const Text('Utilisez « Inventaire physique » pour compter et corriger les écarts (ajustements append-only).',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ]),
      ],
    );
  }

  // ---------------- Rapports ----------------
  Widget _reportsView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionTitle('Rapport quotidien', Icons.today_outlined),
        _reportCard(_daily),
        const SizedBox(height: 16),
        const _SectionTitle('Rapport hebdomadaire', Icons.view_week_outlined),
        _reportCard(_weekly),
        const SizedBox(height: 16),
        const _SectionTitle('Rapport mensuel', Icons.calendar_month_outlined),
        _reportCard(_monthly),
      ],
    );
  }

  Widget _reportCard(Map<String, dynamic> r) => _card([
        _row('Période', '${r['period'] ?? '—'}'),
        _row('Mouvements', '${r['movements_count'] ?? 0}'),
        _row('Entrées', '${r['stock_in_units'] ?? 0}'),
        _row('Ventes', '${r['sales_units'] ?? 0}'),
        _row('Annulations', '${r['cancellations_units'] ?? 0}'),
        _row('Retours réintégrés', '${r['returns_units'] ?? 0}'),
        _row('Ajustements', '${r['adjustments_units'] ?? 0}'),
        _row('Variation physique', '${r['net_on_hand_change'] ?? 0}'),
        _row('Stock physique actuel', '${r['current_on_hand'] ?? 0}'),
        _row('Stock disponible actuel', '${r['current_available'] ?? 0}'),
      ]);

  // ---------------- helpers UI ----------------
  Widget _section(String title, List<Widget> children, {IconData? icon, Color? color}) => _card([
        Row(children: [
          if (icon != null) ...[Icon(icon, color: color ?? AppColors.orange, size: 20), const SizedBox(width: 8)],
          Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
        ]),
        const SizedBox(height: 10),
        ...children,
      ]);

  Widget _kpi(String label, String value, IconData icon, {Color? color}) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.beigeLight, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.beigeDark, width: 0.8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(width: 34, height: 34, decoration: BoxDecoration(color: (color ?? AppColors.orange).withValues(alpha: 0.15), shape: BoxShape.circle),
              child: Icon(icon, size: 18, color: color ?? AppColors.orange)),
          const SizedBox(height: 8),
          Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.textPrimary)),
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
        ]),
      );

  Widget _card(List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.beigeLight, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.beigeDark.withValues(alpha: 0.6))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );

  Widget _row(String label, String value, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(label, style: const TextStyle(color: AppColors.textMuted, fontSize: 13))),
          Flexible(child: Text(value, textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700, color: color ?? AppColors.textPrimary, fontSize: 13))),
        ]),
      );

  Widget _pill(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 11)),
      );

  Widget _chip(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: AppColors.beigeDark.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: const TextStyle(fontSize: 11, color: AppColors.textPrimary)),
      );

  Widget _empty(String text) => Padding(
        padding: const EdgeInsets.all(24),
        child: Center(child: Text(text, style: const TextStyle(color: AppColors.textMuted))),
      );

  String _statusLabel(String status) => switch (status) {
        'active' => 'Actif',
        'stopped' => 'Arrêté',
        'error' => 'En erreur',
        _ => status,
      };

  Color _statusColor(String status) => switch (status) {
        'active' => AppColors.success,
        'stopped' => AppColors.textMuted,
        'error' => AppColors.error,
        _ => AppColors.orange,
      };

  String _fmtNum(dynamic n) {
    if (n is int) return n.toString();
    if (n is num) {
      final v = n.toDouble();
      return v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
    }
    return n?.toString() ?? '0';
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, this.icon);
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          Icon(icon, color: AppColors.orange, size: 20),
          const SizedBox(width: 8),
          Text(text, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: AppColors.textPrimary)),
        ]),
      );
}
