import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/auto_refresh.dart';
import '../core/responsive.dart';
import '../theme.dart';
import '../models.dart';

class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen({
    super.key,
    this.product,
    this.categories = const [],
  });

  final Product? product;
  final List<Category> categories;

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen>
    with AutoRefresh<ProductFormScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _deliveryCtrl;
  late final List<TextEditingController> _imageCtrls;
  late final List<TextEditingController> _sizeCtrls;
  late final List<TextEditingController> _colorCtrls;

  /// Emplacements d'images identifiés par une clé stable (les indices
  /// glissent lors d'une suppression pendant un envoi : jamais d'écriture
  /// dans le mauvais slot). Aucune troncature des images existantes.
  static const int _maxSlotImages = 10;
  static const Set<String> _allowedExts = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'heic',
    'heif',
  };
  final List<int> _slotKeys = [];
  final Set<int> _uploadingKeys = {};
  final Map<int, Uint8List> _localPreviews = {};
  int _nextSlotKey = 0;

  late int? _categoryId;
  late String? _subcategory;
  late bool _isFlash;
  late bool _isPromo;
  late final TextEditingController _promoCtrl;
  late final TextEditingController _purchasePriceCtrl;
  late final TextEditingController _receivedQtyCtrl;
  late bool _stockTracking;
  late int _flashPct;
  DateTime? _flashEnds;
  late bool _isPopular;
  late bool _isActive;

  bool _loading = false;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _descCtrl = TextEditingController(text: p?.description ?? '');
    _priceCtrl = TextEditingController(
      text: p != null ? p.priceXof.toString() : '',
    );
    _deliveryCtrl = TextEditingController(
      text: p?.deliveryDelayText ?? 'À confirmer',
    );
    final initialUrls =
        (p != null && p.images.isNotEmpty) ? p.images : const [''];
    _imageCtrls = [];
    for (final u in initialUrls) {
      _imageCtrls.add(TextEditingController(text: u));
      _slotKeys.add(_nextSlotKey++);
    }
    _sizeCtrls =
        ((p != null && p.sizes.isNotEmpty) ? p.sizes : const ['M', 'L', 'XL'])
            .take(6)
            .map((s) => TextEditingController(text: s))
            .toList();
    _colorCtrls =
        ((p != null && p.colors.isNotEmpty) ? p.colors : const [''])
            .take(8)
            .map((c) => TextEditingController(text: c))
            .toList();
    _categoryId = p?.categoryId ?? widget.categories.firstOrNull?.id;
    _subcategory = p?.subcategory;
    _isFlash = p?.isFlashOffer ?? false;
    _isPromo = p?.hasPromo ?? false;
    _promoCtrl = TextEditingController(
      text: p?.promoPriceXof?.toString() ?? '',
    );
    _purchasePriceCtrl = TextEditingController(
      text: p?.purchasePriceXof?.toString() ?? '',
    );
    _receivedQtyCtrl = TextEditingController(text: '');
    _stockTracking = p?.stockTracking ?? true;
    _flashPct = p?.flashDiscountPct ?? 20;
    _flashEnds = p?.flashEndsAt;
    _isPopular = p?.isPopular ?? false;
    _isActive = p?.isActive ?? true;
    _initialSignature = _signature();
    if (p != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshFromServer());
    }
  }

  /// Signature des champs modifiables : sert à ne jamais écraser une saisie.
  String _signature() => [
    _nameCtrl.text,
    _descCtrl.text,
    _priceCtrl.text,
    _deliveryCtrl.text,
    _promoCtrl.text,
    _purchasePriceCtrl.text,
    '$_isFlash',
    '$_isPromo',
    '$_stockTracking',
    '$_isPopular',
    '$_isActive',
    '$_categoryId',
    '$_subcategory',
    '${_flashEnds?.millisecondsSinceEpoch}',
    ..._imageCtrls.map((c) => c.text),
  ].join('|');
  late String _initialSignature;

  /// Formulaire ouvert longtemps : on le garde synchronisé avec le serveur,
  /// mais uniquement si l'admin n'a encore rien modifié.
  @override
  Duration get autoRefreshInterval => const Duration(seconds: 30);

  @override
  Future<void> onAutoRefresh() async {
    if (_loading || _uploadingKeys.isNotEmpty) return;
    if (_signature() != _initialSignature) return;
    await _refreshFromServer();
  }

  /// Recharge les détails du produit depuis le serveur à l'ouverture et
  /// périodiquement. Les champs déjà modifiés par l'utilisateur ne sont
  /// jamais écrasés.
  Future<void> _refreshFromServer() async {
    final id = widget.product?.id;
    if (id == null) return;
    try {
      final res =
          await context.read<ApiClient>().get(
                '/admin/products',
                noCache: true,
                timeout: const Duration(seconds: 15),
              )
              as List;
      final fresh =
          res
              .map((p) => Product.fromJson(p))
              .where((p) => p.id == id)
              .firstOrNull;
      if (!mounted || fresh == null) return;
      if (_signature() != _initialSignature) {
        if (fresh.name != widget.product!.name ||
            fresh.priceXof != widget.product!.priceXof ||
            fresh.isActive != widget.product!.isActive) {
          _snack(
            'Ce produit a été modifié ailleurs : tes saisies sont conservées.',
          );
        }
        return;
      }
      setState(() {
        _nameCtrl.text = fresh.name;
        _descCtrl.text = fresh.description ?? '';
        _priceCtrl.text = fresh.priceXof.toString();
        _deliveryCtrl.text = fresh.deliveryDelayText;
        _promoCtrl.text = fresh.promoPriceXof?.toString() ?? '';
        _purchasePriceCtrl.text = fresh.purchasePriceXof?.toString() ?? '';
        _isFlash = fresh.isFlashOffer;
        _isPromo = fresh.hasPromo;
        _flashPct = fresh.flashDiscountPct ?? _flashPct;
        _flashEnds = fresh.flashEndsAt;
        _stockTracking = fresh.stockTracking;
        _isPopular = fresh.isPopular;
        _isActive = fresh.isActive;
        _categoryId = fresh.categoryId;
        _subcategory = fresh.subcategory;
        _syncImageSlots(fresh.images);
      });
      _initialSignature = _signature();
    } catch (_) {
      // Hors ligne : le formulaire reste sur les données déjà chargées.
    }
  }

  /// Aligne les emplacements d'images sur la version serveur. Appelé seulement
  /// quand l'admin n'a rien saisi (signature inchangée) : jamais d'écrasement
  /// d'un envoi ou d'une URL éditée à la main.
  void _syncImageSlots(List<String> freshImages) {
    if (_uploadingKeys.isNotEmpty) return;
    final next = freshImages.where((u) => u.trim().isNotEmpty).toList();
    final current =
        _imageCtrls
            .map((c) => c.text.trim())
            .where((t) => t.isNotEmpty)
            .toList();
    if (listEquals(current, next)) return;
    while (_imageCtrls.length < next.length) {
      _imageCtrls.add(TextEditingController());
      _slotKeys.add(_nextSlotKey++);
    }
    for (var i = 0; i < next.length; i++) {
      _imageCtrls[i].text = next[i];
    }
    // Slots en trop : retirés par la fin, jamais pendant un envoi.
    while (_imageCtrls.length > next.length && _imageCtrls.length > 1) {
      final key = _slotKeys.removeLast();
      final ctrl = _imageCtrls.removeLast();
      _uploadingKeys.remove(key);
      _localPreviews.remove(key);
      // Libération après la reconstruction : le champ encore affiché dans
      // cette frame ne doit pas utiliser un contrôleur disposé.
      WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.dispose());
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _priceCtrl.dispose();
    _deliveryCtrl.dispose();
    for (final c in _imageCtrls) {
      c.dispose();
    }
    for (final c in _sizeCtrls) {
      c.dispose();
    }
    for (final c in _colorCtrls) {
      c.dispose();
    }
    _promoCtrl.dispose();
    _purchasePriceCtrl.dispose();
    _receivedQtyCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFlashEnd() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _flashEnds ?? DateTime.now(),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null) return;
    setState(
      () => _flashEnds = DateTime(date.year, date.month, date.day, 23, 59, 59),
    );
  }

  Future<void> _pickImage(int key) async {
    final api = context.read<ApiClient>();
    XFile? picked;
    try {
      picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 82,
      );
    } catch (e) {
      if (mounted) _snack('Sélection d\'image impossible : $e');
      return;
    }
    if (picked == null) {
      if (mounted) _snack('Aucune image sélectionnée');
      return;
    }
    if (!mounted) return;

    // Validation locale souple (le serveur tranche définitivement sur les octets).
    final rawName = picked.name.split(RegExp(r'[/\\]')).last.trim();
    final ext =
        rawName.contains('.') ? rawName.split('.').last.toLowerCase() : '';
    final mime = (picked.mimeType ?? '').toLowerCase();
    final extOk = ext.isEmpty || _allowedExts.contains(ext);
    final mimeOk =
        mime.isEmpty ||
        mime.startsWith('image/'); // JPG/PNG/WebP/HEIC/HEIF etc.
    if (!extOk && !mimeOk) {
      _snack(
        'Format non reconnu. Formats acceptés : JPG, PNG, WebP, HEIC. '
        'Choisissez une autre photo.',
      );
      return;
    }

    Uint8List bytes;
    try {
      bytes = await picked.readAsBytes();
    } catch (e) {
      if (mounted) _snack('Lecture de l\'image impossible : $e');
      return;
    }
    if (!mounted) return;
    if (bytes.length > 15 * 1024 * 1024) {
      _snack('Image trop lourde (max 15 Mo) — réduis la photo');
      return;
    }

    // Aperçu local immédiat, avant même la fin de l'envoi.
    setState(() {
      _uploadingKeys.add(key);
      _localPreviews[key] = bytes;
    });

    final safeExt =
        _allowedExts.contains(ext)
            ? ext
            : (mime == 'image/png'
                ? 'png'
                : mime == 'image/webp'
                ? 'webp'
                : (mime == 'image/heic' || mime == 'image/heif')
                ? 'heic'
                : 'jpg');
    final filename =
        rawName.isEmpty
            ? 'produit_${DateTime.now().millisecondsSinceEpoch}.$safeExt'
            : (ext.isEmpty
                ? '$rawName.$safeExt'
                : rawName.replaceAll(RegExp(r'\s+'), '_'));
    final contentType =
        mime.isNotEmpty && mime.startsWith('image/')
            ? mime
            : switch (safeExt) {
              'png' => 'image/png',
              'webp' => 'image/webp',
              'heic' => 'image/heic',
              'heif' => 'image/heif',
              _ => 'image/jpeg',
            };

    try {
      final res = await api.uploadImage(
        bytes,
        filename: filename,
        contentType: contentType,
      );
      final index = _slotKeys.indexOf(key);
      final url =
          (res['url'] ?? (res['id'] != null ? '/api/media/${res['id']}' : null))
              ?.toString();
      if (index >= 0 && url != null && url.isNotEmpty && mounted) {
        // Forme canonique stockée : relative /api/media/{id}.
        _imageCtrls[index].text = ApiClient.canonicalMediaPath(url) ?? url;
      } else if (mounted) {
        _snack('Envoi terminé sans URL d\'image : recommencez');
      }
    } catch (e) {
      if (mounted) _snack('Échec de l’envoi : $e');
    } finally {
      if (mounted) setState(() => _uploadingKeys.remove(key));
    }
  }

  Future<void> _save() async {
    if (_uploadingKeys.isNotEmpty) {
      _snack('Attends la fin de l\'envoi des images avant d\'enregistrer');
      return;
    }
    final name = _nameCtrl.text.trim();
    final priceText = _priceCtrl.text.replaceAll(' ', '').replaceAll(',', '.');
    final price = int.tryParse(priceText);
    if (name.isEmpty || price == null || price <= 0) {
      _snack('Renseigne au moins le nom et un prix valide');
      return;
    }
    if (widget.categories.isEmpty) {
      _snack('Crée d\'abord une catégorie dans « Catégories » du menu');
      return;
    }
    if (_categoryId == null) {
      _snack('Choisis la catégorie de ce produit');
      return;
    }
    if (_isFlash && (_flashEnds == null || _flashPct < 1 || _flashPct > 90)) {
      _snack('Offre flash : choisis la réduction % et une date de fin');
      return;
    }
    final images = <String>[];
    for (final c in _imageCtrls) {
      final trimmed = c.text.trim();
      if (trimmed.isEmpty) continue;
      final canonical = ApiClient.canonicalMediaPath(trimmed) ?? trimmed;
      if (!images.contains(canonical)) images.add(canonical);
    }
    final sizes =
        _sizeCtrls
            .map((c) => c.text.trim())
            .where((s) => s.isNotEmpty)
            .toList();
    final colors =
        _colorCtrls
            .map((c) => c.text.trim())
            .where((s) => s.isNotEmpty)
            .toList();

    final product = Product(
      id: widget.product?.id ?? 0,
      categoryId: _categoryId,
      subcategory: _subcategory,
      name: name,
      description: _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
      priceXof: price,
      promoPriceXof: _isPromo ? int.tryParse(_promoCtrl.text.trim()) : null,
      deliveryDelayText:
          _deliveryCtrl.text.trim().isEmpty
              ? 'À confirmer'
              : _deliveryCtrl.text.trim(),
      isFlashOffer: _isFlash,
      flashDiscountPct: _flashPct,
      flashEndsAt: _isFlash ? _flashEnds : null,
      isPopular: _isPopular,
      isActive: _isActive,
      images: images,
      sizes: sizes,
      colors: colors,
      purchasePriceXof: int.tryParse(
        _purchasePriceCtrl.text.replaceAll(' ', '').replaceAll(',', '.'),
      ),
      stockTracking: _stockTracking,
    );

    setState(() => _loading = true);
    try {
      final api = context.read<ApiClient>();
      final body = product.toJson();
      final received = int.tryParse(_receivedQtyCtrl.text.trim()) ?? 0;
      if (widget.product == null) {
        if (received > 0) body['initial_stock'] = received;
        await api.post('/admin/products', body: body);
      } else {
        await api.put('/admin/products/${widget.product!.id}', body: body);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        _snack('$e');
      }
    }
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  /// Sous-catégories disponibles pour la catégorie sélectionnée.
  List<String> _subcategoryOptions(int? categoryId) {
    if (categoryId == null) return const [];
    final cat = widget.categories.where((c) => c.id == categoryId).firstOrNull;
    return cat?.subcategories ?? const [];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.product == null ? 'Nouveau produit' : 'Modifier le produit',
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: CenteredWidth(
          maxWidth: 880,
          expandHeight: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton(
              onPressed: (_loading || _uploadingKeys.isNotEmpty) ? null : _save,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              child:
                  _loading
                      ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                      : Text(
                        widget.product == null
                            ? 'Créer le produit'
                            : 'Enregistrer',
                      ),
            ),
          ),
        ),
      ),
      body: CenteredWidth(
        maxWidth: 880,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.beigeLight,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppColors.orange.withValues(alpha: 0.25),
                ),
              ),
              child: const Text(
                'Ce produit doit être disponible en Côte d’Ivoire. Le client paie son prix dans l’application; les frais de transport sont réglés directement à la compagnie au retrait.',
                style: TextStyle(fontSize: 13, height: 1.4),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Nom du produit *'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              // initialValue n'est lu qu'à la création : la clé force la
              // reconstruction quand le serveur change la valeur.
              key: ValueKey(_categoryId),
              initialValue: _categoryId,
              decoration: const InputDecoration(labelText: 'Catégorie'),
              items:
                  widget.categories
                      .map(
                        (c) =>
                            DropdownMenuItem(value: c.id, child: Text(c.name)),
                      )
                      .toList(),
              onChanged:
                  (v) => setState(() {
                    _categoryId = v;
                    if (_subcategory != null &&
                        _subcategoryOptions(v).contains(_subcategory) ==
                            false) {
                      _subcategory = null;
                    }
                  }),
            ),
            const SizedBox(height: 12),
            if (_subcategoryOptions(_categoryId).isNotEmpty) ...[
              DropdownButtonFormField<String?>(
                key: ValueKey(_subcategory),
                initialValue: _subcategory,
                decoration: const InputDecoration(labelText: 'Sous-catégorie'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Aucune (rattachée au menu parent)'),
                  ),
                  ..._subcategoryOptions(
                    _categoryId,
                  ).map((s) => DropdownMenuItem(value: s, child: Text(s))),
                ],
                onChanged: (v) => setState(() => _subcategory = v),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _priceCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Prix (FCFA) *',
                hintText: '25000',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _purchasePriceCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Prix d’achat (FCFA)',
                hintText: 'Coût fournisseur',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Description',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _deliveryCtrl,
              decoration: const InputDecoration(
                labelText: 'Délai indicatif de préparation',
                hintText: 'À confirmer',
              ),
            ),
            const SizedBox(height: 12),
            if (widget.product == null) ...[
              TextField(
                controller: _receivedQtyCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Quantité réceptionnée',
                  hintText: 'Stock réellement reçu',
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Le robot enregistre automatiquement l’entrée de stock et actualise les quantités.',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ],
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Suivi de stock (robot)'),
              subtitle: const Text('Déduction auto, anti-rupture, prévisions'),
              value: _stockTracking,
              onChanged: (v) => setState(() => _stockTracking = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Produit populaire'),
              value: _isPopular,
              onChanged: (v) => setState(() => _isPopular = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Actif (visible dans l’app client)'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Offre Flash'),
              subtitle: Text(
                _isFlash
                    ? (_flashEnds == null
                        ? 'Choisis la réduction % et la date de fin'
                        : '-$_flashPct% en vitrine jusqu\'au ${_flashEnds!.day}/${_flashEnds!.month}')
                    : 'Activer l\'offre flash (réduction + date de fin)',
              ),
              value: _isFlash,
              onChanged: (v) => setState(() => _isFlash = v),
            ),
            if (_isFlash) ...[
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: ValueKey(_flashPct),
                      initialValue: '$_flashPct',
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Réduction %',
                        hintText: '20',
                      ),
                      onChanged: (v) => _flashPct = int.tryParse(v) ?? 0,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickFlashEnd,
                      icon: const Icon(Icons.event),
                      label: Text(
                        _flashEnds == null
                            ? 'Choisir la fin'
                            : 'Fin : ${_flashEnds!.day}/${_flashEnds!.month}',
                      ),
                    ),
                  ),
                ],
              ),
              if (_flashEnds != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'L’offre se terminera le '
                    '${_flashEnds!.day.toString().padLeft(2, '0')}/'
                    '${_flashEnds!.month.toString().padLeft(2, '0')} à 23:59',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
            ],
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Offre Promo'),
              subtitle: Text(
                _isPromo
                    ? 'Visibilité « Promo » active — prix barré en vitrine'
                    : 'Boutique à part sur l’accueil (carrousel Promo)',
              ),
              value: _isPromo,
              onChanged: (v) => setState(() => _isPromo = v),
            ),
            if (_isPromo)
              TextField(
                controller: _promoCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Prix promo (FCFA) *',
                  hintText: 'moins que le prix de base',
                ),
              ),
            const Divider(height: 32),
            Text('Photos', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 2),
            const Text(
              'Touche la miniature ou l’icône galerie pour choisir une image.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            ..._imageCtrls.asMap().entries.map((e) {
              final index = e.key;
              final ctrl = e.value;
              final key = _slotKeys[index];
              final uploading = _uploadingKeys.contains(key);
              final localBytes = _localPreviews[key];
              final url = ctrl.text.trim();
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: uploading ? null : () => _pickImage(key),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 52,
                          height: 52,
                          color: Colors.black12,
                          child:
                              localBytes != null
                                  ? Image.memory(localBytes, fit: BoxFit.cover)
                                  : url.isNotEmpty
                                  ? Image.network(
                                    ApiClient.resolveMediaUrl(
                                      url,
                                      ApiClient.baseUrl,
                                    ),
                                    fit: BoxFit.cover,
                                    loadingBuilder:
                                        (_, child, progress) =>
                                            progress == null
                                                ? child
                                                : const Padding(
                                                  padding: EdgeInsets.all(15),
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                ),
                                    errorBuilder:
                                        (_, __, ___) => const Icon(
                                          Icons.broken_image_outlined,
                                          color: Colors.grey,
                                        ),
                                  )
                                  : (uploading
                                      ? const Padding(
                                        padding: EdgeInsets.all(15),
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                      : const Icon(
                                        Icons.add_a_photo_outlined,
                                        color: Colors.grey,
                                      )),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: ctrl,
                        onChanged: (_) {
                          // Édition manuelle : l'aperçu local ne correspond
                          // plus au texte, on revient à l'aperçu réseau.
                          _localPreviews.remove(key);
                          setState(() {});
                        },
                        decoration: InputDecoration(
                          labelText: 'Image ${index + 1}',
                          hintText: 'https://…',
                          isDense: true,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Choisir dans la galerie',
                      onPressed: uploading ? null : () => _pickImage(key),
                      icon:
                          uploading
                              ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                              : const Icon(Icons.photo_library_outlined),
                    ),
                    if (_imageCtrls.length > 1)
                      IconButton(
                        icon: const Icon(
                          Icons.remove_circle_outline,
                          color: Colors.red,
                        ),
                        onPressed:
                            uploading
                                ? null
                                : () => setState(() {
                                  ctrl.dispose();
                                  _imageCtrls.removeAt(index);
                                  _slotKeys.removeAt(index);
                                  _uploadingKeys.remove(key);
                                  _localPreviews.remove(key);
                                }),
                      ),
                  ],
                ),
              );
            }),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed:
                    _imageCtrls.length >= _maxSlotImages
                        ? null
                        : () => setState(() {
                          _imageCtrls.add(TextEditingController());
                          _slotKeys.add(_nextSlotKey++);
                        }),
                icon: const Icon(Icons.add),
                label: const Text('Ajouter une image'),
              ),
            ),
            const Divider(height: 24),
            Text(
              'Tailles disponibles',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ..._sizeCtrls.asMap().entries.map(
              (e) => Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: e.value,
                      decoration: InputDecoration(
                        labelText: 'Taille ${e.key + 1}',
                        hintText: 'M',
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.remove_circle_outline,
                      color: Colors.red,
                    ),
                    onPressed:
                        () => setState(() {
                          _sizeCtrls.removeAt(e.key);
                        }),
                  ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed:
                    _sizeCtrls.length >= 6
                        ? null
                        : () => setState(() {
                          _sizeCtrls.add(TextEditingController());
                        }),
                icon: const Icon(Icons.add),
                label: const Text('Ajouter une taille'),
              ),
            ),
            const Divider(height: 24),
            Text(
              'Couleurs disponibles',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ..._colorCtrls.asMap().entries.map(
              (e) => Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: e.value,
                      decoration: InputDecoration(
                        labelText: 'Couleur ${e.key + 1}',
                        hintText: 'Noir',
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.remove_circle_outline,
                      color: Colors.red,
                    ),
                    onPressed:
                        () => setState(() {
                          _colorCtrls.removeAt(e.key);
                        }),
                  ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed:
                    _colorCtrls.length >= 8
                        ? null
                        : () => setState(() {
                          _colorCtrls.add(TextEditingController());
                        }),
                icon: const Icon(Icons.add),
                label: const Text('Ajouter une couleur'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
