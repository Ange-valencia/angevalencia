import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../theme.dart';

/// Module FOURNISSEURS — conserver informations utiles.
/// Le robot analyse mais ne passe jamais de commande fournisseur / ne paie rien.
class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen>
    with AutoRefresh<SuppliersScreen> {
  late Future<List<dynamic>> _future;
  String? _fingerprint;
  int _manualReloads = 0;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<dynamic>> _fetchRaw() async {
    final api = context.read<ApiClient>();
    final res = await api.get('/admin/suppliers',
        noCache: true, timeout: const Duration(seconds: 20));
    return (res as List<dynamic>);
  }

  Future<List<dynamic>> _load() async {
    final res = await _fetchRaw();
    _fingerprint = jsonEncode(res);
    return res;
  }

  @override
  Future<void> onAutoRefresh() async {
    final guard = _manualReloads;
    final res = await _fetchRaw();
    if (!mounted || guard != _manualReloads) return;
    final fingerprint = jsonEncode(res);
    if (fingerprint == _fingerprint) return;
    _fingerprint = fingerprint;
    setState(() => _future = Future.value(res));
  }

  Future<void> _reload() async {
    _manualReloads++;
    final future = _load();
    setState(() { _future = future; });
    await future.then<void>((_) {}, onError: (_) {});
  }

  void _snack(String msg, {bool error = false}) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? AppColors.error : AppColors.success));

  Future<void> _edit([Map<String, dynamic>? existing]) async {
    final api = context.read<ApiClient>();
    final nameCtrl = TextEditingController(text: existing?['name'] ?? '');
    final contactCtrl = TextEditingController(text: existing?['contact_name'] ?? '');
    final emailCtrl = TextEditingController(text: existing?['email'] ?? '');
    final phoneCtrl = TextEditingController(text: existing?['phone'] ?? '');
    final cityCtrl = TextEditingController(text: existing?['city'] ?? '');
    final countryCtrl = TextEditingController(text: existing?['country'] ?? 'Chine');
    final leadCtrl = TextEditingController(text: existing?['lead_time_days_observed']?.toString() ?? '');
    final notesCtrl = TextEditingController(text: existing?['notes'] ?? '');

    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(existing == null ? 'Nouveau fournisseur' : 'Modifier'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nom *')),
        TextField(controller: contactCtrl, decoration: const InputDecoration(labelText: 'Contact')),
        TextField(controller: emailCtrl, decoration: const InputDecoration(labelText: 'Email')),
        TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'Téléphone')),
        TextField(controller: cityCtrl, decoration: const InputDecoration(labelText: 'Ville')),
        TextField(controller: countryCtrl, decoration: const InputDecoration(labelText: 'Pays')),
        TextField(controller: leadCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Délai livraison constaté (jours)')),
        TextField(controller: notesCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
      ],
    ));
    if (ok != true || nameCtrl.text.trim().isEmpty) return;
    final body = {
      'name': nameCtrl.text.trim(),
      'contact_name': contactCtrl.text.trim().isEmpty ? null : contactCtrl.text.trim(),
      'email': emailCtrl.text.trim().isEmpty ? null : emailCtrl.text.trim(),
      'phone': phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim(),
      'city': cityCtrl.text.trim().isEmpty ? null : cityCtrl.text.trim(),
      'country': countryCtrl.text.trim().isEmpty ? null : countryCtrl.text.trim(),
      'lead_time_days_observed': double.tryParse(leadCtrl.text.trim()),
      'notes': notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
    };
    try {
      if (existing == null) { await api.post('/admin/suppliers', body: body); }
      else { await api.put('/admin/suppliers/${existing['id']}', body: body); }
      await _reload();
    } catch (e) { _snack(e.toString(), error: true); }
  }

  Future<void> _showHistory(Map<String, dynamic> supplier) async {
    final api = context.read<ApiClient>();
    try {
      final history = (await api.get('/admin/suppliers/${supplier['id']}/history') as List);
      final stats = await api.get('/admin/suppliers/${supplier['id']}/stats');
      if (!mounted) return;
      showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(height: 480, child: ListView(children: [
          Text('Historique — ${supplier['name']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 8),
          Text('Unités reçues : ${stats['total_units_received']} · Dépense : ${stats['total_spend_xof']} FCFA · Délai constaté : ${stats['lead_time_days_observed'] ?? '—'}', style: const TextStyle(color: AppColors.textMuted)),
          const Divider(),
          if (history.isEmpty) const Text('Aucun approvisionnement'),
          ...history.map((h) => ListTile(
            dense: true,
            title: Text('${h['product_name'] ?? ''} ${h['size_label'] ?? ''} ${h['color_label'] ?? ''}'.trim()),
            subtitle: Text('Qté ${h['quantity']} · ${h['purchase_price_xof'] ?? '—'} FCFA/u · ${h['received_at'] ?? ''}'),
            trailing: Text('${h['total_xof'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
          )),
        ])),
      ));
    } catch (e) { _snack(e.toString(), error: true); }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Fournisseurs')),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Fournisseur')),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: FutureBuilder<List<dynamic>>(
          future: _future,
          builder: (ctx, snap) {
            // Pendant un rechargement, on garde la liste déjà affichée.
            if (snap.connectionState != ConnectionState.done && !snap.hasData) return const Center(child: CircularProgressIndicator());
            if (snap.hasError) return Center(child: Text('Erreur : ${snap.error}'));
            final items = snap.data ?? [];
            if (items.isEmpty) return ListView(children: const [Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Aucun fournisseur')))]);
            return ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final s = items[i] as Map<String, dynamic>;
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: AppColors.beigeLight, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.beigeDark, width: 0.8)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const CircleAvatar(backgroundColor: AppColors.orange, child: Icon(Icons.factory, color: Colors.white, size: 18)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(s['name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w800))),
                      IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _edit(s)),
                    ]),
                    if ((s['city'] ?? '').toString().isNotEmpty || (s['country'] ?? '').toString().isNotEmpty)
                      Text('${s['city'] ?? ''} ${s['country'] ?? ''}'.trim(), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    if ((s['phone'] ?? '').toString().isNotEmpty) Text('${s['phone']}', style: const TextStyle(fontSize: 12)),
                    if ((s['email'] ?? '').toString().isNotEmpty) Text('${s['email']}', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 4),
                    Text('Produits : ${s['products_count'] ?? 0} · Délai constaté : ${s['lead_time_days_observed'] ?? '—'} j', style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(onPressed: () => _showHistory(s), icon: const Icon(Icons.history, size: 16), label: const Text('Historique approvisionnements')),
                  ]),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
