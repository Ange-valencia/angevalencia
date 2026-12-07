import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models.dart';
import '../providers/chat_provider.dart';
import '../theme.dart';

String _ago(DateTime t) {
  final diff = DateTime.now().difference(t.toLocal());
  if (diff.inMinutes < 1) return "À l'instant";
  if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
  if (diff.inHours < 24) return 'il y a ${diff.inHours} h';
  if (diff.inDays < 7) return 'il y a ${diff.inDays} j';
  final d = t.toLocal();
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _time(DateTime t) {
  final d = t.toLocal();
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Liste des conversations de l'Assistance Angevalencia (écrit uniquement).
class SupportConversationsScreen extends StatefulWidget {
  const SupportConversationsScreen({super.key});

  @override
  State<SupportConversationsScreen> createState() =>
      _SupportConversationsScreenState();
}

class _SupportConversationsScreenState
    extends State<SupportConversationsScreen> {
  Timer? _poll;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ChatProvider>().loadConversations();
    });
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) context.read<ChatProvider>().loadConversations();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _newConversation() async {
    final subjectCtrl = TextEditingController();
    final subject = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouvelle conversation'),
        content: TextField(
          controller: subjectCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Sujet (optionnel)',
            hintText: 'Ex. Question sur un produit, ma commande…',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, subjectCtrl.text.trim()),
              child: const Text('Créer')),
        ],
      ),
    );
    subjectCtrl.dispose();
    if (subject == null || !mounted) return;
    setState(() => _busy = true);
    ChatConversation? created;
    try {
      created = await context.read<ChatProvider>().createConversation(
            subject: subject.isEmpty ? null : subject,
          );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || created == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SupportChatScreen(conversationId: created!.id)));
    if (mounted) context.read<ChatProvider>().loadConversations();
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatProvider>();
    return Scaffold(
      appBar: AppBar(title: const Text('Assistance Angevalencia')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _newConversation,
        backgroundColor: AppColors.orange,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_comment_outlined),
        label: const Text('Nouvelle conversation'),
      ),
      body: _buildBody(chat),
    );
  }

  Widget _buildBody(ChatProvider chat) {
    if (chat.loading && chat.conversations.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (chat.error != null && chat.conversations.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${chat.error}'),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: chat.loadConversations,
                child: const Text('Réessayer')),
          ],
        ),
      );
    }
    if (chat.conversations.isEmpty) {
      return RefreshIndicator(
        onRefresh: chat.loadConversations,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 48),
            const Icon(Icons.support_agent, size: 72, color: AppColors.orange),
            const SizedBox(height: 16),
            const Text(
              'Discutez avec AngeValencia',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              "Posez vos questions sur nos produits, vos commandes ou la "
              "livraison. L'assistant répond tout de suite, et un "
              "administrateur peut prendre le relais à tout moment — "
              "uniquement par écrit, dans l'application.",
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textMuted, height: 1.4),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _busy ? null : _newConversation,
              icon: const Icon(Icons.chat_bubble_outline),
              label: const Text('Démarrer une conversation'),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: chat.loadConversations,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        itemCount: chat.conversations.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final c = chat.conversations[index];
          final last = c.lastMessage;
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
              final provider = context.read<ChatProvider>();
              await Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SupportChatScreen(conversationId: c.id)));
              if (mounted) provider.loadConversations();
            },
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.beigeLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.beigeDark, width: 0.8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.orange.withValues(alpha: 0.15),
                    child: Icon(
                      c.needsHuman
                          ? Icons.person_outline
                          : Icons.smart_toy_outlined,
                      color: AppColors.orangeDark,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(c.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700, fontSize: 15)),
                            ),
                            if (c.lastMessageAt != null)
                              Text(_ago(c.lastMessageAt!),
                                  style: const TextStyle(
                                      fontSize: 11, color: AppColors.textMuted)),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          last?.body.isNotEmpty == true
                              ? last!.body
                              : (last?.mediaUrl != null
                                  ? '📷 Photo'
                                  : 'Conversation ouverte'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: c.unreadForClient > 0
                                ? AppColors.textPrimary
                                : AppColors.textMuted,
                            fontWeight: c.unreadForClient > 0
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _chip(chatModeLabel(c.effectiveMode),
                                AppColors.orange),
                            if (c.isClosed)
                              _chip('Fermée', AppColors.textMuted),
                            if (c.unreadForClient > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.error,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '${c.unreadForClient} non lu${c.unreadForClient > 1 ? 's' : ''}',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _chip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label,
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w700)),
      );
}

/// Écran d'une conversation : messages écrits + photos, reçus
/// envoyé/reçu/lu, demande d'administrateur, reprise après fermeture.
class SupportChatScreen extends StatefulWidget {
  const SupportChatScreen({super.key, required this.conversationId});

  final int conversationId;

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  final _picker = ImagePicker();

  List<ChatMessage> _messages = const [];
  ChatConversation? _conversation;
  bool _loading = true;
  bool _sending = false;
  String? _error;
  Uint8List? _photoBytes;
  String _photoName = 'photo.jpg';
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (mounted && !_sending) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    try {
      final api = context.read<ApiClient>();
      final res = await api.get('/chat/conversations/${widget.conversationId}');
      if (!mounted || res is! Map) return;
      final conv = res['conversation'] is Map
          ? ChatConversation.fromJson(
              Map<String, dynamic>.from(res['conversation'] as Map))
          : null;
      final msgs = ((res['messages'] ?? []) as List)
          .map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)))
          .toList();
      final hadUnread = msgs.any((m) => !m.isMine && m.readAt == null);
      setState(() {
        _conversation = conv;
        _messages = msgs;
        _loading = false;
        _error = null;
      });
      _scrollToBottom();
      if (hadUnread) {
        unawaited(_markRead(msgs));
      }
    } catch (e) {
      if (mounted && !silent) setState(() => _error = '$e');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markRead(List<ChatMessage> msgs) async {
    try {
      await context
          .read<ApiClient>()
          .post('/chat/conversations/${widget.conversationId}/read');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _messages = [
        for (final m in _messages)
          (!m.isMine && m.readAt == null)
              ? ChatMessage(
                  id: m.id,
                  conversationId: m.conversationId,
                  senderType: m.senderType,
                  senderId: m.senderId,
                  senderName: m.senderName,
                  body: m.body,
                  mediaId: m.mediaId,
                  mediaUrl: m.mediaUrl,
                  kind: m.kind,
                  intent: m.intent,
                  status: m.status,
                  deliveredAt: m.deliveredAt ?? DateTime.now(),
                  readAt: DateTime.now(),
                  createdAt: m.createdAt,
                )
              : m,
      ];
    });
    context.read<ChatProvider>().loadConversations();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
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
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Photo impossible : $e')));
      }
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
        final uploaded = await api.uploadImage('/chat/upload', _photoBytes!,
            filename: _photoName);
        mediaId = (uploaded['id'] as num?)?.toInt();
      }
      final res = await api.post(
          '/chat/conversations/${widget.conversationId}/messages',
          body: {
            'body': text,
            if (mediaId != null) 'media_id': mediaId,
          });
      if (!mounted) return;
      _ctrl.clear();
      setState(() {
        _photoBytes = null;
        if (res is Map) {
          if (res['conversation'] is Map) {
            _conversation = ChatConversation.fromJson(Map<String, dynamic>.from(
                res['conversation'] as Map));
          }
          if (res['messages'] is List) {
            _messages = (res['messages'] as List)
                .map((m) =>
                    ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)))
                .toList();
          }
        }
      });
      _scrollToBottom();
      context.read<ChatProvider>().loadConversations();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _requestAdmin() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Parler à un administrateur ?'),
        content: const Text(
            "L'assistant cessera de répondre et un membre de l'équipe "
            "Angevalencia vous répondra ici même, par écrit."),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Demander')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final res = await context
          .read<ApiClient>()
          .post('/chat/conversations/${widget.conversationId}/request-admin');
      if (!mounted || res is! Map) return;
      setState(() {
        if (res['conversation'] is Map) {
          _conversation = ChatConversation.fromJson(
              Map<String, dynamic>.from(res['conversation'] as Map));
        }
        if (res['messages'] is List) {
          _messages = (res['messages'] as List)
              .map((m) =>
                  ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)))
              .toList();
        }
      });
      _scrollToBottom();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Un administrateur va vous répondre ici.')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _reopen() async {
    try {
      final res = await context
          .read<ApiClient>()
          .post('/chat/conversations/${widget.conversationId}/reopen');
      if (!mounted || res is! Map) return;
      setState(() {
        if (res['conversation'] is Map) {
          _conversation = ChatConversation.fromJson(
              Map<String, dynamic>.from(res['conversation'] as Map));
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  String _receiptLabel(ChatMessage m) {
    if (m.readAt != null) return 'Lu';
    if (m.deliveredAt != null) return 'Reçu';
    return 'Envoyé';
  }

  @override
  Widget build(BuildContext context) {
    final conv = _conversation;
    final closed = conv?.isClosed ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text(conv?.title ?? 'Assistance Angevalencia'),
        actions: [
          IconButton(
            tooltip: 'Parler à un administrateur',
            icon: const Icon(Icons.person_add_alt_1_outlined),
            onPressed: closed ? null : _requestAdmin,
          ),
        ],
      ),
      body: Column(
        children: [
          if (conv != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: AppColors.orange.withValues(alpha: 0.10),
              child: Row(
                children: [
                  Icon(
                    conv.effectiveMode == 'robot'
                        ? Icons.smart_toy_outlined
                        : Icons.person_outline,
                    size: 18,
                    color: AppColors.orangeDark,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      conv.effectiveMode == 'robot'
                          ? "Assistant automatique actif. Écrivez « parler à un administrateur » à tout moment."
                          : conv.effectiveMode == 'assistance'
                              ? "Assistant aidé par l'équipe : les réponses sont vérifiées avant envoi."
                              : "Vous discutez avec l'équipe AngeValencia, par écrit.",
                      style: const TextStyle(
                          fontSize: 12.5, color: AppColors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(child: _buildMessages()),
          if (!closed && _photoBytes != null) _photoPreview(),
          if (closed)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              color: AppColors.beigeLight,
              child: FilledButton.icon(
                onPressed: _reopen,
                icon: const Icon(Icons.replay_outlined),
                label: const Text('Reprendre la conversation'),
              ),
            )
          else
            _inputBar(),
        ],
      ),
    );
  }

  Widget _buildMessages() {
    if (_loading && _messages.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$_error'),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('Réessayer')),
          ],
        ),
      );
    }
    if (_messages.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Aucun message pour le moment. Écrivez votre question…',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textMuted)),
        ),
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(12),
      itemCount: _messages.length,
      itemBuilder: (context, index) => _bubble(_messages[index]),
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
    final mine = m.isMine;
    final bubbleColor = mine
        ? AppColors.orange
        : (m.isRobot ? Colors.white : AppColors.beigeLight);
    final align = mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: align,
        children: [
          if (!mine)
            Padding(
              padding: const EdgeInsets.only(bottom: 3, left: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(m.isRobot ? Icons.smart_toy_outlined : Icons.storefront,
                      size: 14, color: AppColors.orangeDark),
                  const SizedBox(width: 4),
                  Text(m.senderName.isNotEmpty ? m.senderName : 'AngeValencia',
                      style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.orangeDark)),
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
                color: bubbleColor,
                borderRadius: BorderRadius.circular(14),
                border: mine
                    ? null
                    : Border.all(color: AppColors.beigeDark, width: 0.8),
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
              errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined,
                  color: Colors.white)),
        ),
      ),
    );
  }

  Widget _photoPreview() {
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
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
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
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Écrivez votre message…',
                ),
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
