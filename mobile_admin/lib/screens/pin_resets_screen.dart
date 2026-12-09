import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../core/external_links.dart';
import '../models.dart';
import '../theme.dart';
import '../whatsapp.dart';

/// Demandes « Code oublié ? » : l'admin copie le code, l'envoie via WhatsApp
/// (manuellement) puis marque la demande comme traitée.
class PinResetsScreen extends StatefulWidget {
  const PinResetsScreen({super.key});

  @override
  State<PinResetsScreen> createState() => _PinResetsScreenState();
}

class _PinResetsScreenState extends State<PinResetsScreen>
    with AutoRefresh<PinResetsScreen> {
  late Future<List<PinResetRequest>> _future;
  String? _fingerprint;
  int _manualReloads = 0;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<dynamic>> _fetchRaw() async {
    final res = await context.read<ApiClient>().get(
          '/admin/pin-resets',
          noCache: true,
          timeout: const Duration(seconds: 20),
        );
    return res as List;
  }

  List<PinResetRequest> _parse(List<dynamic> res) {
    final all = res
        .map((r) => PinResetRequest.fromJson(r.cast<String, dynamic>()))
        .toList();
    // En attente d'abord, puis les plus récentes.
    all.sort((a, b) {
      if (a.status != b.status) return a.status == 'pending' ? -1 : 1;
      return b.id.compareTo(a.id);
    });
    return all;
  }

  Future<List<PinResetRequest>> _load() async {
    final res = await _fetchRaw();
    _fingerprint = jsonEncode(res);
    return _parse(res);
  }

  @override
  Future<void> onAutoRefresh() async {
    final guard = _manualReloads;
    final res = await _fetchRaw();
    if (!mounted || guard != _manualReloads) return;
    final fingerprint = jsonEncode(res);
    if (fingerprint == _fingerprint) return;
    _fingerprint = fingerprint;
    setState(() => _future = Future.value(_parse(res)));
  }

  Future<void> _reload() {
    _manualReloads++;
    final future = _load();
    setState(() => _future = future);
    return future.then<void>((_) {}, onError: (_) {});
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _copyCode(PinResetRequest req) async {
    await Clipboard.setData(ClipboardData(text: req.code));
    _snack('Code ${req.code} copié — envoie-le sur WhatsApp');
  }

  Future<void> _openWhatsApp(PinResetRequest req) async {
    final number = normalizeWhatsAppNumber(req.whatsapp);
    if (number.isEmpty) {
      _snack('Numéro WhatsApp invalide');
      return;
    }
    final uri = Uri.parse(
        'https://wa.me/$number?text=${Uri.encodeComponent('Code de déverrouillage AngeValencia : ${req.code}')}');
    if (!await openExternal(uri.toString())) {
      _snack('Impossible d’ouvrir WhatsApp');
    }
  }

  Future<void> _setStatus(PinResetRequest req, String action) async {
    try {
      await context
          .read<ApiClient>()
          .post('/admin/pin-resets/${req.id}/$action');
      if (mounted) _reload();
    } catch (e) {
      if (mounted) _snack('$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Codes oubliés')),
      body: FutureBuilder<List<PinResetRequest>>(
        future: _future,
        builder: (context, snap) {
          // Pendant un rechargement, on garde la liste déjà affichée.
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
                      onPressed: _reload, child: const Text('Réessayer')),
                ],
              ),
            );
          }
          final reqs = snap.data ?? const [];
          if (reqs.isEmpty) {
            return const Center(
              child: Text('Aucune demande de code oublié pour le moment'),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              itemCount: reqs.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                return _RequestCard(
                  request: reqs[index],
                  onCopy: () => _copyCode(reqs[index]),
                  onWhatsApp: () => _openWhatsApp(reqs[index]),
                  onResolve: () => _setStatus(reqs[index], 'resolve'),
                  onCancel: () => _setStatus(reqs[index], 'cancel'),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.onCopy,
    required this.onWhatsApp,
    required this.onResolve,
    required this.onCancel,
  });

  final PinResetRequest request;
  final VoidCallback onCopy;
  final VoidCallback onWhatsApp;
  final VoidCallback onResolve;
  final VoidCallback onCancel;

  Color get _statusColor => switch (request.status) {
        'pending' => AppColors.orange,
        'resolved' => AppColors.success,
        _ => AppColors.textMuted,
      };

  String get _statusLabel => switch (request.status) {
        'pending' => 'En attente',
        'resolved' => 'Code envoyé',
        _ => 'Annulée',
      };

  @override
  Widget build(BuildContext context) {
    final pending = request.status == 'pending';
    final expired = request.expiresAt != null &&
        request.expiresAt!.isBefore(DateTime.now());

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.orange.withValues(alpha: 0.15),
                  child: Text(
                    request.fullName.isNotEmpty
                        ? request.fullName[0].toUpperCase()
                        : '?',
                    style: const TextStyle(
                        color: AppColors.orange,
                        fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(request.fullName,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary)),
                      Text(request.whatsapp,
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textMuted)),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(_statusLabel,
                      style: TextStyle(
                          fontSize: 11, color: _statusColor,
                          fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.pin_outlined,
                    size: 16, color: AppColors.textMuted),
                const SizedBox(width: 6),
                Text('Code : ',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textMuted)),
                Text(
                  request.code,
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                      letterSpacing: 2),
                ),
                const SizedBox(width: 8),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  tooltip: 'Copier le code',
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_outlined),
                ),
              ],
            ),
            Text(
              'Demandé le ${formatDate(request.createdAt)}'
              '${expired ? ' — code expiré' : ''}',
              style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
            ),
            if (pending) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: onWhatsApp,
                    icon: const Icon(Icons.send_outlined, size: 16),
                    label: const Text('WhatsApp'),
                    style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: onResolve,
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Code envoyé'),
                    style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8)),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: onCancel,
                    child: const Text('Annuler'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}