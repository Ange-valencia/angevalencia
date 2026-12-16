import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models.dart';
import '../theme.dart';

String _time(DateTime t) {
  final d = t.toLocal();
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

Color _modeColor(String mode) => switch (mode) {
      'robot' => const Color(0xFF6A1B9A),
      'assistance' => const Color(0xFF00695C),
      _ => AppColors.orangeDark,
    };

/// Centre de communication : toutes les conversations écrites des clients,
/// le contrôle du robot (global + par conversation) et les statistiques.
/// Aucune communication vocale/vidéo : écrit uniquement.
class CommunicationCenterScreen extends StatefulWidget {
  const CommunicationCenterScreen({super.key});

  @override
  State<CommunicationCenterScreen> createState() =>
      _CommunicationCenterScreenState();
}

class _CommunicationCenterScreenState
    extends State<CommunicationCenterScreen> {
  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  List<ChatConversation> _items = const [];
  Map<String, dynamic> _stats = const {};
  Map<String, dynamic> _config = const {};
  bool _loading = true;
  bool _busyConfig = false;
  String? _error;
  String? _filter; // pending|unread|waiting_client|closed|robot|human|assistance
  Timer? _poll;
  Timer? _searchDebounce;

  static const _filters = <String?, String>{
    null: 'Toutes',
    'pending': 'En attente',
    'unread': 'Non lues',
    'waiting_client': 'Attente client',
    'robot': 'Robot',
    'human': 'Humain',
    'assistance': 'Assistance',
    'closed': 'Fermées',
  };

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<dynamic> _getOrNull(String path,
      [Map<String, dynamic>? query]) async {
    try {
      return await context
          .read<ApiClient>()
          .get(path, query: query, noCache: true);
    } catch (_) {
      return null;
    }
  }

  Future<void> _load({bool silent = false}) async {
    final offset = _scrollCtrl.hasClients ? _scrollCtrl.offset : 0.0;
    final api = context.read<ApiClient>();
    final query = <String, dynamic>{'limit': '200'};
    final q = _searchCtrl.text.trim();
    if (q.isNotEmpty) query['q'] = q;
    if (_filter == 'robot' || _filter == 'human' || _filter == 'assistance') {
      query['mode'] = _filter!;
    } else if (_filter != null) {
      query['status'] = _filter!;
    }
    try {
      final results = await Future.wait<dynamic>([
        api.get('/admin/chat/conversations', query: query, noCache: true),
        _getOrNull('/admin/chat/stats'),
        _getOrNull('/admin/chat/robot-config'),
      ]);
      if (!mounted) return;
      final payload = results[0] as Map<String, dynamic>;
      final items = ((payload['items'] ?? []) as List)
          .map((c) => ChatConversation.fromJson(
              Map<String, dynamic>.from(c as Map)))
          .toList();
      setState(() {
        _items = items;
        if (results[1] is Map) {
          _stats = Map<String, dynamic>.from(results[1] as Map);
        }
        if (results[2] is Map) {
          _config = Map<String, dynamic>.from(results[2] as Map);
        }
        _loading = false;
        _error = null;
      });
      if (silent && _scrollCtrl.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(offset);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          if (_items.isEmpty) _error = '$e';
        });
      }
    }
  }

  void _snack(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.error : null,
    ));
  }

  Future<void> _toggleRobot(bool enabled) async {
    setState(() => _busyConfig = true);
    try {
      final res = await context
          .read<ApiClient>()
          .post('/admin/chat/robot/toggle', body: {'enabled': enabled});
      if (!mounted) return;
      setState(() => _config = Map<String, dynamic>.from(res as Map));
      _snack(enabled
          ? 'Robot de communication activé pour toute la boutique.'
          : 'Robot désactivé globalement : seul l\'administrateur répond.');
    } catch (e) {
      if (mounted) _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busyConfig = false);
    }
  }

  Future<void> _setDefaultMode(String mode) async {
    setState(() => _busyConfig = true);
    try {
      final res = await context.read<ApiClient>().put(
          '/admin/chat/robot-config',
          body: {'default_mode': mode});
      if (!mounted) return;
      setState(() => _config = Map<String, dynamic>.from(res as Map));
      _snack('Mode par défaut des nouvelles conversations : '
          '${chatModeLabel(mode).toLowerCase()}.');
    } catch (e) {
      if (mounted) _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busyConfig = false);
    }
  }

  Future<void> _editGreeting() async {
    final ctrl =
        TextEditingController(text: (_config['greeting'] ?? '').toString());
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Accueil du robot'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: ctrl,
            maxLines: 5,
            minLines: 3,
            decoration: const InputDecoration(
              labelText: 'Message d\'accueil (première conversation)',
              hintText: 'Laissez vide pour le message par défaut.',
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Enregistrer')),
        ],
      ),
    );
    ctrl.dispose();
    if (text == null || !mounted) return;
    setState(() => _busyConfig = true);
    try {
      final res = await context.read<ApiClient>().put(
          '/admin/chat/robot-config',
          body: {'greeting': text});
      if (!mounted) return;
      setState(() => _config = Map<String, dynamic>.from(res as Map));
      _snack('Accueil du robot mis à jour.');
    } catch (e) {
      if (mounted) _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busyConfig = false);
    }
  }

  Widget _kpi(String label, Object? value, Color color) {
    return Container(
      width: 128,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.beigeLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.beigeDark, width: 0.8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$value',
              style: TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w900, color: color)),
          const SizedBox(height: 2),
          Text(label,
              style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
        ],
      ),
    );
  }

  Widget _robotCard() {
    final enabled = _config['enabled'] == true;
    final defaultMode = (_config['default_mode'] ?? 'robot').toString();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.beigeLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.beigeDark, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: enabled
                      ? const Color(0xFF6A1B9A)
                      : AppColors.textMuted,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.smart_toy_outlined,
                    color: Colors.white, size: 22),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Robot de communication',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w800)),
                    Text(
                      'Répond aux clients avec les vraies données (prix, stock, commandes).',
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              if (_busyConfig)
                const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2)),
              Switch(
                value: enabled,
                onChanged: _busyConfig ? null : _toggleRobot,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                _config['generative_ai_configured'] == true
                    ? Icons.auto_awesome
                    : Icons.rule_outlined,
                size: 16,
                color: _config['generative_ai_configured'] == true
                    ? AppColors.success
                    : AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _config['generative_ai_configured'] == true
                      ? 'IA conversationnelle configurée; les données de commande restent traitées localement.'
                      : 'IA générative non configurée; réponses factuelles locales actives.',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text('Mode par défaut des nouvelles conversations :',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final m in ['robot', 'assistance', 'human'])
                ChoiceChip(
                  label: Text(chatModeLabel(m)),
                  selected: defaultMode == m,
                  onSelected: _busyConfig
                      ? null
                      : (_) => _setDefaultMode(m),
                ),
              ActionChip(
                avatar: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Accueil du robot'),
                onPressed: _busyConfig ? null : _editGreeting,
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Robot coupé = mode humain partout et actions robot refusées. '
            'Le mode se règle aussi conversation par conversation ci-dessous.',
            style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _pill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label,
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Centre de communication'),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _loading ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _items.isEmpty && _stats.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
                padding: const EdgeInsets.all(24), child: Text('$_error')),
            FilledButton(onPressed: _load, child: const Text('Réessayer')),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        controller: _scrollCtrl,
        padding: const EdgeInsets.all(16),
        children: [
          _robotCard(),
          const SizedBox(height: 14),
          SizedBox(
            height: 118,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _kpi('En attente', _stats['pending_conversations'] ?? 0,
                    AppColors.error),
                const SizedBox(width: 10),
                _kpi('Messages non lus', _stats['unread_for_admin'] ?? 0,
                    AppColors.orangeDark),
                const SizedBox(width: 10),
                _kpi('Brouillons robot',
                    _stats['pending_drafts'] ?? 0, const Color(0xFF00695C)),
                const SizedBox(width: 10),
                _kpi('Robot aujourd\'hui',
                    _stats['robot_messages_today'] ?? 0,
                    const Color(0xFF6A1B9A)),
                const SizedBox(width: 10),
                _kpi('Conversations', _stats['total_conversations'] ?? 0,
                    AppColors.textPrimary),
                const SizedBox(width: 10),
                _kpi('Messages aujourd\'hui', _stats['messages_today'] ?? 0,
                    AppColors.textPrimary),
              ],
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _searchCtrl,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Rechercher un client ou un sujet',
              hintText: 'Nom, téléphone, e-mail…',
            ),
            onChanged: (v) {
              _searchDebounce?.cancel();
              _searchDebounce = Timer(const Duration(milliseconds: 400), _load);
            },
            onSubmitted: (_) => _load(),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final entry in _filters.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(entry.value),
                      selected: _filter == entry.key,
                      onSelected: (_) {
                        setState(() => _filter = entry.key);
                        _load();
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (_items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text('Aucune conversation pour ces critères.',
                    style: TextStyle(color: AppColors.textMuted)),
              ),
            )
          else
            for (final c in _items) ...[
              _conversationTile(c),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }

  Widget _conversationTile(ChatConversation c) {
    final last = c.lastMessage;
    final name = c.client?.fullName ?? 'Client #${c.clientId}';
    final phone = c.client?.phone ?? '';
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => CommunicationConversationScreen(
                conversationId: c.id)));
        if (mounted) _load(silent: true);
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.beigeLight,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: c.isPendingForAdmin
                ? AppColors.orange
                : AppColors.beigeDark,
            width: c.isPendingForAdmin ? 1.4 : 0.8,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.orange.withValues(alpha: 0.15),
                  child: Text(
                    name.isNotEmpty ? name[0].toUpperCase() : '?',
                    style: const TextStyle(
                        color: AppColors.orangeDark,
                        fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                      if (phone.isNotEmpty)
                        Text(phone,
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.textMuted)),
                    ],
                  ),
                ),
                if (c.lastMessageAt != null)
                  Text(formatDate(c.lastMessageAt),
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.textMuted)),
                if (c.unreadForAdmin > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.error,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text('${c.unreadForAdmin}',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800)),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            if (c.subject != null && c.subject!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(c.subject!,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700)),
              ),
            Text(
              last?.body.isNotEmpty == true
                  ? last!.body
                  : (last?.mediaUrl != null
                      ? '📷 Photo'
                      : 'Aucun message'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 13, color: AppColors.textMuted, height: 1.35),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _pill(chatModeLabel(c.mode), _modeColor(c.mode)),
                if (!c.robotGlobalEnabled)
                  _pill('Robot coupé', AppColors.textMuted),
                if (c.needsHuman)
                  _pill('⚠ Intervention requise', AppColors.error),
                if (c.pendingDrafts > 0)
                  _pill('${c.pendingDrafts} brouillon(s) à valider',
                      const Color(0xFF00695C)),
                if (c.contextProductName != null)
                  _pill('Produit : ${c.contextProductName}',
                      AppColors.textPrimary),
                if (c.contextOrderCode != null)
                  _pill('Cmd ${c.contextOrderCode}', AppColors.textPrimary),
                if (c.isClosed) _pill('Fermée', AppColors.textMuted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Détail d'une conversation : échange écrit, contrôle du robot
/// (mode humain/robot/assistance, arrêt immédiat, actions sur ordre),
/// validation des brouillons préparés par le robot.
class CommunicationConversationScreen extends StatefulWidget {
  const CommunicationConversationScreen(
      {super.key, required this.conversationId});

  final int conversationId;

  @override
  State<CommunicationConversationScreen> createState() =>
      _CommunicationConversationScreenState();
}

class _CommunicationConversationScreenState
    extends State<CommunicationConversationScreen> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  final _picker = ImagePicker();

  ChatConversation? _conv;
  List<ChatMessage> _messages = const [];
  List<ChatMessage> _drafts = const [];
  bool _loading = true;
  bool _sending = false;
  bool _busyAction = false;
  String? _error;
  Uint8List? _photoBytes;
  String _photoName = 'photo.jpg';
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (mounted && !_sending && !_busyAction) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _applyPayload(dynamic res) {
    if (res is! Map) return;
    setState(() {
      _loading = false;
      _error = null;
      if (res['conversation'] is Map) {
        _conv = ChatConversation.fromJson(
            Map<String, dynamic>.from(res['conversation'] as Map));
      }
      if (res['messages'] is List) {
        _messages = (res['messages'] as List)
            .map((m) =>
                ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)))
            .toList();
      }
      if (res['drafts'] is List) {
        _drafts = (res['drafts'] as List)
            .map((m) =>
                ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)))
            .toList();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _load({bool silent = false}) async {
    try {
      final res = await context.read<ApiClient>().get(
          '/admin/chat/conversations/${widget.conversationId}');
      if (!mounted) return;
      _applyPayload(res);
      final hadUnread =
          _messages.any((m) => m.isClient && m.readAt == null);
      if (hadUnread) {
        unawaited(_markRead());
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _markRead() async {
    try {
      final res = await context.read<ApiClient>().post(
          '/admin/chat/conversations/${widget.conversationId}/read');
      if (mounted) _applyPayload(res);
    } catch (_) {}
  }

  void _snack(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.error : AppColors.success,
    ));
  }

  Future<void> _post(String path,
      {Object? body, String? successMsg}) async {
    setState(() => _busyAction = true);
    try {
      final api = context.read<ApiClient>();
      final res = body == null
          ? await api.post(path)
          : await api.post(path, body: body);
      if (!mounted) return;
      _applyPayload(res);
      if (successMsg != null) _snack(successMsg);
    } catch (e) {
      if (mounted) _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _setMode(String mode) async {
    if (mode == 'human' && _conv?.mode != 'human') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reprendre la conversation ?'),
          content: const Text(
              "Le robot cessera immédiatement de répondre dans cette "
              "conversation. Vous seul répondrez au client, par écrit."),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Annuler')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Reprendre')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _post('/admin/chat/conversations/${widget.conversationId}/mode',
        body: {'mode': mode},
        successMsg: 'Mode : ${chatModeLabel(mode).toLowerCase()}.');
  }

  Future<String?> _askText(String title, String label,
      {String hint = '', bool required = false}) async {
    final ctrl = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            maxLines: 5,
            minLines: 2,
            decoration: InputDecoration(labelText: label, hintText: hint),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Envoyer via le robot')),
        ],
      ),
    );
    ctrl.dispose();
    if (value == null) return null;
    if (required && value.isEmpty) {
      _snack('Écrivez le message à transmettre.', error: true);
      return null;
    }
    return value;
  }

  Future<void> _robotAction(String action) async {
    final path =
        '/admin/chat/conversations/${widget.conversationId}/robot-actions';
    switch (action) {
      case 'track_order':
        await _post(path, body: {'action': 'track_order'},
            successMsg: 'Le robot a envoyé le suivi réel de la commande.');
      case 'answer_questions':
        await _post(path, body: {'action': 'answer_questions'},
            successMsg: 'Le robot a répondu à partir des données réelles.');
      case 'contact_client':
        final text = await _askText('Contacter ce client via le robot',
            'Message (optionnel)',
            hint: 'Vide = message d\'accueil/suivi par défaut');
        if (text == null || !mounted) return;
        await _post(
            path,
            body: {
              'action': 'contact_client',
              if (text.isNotEmpty) 'message': text,
            },
            successMsg: 'Le robot a contacté ce client.');
      case 'transmit_info':
        final text = await _askText('Transmettre une information',
            'Information à transmettre au client',
            required: true);
        if (text == null || !mounted) return;
        await _post(path,
            body: {'action': 'transmit_info', 'message': text},
            successMsg: 'Information transmise au client.');
    }
  }

  Future<void> _approveDraft(ChatMessage draft, {String? editedBody}) async {
    await _post(
        '/admin/chat/conversations/${widget.conversationId}/drafts/${draft.id}/approve',
        body: editedBody == null ? {} : {'body': editedBody},
        successMsg: 'Réponse validée et envoyée au client.');
  }

  Future<void> _editDraft(ChatMessage draft) async {
    final ctrl = TextEditingController(text: draft.body);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Modifier puis envoyer'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            maxLines: 8,
            minLines: 3,
            decoration: const InputDecoration(
                labelText: 'Réponse préparée par le robot'),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Envoyer')),
        ],
      ),
    );
    ctrl.dispose();
    if (value == null || value.isEmpty || !mounted) return;
    await _approveDraft(draft, editedBody: value);
  }

  Future<void> _pickPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choisir dans la galerie'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Prendre une photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final picked = await _picker.pickImage(
          source: source, maxWidth: 1600, imageQuality: 85);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _photoBytes = bytes;
        _photoName = picked.name.isNotEmpty ? picked.name : 'photo.jpg';
      });
    } catch (e) {
      if (mounted) _snack('Photo impossible : $e', error: true);
    }
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if ((text.isEmpty && _photoBytes == null) || _sending) return;
    setState(() => _sending = true);
    try {
      final api = context.read<ApiClient>();
      int? mediaId;
      if (_photoBytes != null) {
        final uploaded = await api.uploadImage(_photoBytes!,
            filename: _photoName);
        mediaId = (uploaded['id'] as num?)?.toInt();
      }
      final res = await api.post(
          '/admin/chat/conversations/${widget.conversationId}/messages',
          body: {
            'body': text,
            if (mediaId != null) 'media_id': mediaId,
          });
      if (!mounted) return;
      _ctrl.clear();
      setState(() => _photoBytes = null);
      _applyPayload(res);
    } catch (e) {
      if (mounted) _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _receiptLabel(ChatMessage m) {
    if (m.readAt != null) return 'Lu';
    if (m.deliveredAt != null) return 'Reçu';
    return 'Envoyé';
  }

  @override
  Widget build(BuildContext context) {
    final conv = _conv;
    return Scaffold(
      appBar: AppBar(
        title: Text(conv?.client?.fullName ?? 'Conversation'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Conversation',
            onSelected: (value) {
              if (value == 'close') {
                _post('/admin/chat/conversations/${widget.conversationId}/close',
                    successMsg: 'Conversation fermée.');
              } else if (value == 'reopen') {
                _post(
                    '/admin/chat/conversations/${widget.conversationId}/reopen',
                    successMsg: 'Conversation rouverte.');
              }
            },
            itemBuilder: (_) => [
              if (conv != null && !conv.isClosed)
                const PopupMenuItem(
                    value: 'close', child: Text('Fermer la conversation')),
              if (conv != null && conv.isClosed)
                const PopupMenuItem(
                    value: 'reopen', child: Text('Rouvrir la conversation')),
            ],
          ),
        ],
      ),
      body: _buildBody(conv),
    );
  }

  Widget _buildBody(ChatConversation? conv) {
    if (_loading && conv == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && conv == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.all(24), child: Text('$_error')),
            FilledButton(onPressed: _load, child: const Text('Réessayer')),
          ],
        ),
      );
    }
    final closed = conv?.isClosed ?? false;
    return Column(
      children: [
        if (conv != null) _headerCard(conv),
        if (conv != null && !conv.robotGlobalEnabled)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: AppColors.error.withValues(alpha: 0.10),
            child: const Text(
              'Robot désactivé globalement : actions robot refusées, mode humain effectif.',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        Expanded(
          child: _messages.isEmpty
              ? const Center(
                  child: Text('Aucun message pour le moment.',
                      style: TextStyle(color: AppColors.textMuted)))
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(12),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) => _bubble(_messages[index]),
                ),
        ),
        if (_drafts.isNotEmpty) _draftsPanel(),
        if (conv != null && !closed) _photoPreview(),
        if (closed)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: AppColors.beigeLight,
            child: FilledButton.icon(
              onPressed: _busyAction
                  ? null
                  : () => _post(
                      '/admin/chat/conversations/${widget.conversationId}/reopen',
                      successMsg: 'Conversation rouverte.'),
              icon: const Icon(Icons.replay_outlined),
              label: const Text('Rouvrir la conversation'),
            ),
          )
        else
          _inputBar(),
      ],
    );
  }

  Widget _headerCard(ChatConversation conv) {
    final client = conv.client;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.beigeLight,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.beigeDark, width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    client?.fullName ?? 'Client #${conv.clientId}',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                if (conv.unreadForAdmin > 0)
                  _miniPill('${conv.unreadForAdmin} non lu(s)',
                      AppColors.error),
              ],
            ),
            if (client != null)
              Text(
                [client.phone, client.email].whereType<String>().join(' · '),
                style: const TextStyle(
                    fontSize: 12.5, color: AppColors.textMuted),
              ),
            if (conv.title != 'Conversation')
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(conv.title,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (conv.contextProductName != null)
                  _miniPill('Produit : ${conv.contextProductName}',
                      AppColors.textPrimary),
                if (conv.contextOrderCode != null)
                  _miniPill('Commande : ${conv.contextOrderCode}',
                      AppColors.textPrimary),
                if (conv.needsHuman)
                  _miniPill('⚠ Intervention humaine demandée',
                      AppColors.error),
              ],
            ),
            const SizedBox(height: 10),
            const Text('Mode de la conversation',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: 'human',
                    icon: Icon(Icons.person_outline, size: 16),
                    label: Text('Humain')),
                ButtonSegment(
                    value: 'robot',
                    icon: Icon(Icons.smart_toy_outlined, size: 16),
                    label: Text('Robot')),
                ButtonSegment(
                    value: 'assistance',
                    icon: Icon(Icons.fact_check_outlined, size: 16),
                    label: Text('Assistance')),
              ],
              selected: {conv.mode},
              onSelectionChanged: _busyAction
                  ? null
                  : (s) => _setMode(s.first),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (conv.mode != 'human')
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.error),
                    onPressed: _busyAction ? null : () => _setMode('human'),
                    icon: const Icon(Icons.pan_tool_alt_outlined, size: 18),
                    label: const Text('Arrêter le robot'),
                  ),
                OutlinedButton.icon(
                  onPressed: _busyAction
                      ? null
                      : () => _robotAction('answer_questions'),
                  icon: const Icon(Icons.smart_toy_outlined, size: 18),
                  label: Text(conv.mode == 'assistance'
                      ? 'Faire préparer la réponse'
                      : 'Faire répondre le robot'),
                ),
                OutlinedButton.icon(
                  onPressed:
                      _busyAction ? null : () => _robotAction('track_order'),
                  icon: const Icon(Icons.local_shipping_outlined, size: 18),
                  label: const Text('Suivi de commande'),
                ),
                OutlinedButton.icon(
                  onPressed:
                      _busyAction ? null : () => _robotAction('contact_client'),
                  icon: const Icon(Icons.mark_email_read_outlined, size: 18),
                  label: const Text('Contacter le client'),
                ),
                OutlinedButton.icon(
                  onPressed:
                      _busyAction ? null : () => _robotAction('transmit_info'),
                  icon: const Icon(Icons.send_outlined, size: 18),
                  label: const Text('Transmettre une info'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniPill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label,
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w800)),
      );

  Widget _draftsPanel() {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 260),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF00695C).withValues(alpha: 0.08),
        border: const Border(top: BorderSide(color: Color(0xFF00695C))),
      ),
      child: ListView(
        shrinkWrap: true,
        children: [
          const Row(
            children: [
              Icon(Icons.fact_check_outlined,
                  size: 18, color: Color(0xFF00695C)),
              SizedBox(width: 8),
              Text('Réponses préparées par le robot — à valider',
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF00695C))),
            ],
          ),
          const SizedBox(height: 8),
          for (final d in _drafts)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF00695C)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.body,
                      style: const TextStyle(
                          fontSize: 14, height: 1.35)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _busyAction
                            ? null
                            : () => _approveDraft(d),
                        icon: const Icon(Icons.check, size: 18),
                        label: const Text('Valider et envoyer'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busyAction ? null : () => _editDraft(d),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Modifier'),
                      ),
                      TextButton.icon(
                        onPressed: _busyAction
                            ? null
                            : () => _post(
                                '/admin/chat/conversations/${widget.conversationId}/drafts/${d.id}/reject',
                                successMsg: 'Brouillon rejeté.'),
                        icon: const Icon(Icons.close, size: 18),
                        label: const Text('Rejeter'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _bubble(ChatMessage m) {
    if (m.isSystem) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.black.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(m.body,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textMuted)),
          ),
        ),
      );
    }
    final mine = m.isAdmin;
    final align = mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: align,
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: 3, left: mine ? 0 : 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  m.isRobot
                      ? Icons.smart_toy_outlined
                      : m.isClient
                          ? Icons.person_outline
                          : Icons.storefront,
                  size: 14,
                  color: _modeColor(m.isRobot ? 'robot' : 'human'),
                ),
                const SizedBox(width: 4),
                Text(
                  m.isRobot
                      ? 'Robot IA'
                      : m.isClient
                          ? (_conv?.client?.fullName ?? 'Client')
                          : 'Moi (admin)',
                  style: const TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth:
                    math.min(MediaQuery.of(context).size.width * 0.78, 640)),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: mine
                    ? AppColors.orange
                    : (m.isRobot ? Colors.white : AppColors.beigeLight),
                borderRadius: BorderRadius.circular(14),
                border: mine
                    ? null
                    : Border.all(
                        color: m.isRobot
                            ? _modeColor('robot').withValues(alpha: 0.5)
                            : AppColors.beigeDark,
                        width: 0.8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (m.mediaUrl != null) ...[
                    GestureDetector(
                      onTap: () => _showPhoto(m.mediaUrl!),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.network(
                          m.mediaUrl!,
                          width: 210,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox(
                            width: 210,
                            height: 120,
                            child: Center(
                              child: Icon(Icons.broken_image_outlined,
                                  color: AppColors.textMuted),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (m.body.trim().isNotEmpty)
                    Text(
                      m.body,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.35,
                        color: mine ? Colors.white : AppColors.textPrimary,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (m.createdAt != null)
                  Text(_time(m.createdAt!),
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.textMuted)),
                if (mine) ...[
                  const SizedBox(width: 6),
                  Icon(
                    m.readAt != null ? Icons.done_all : Icons.done,
                    size: 14,
                    color: m.readAt != null
                        ? AppColors.orangeDark
                        : AppColors.textMuted,
                  ),
                  const SizedBox(width: 3),
                  Text(_receiptLabel(m),
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.textMuted)),
                ],
                if (m.isClient && m.readAt != null) ...[
                  const SizedBox(width: 6),
                  const Text('· lu',
                      style: TextStyle(
                          fontSize: 11, color: AppColors.textMuted)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showPhoto(String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(12),
        child: InteractiveViewer(
          child: Image.network(url,
              errorBuilder: (_, _, _) => const Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white)),
        ),
      ),
    );
  }

  Widget _photoPreview() {
    if (_photoBytes == null) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(_photoBytes!,
                width: 56, height: 56, fit: BoxFit.cover),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text('Photo prête à envoyer',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
          ),
          IconButton(
            tooltip: 'Retirer la photo',
            icon: const Icon(Icons.close),
            onPressed: () => setState(() => _photoBytes = null),
          ),
        ],
      ),
    );
  }

  Widget _inputBar() {
    final canSend =
        !_sending && (_ctrl.text.trim().isNotEmpty || _photoBytes != null);
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: const BoxDecoration(color: AppColors.beigeLight),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: 'Joindre une photo',
              icon: const Icon(Icons.photo_camera_outlined,
                  color: AppColors.orangeDark),
              onPressed: _sending ? null : _pickPhoto,
            ),
            Expanded(
              child: TextField(
                controller: _ctrl,
                minLines: 1,
                maxLines: 5,
                decoration: const InputDecoration(
                    hintText: 'Répondre personnellement au client…'),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 8),
            FloatingActionButton.small(
              onPressed: canSend ? _send : null,
              backgroundColor: AppColors.orange,
              foregroundColor: Colors.white,
              child: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.send),
            ),
          ],
        ),
      ),
    );
  }
}
