import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../theme.dart';
import '../models.dart';

class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen({super.key, this.product, this.categories = const []});

  final Product? product;
  final List<Category> categories;

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _deliveryCtrl;
  late final List<TextEditingController> _imageCtrls;
  late final List<TextEditingController> _sizeCtrls;
  late final List<TextEditingController> _colorCtrls;
  late final List<bool> _uploading;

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
    _priceCtrl =
        TextEditingController(text: p != null ? p.priceXof.toString() : '');
    _deliveryCtrl =
        TextEditingController(text: p?.deliveryDelayText ?? '3 jours');
    _imageCtrls = (p?.images ?? const [''])
        .map((u) => TextEditingController(text: u))
        .toList();
    if (_imageCtrls.length > 5) _imageCtrls.removeRange(5, _imageCtrls.length);
    _uploading = List.generate(_imageCtrls.length, (_) => false);
    _sizeCtrls = ((p != null && p.sizes.isNotEmpty) ? p.sizes : const ['M', 'L', 'XL'])
        .take(6)
        .map((s) => TextEditingController(text: s))
        .toList();
    _colorCtrls = ((p != null && p.colors.isNotEmpty) ? p.colors : const [''])
        .take(8)
        .map((c) => TextEditingController(text: c))
        .toList();
    _categoryId = p?.categoryId ?? widget.categories.firstOrNull?.id;
    _subcategory = p?.subcategory;
    _isFlash = p?.isFlashOffer ?? false;
    _isPromo = p?.hasPromo ?? false;
    _promoCtrl = TextEditingController(text: p?.promoPriceXof?.toString() ?? '');
    _purchasePriceCtrl = TextEditingController(text: p?.purchasePriceXof?.toString() ?? '');
    _receivedQtyCtrl = TextEditingController(text: '');
    _stockTracking = p?.stockTracking ?? true;
    _flashPct = p?.flashDiscountPct ?? 20;
    _flashEnds = p?.flashEndsAt;
    _isPopular = p?.isPopular ?? false;
    _isActive = p?.isActive ?? true;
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
    setState(() =>
        _flashEnds = DateTime(date.year, date.month, date.day, 23, 59, 59));
  }

  Future<void> _pickImage(int index) async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 82,
    );
    if (picked == null || !mounted) return;
    setState(() => _uploading[index] = true);
    final api = context.read<ApiClient>();
    try {
      final bytes = await picked.readAsBytes();
      final res = await api.uploadImage(bytes,
          filename: 'produit_${DateTime.now().millisecondsSinceEpoch}.jpg');
      _imageCtrls[index].text = res['url'] as String;
    } catch (e) {
      if (mounted) _snack('Échec de l’envoi : $e');
    } finally {
      if (mounted) setState(() => _uploading[index] = false);
    }
  }

  Future<void> _save() async {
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
    final images = _imageCtrls.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();
    final sizes = _sizeCtrls.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();
    final colors = _colorCtrls.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();

    final product = Product(
      id: widget.product?.id ?? 0,
      categoryId: _categoryId,
      subcategory: _subcategory,
      name: name,
      description: _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
      priceXof: price,
      promoPriceXof: _isPromo ? int.tryParse(_promoCtrl.text.trim()) : null,
      deliveryDelayText: _deliveryCtrl.text.trim().isEmpty ? '3 jours' : _deliveryCtrl.text.trim(),
      isFlashOffer: _isFlash,
      flashDiscountPct: _flashPct,
      flashEndsAt: _isFlash ? _flashEnds : null,
      isPopular: _isPopular,
      isActive: _isActive,
      images: images,
      sizes: sizes,
      colors: colors,
      purchasePriceXof: int.tryParse(_purchasePriceCtrl.text.replaceAll(' ', '').replaceAll(',', '.')),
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
        title: Text(widget.product == null ? 'Nouveau produit' : 'Modifier le produit'),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _loading ? null : _save,
            style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16)),
            child: _loading
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : Text(widget.product == null ? 'Créer le produit' : 'Enregistrer'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(labelText: 'Nom du produit *'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _categoryId,
            decoration: const InputDecoration(labelText: 'Catégorie'),
            items: widget.categories
                .map((c) => DropdownMenuItem(value: c.id, child: Text(c.name)))
                .toList(),
            onChanged: (v) => setState(() {
              _categoryId = v;
              if (_subcategory != null &&
                  _subcategoryOptions(v).contains(_subcategory) == false) {
                _subcategory = null;
              }
            }),
          ),
          const SizedBox(height: 12),
          if (_subcategoryOptions(_categoryId).isNotEmpty) ...[
            DropdownButtonFormField<String?>(
              initialValue: _subcategory,
              decoration: const InputDecoration(labelText: 'Sous-catégorie'),
              items: [
                const DropdownMenuItem<String?>(
                    value: null, child: Text('Aucune (rattachée au menu parent)')),
                ..._subcategoryOptions(_categoryId).map((s) =>
                    DropdownMenuItem(value: s, child: Text(s))),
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
                labelText: 'Prix (FCFA) *', hintText: '25000'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _purchasePriceCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
                labelText: 'Prix d’achat (FCFA)', hintText: 'Coût fournisseur'),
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
                labelText: 'Délai de livraison', hintText: '3 jours'),
          ),
          const SizedBox(height: 12),
          if (widget.product == null) ...[
            TextField(
              controller: _receivedQtyCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                  labelText: 'Quantité réceptionnée', hintText: 'Stock réellement reçu'),
            ),
            const SizedBox(height: 4),
            const Text('Le robot enregistre automatiquement l’entrée de stock et actualise les quantités.',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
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
            subtitle: Text(_isFlash
                ? (_flashEnds == null
                    ? 'Choisis la réduction % et la date de fin'
                    : '-$_flashPct% en vitrine jusqu\'au ${_flashEnds!.day}/${_flashEnds!.month}')
                : 'Activer l\'offre flash (réduction + date de fin)'),
            value: _isFlash,
            onChanged: (v) => setState(() => _isFlash = v),
          ),
          if (_isFlash) ...[
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: '$_flashPct',
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                        labelText: 'Réduction %', hintText: '20'),
                    onChanged: (v) =>
                        _flashPct = int.tryParse(v) ?? 0,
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
            subtitle: Text(_isPromo
                ? 'Visibilité « Promo » active — prix barré en vitrine'
                : 'Boutique à part sur l’accueil (carrousel Promo)'),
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
                  hintText: 'moins que le prix de base'),
            ),
          const Divider(height: 32),
          Text('Photos',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 2),
          const Text(
            'Touche la miniature ou l’icône galerie pour choisir une image.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 12),
          ..._imageCtrls.asMap().entries.map((e) {
            final index = e.key;
            final ctrl = e.value;
            final url = ctrl.text.trim();
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: _uploading[index]
                        ? null
                        : () => _pickImage(index),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 52,
                        height: 52,
                        color: Colors.black12,
                        child: url.isNotEmpty
                            ? Image.network(
                                url,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    const Icon(Icons.broken_image_outlined,
                                        color: Colors.grey),
                              )
                            : (_uploading[index]
                                ? const Padding(
                                    padding: EdgeInsets.all(15),
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Icon(Icons.add_a_photo_outlined,
                                    color: Colors.grey)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: ctrl,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'Image ${index + 1}',
                        hintText: 'https://…',
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Choisir dans la galerie',
                    onPressed: _uploading[index]
                        ? null
                        : () => _pickImage(index),
                    icon: _uploading[index]
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2))
                        : const Icon(Icons.photo_library_outlined),
                  ),
                  if (_imageCtrls.length > 1)
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline,
                          color: Colors.red),
                      onPressed: () => setState(() {
                        _uploading.removeAt(index);
                        _imageCtrls.removeAt(index);
                      }),
                    ),
                ],
              ),
            );
          }),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _imageCtrls.length >= 5
                  ? null
                  : () => setState(() {
                        _imageCtrls.add(TextEditingController());
                        _uploading.add(false);
                      }),
              icon: const Icon(Icons.add),
              label: const Text('Ajouter une image'),
            ),
          ),
          const Divider(height: 24),
          Text('Tailles disponibles',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ..._sizeCtrls.asMap().entries.map((e) => Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: e.value,
                      decoration: InputDecoration(
                          labelText: 'Taille ${e.key + 1}', hintText: 'M'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline,
                        color: Colors.red),
                    onPressed: () => setState(() {
                      _sizeCtrls.removeAt(e.key);
                    }),
                  ),
                ],
              )),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _sizeCtrls.length >= 6
                  ? null
                  : () => setState(() {
                        _sizeCtrls.add(TextEditingController());
                      }),
              icon: const Icon(Icons.add),
              label: const Text('Ajouter une taille'),
            ),
          ),
          const Divider(height: 24),
          Text('Couleurs disponibles',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ..._colorCtrls.asMap().entries.map((e) => Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: e.value,
                      decoration: InputDecoration(
                          labelText: 'Couleur ${e.key + 1}', hintText: 'Noir'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline,
                        color: Colors.red),
                    onPressed: () => setState(() {
                      _colorCtrls.removeAt(e.key);
                    }),
                  ),
                ],
              )),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _colorCtrls.length >= 8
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
    );
  }
}