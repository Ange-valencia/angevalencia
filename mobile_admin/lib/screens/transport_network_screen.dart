import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../theme.dart';

class TransportNetworkScreen extends StatefulWidget {
  const TransportNetworkScreen({super.key});

  @override
  State<TransportNetworkScreen> createState() => _TransportNetworkScreenState();
}

class _TransportNetworkScreenState extends State<TransportNetworkScreen> {
  final _cityController = TextEditingController();
  final List<Map<String, dynamic>> _companies = [];
  final SplayTreeSet<String> _cityNames = SplayTreeSet<String>(
    (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
  );
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cityController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response =
          await context.read<ApiClient>().get(
                '/admin/transport/network',
                noCache: true,
              )
              as Map;
      final cities = (response['cities'] as List? ?? const []).map(
        (entry) => (entry as Map)['name'].toString(),
      );
      final companies =
          (response['companies'] as List? ?? const [])
              .map((entry) => Map<String, dynamic>.from(entry as Map))
              .toList();
      if (!mounted) return;
      setState(() {
        _cityNames
          ..clear()
          ..addAll(cities);
        _companies
          ..clear()
          ..addAll(companies);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  void _addCity() {
    final name = _cityController.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.isEmpty) return;
    final alreadyExists = _cityNames.any(
      (city) => city.toLowerCase() == name.toLowerCase(),
    );
    if (alreadyExists) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cette ville est déjà dans la liste.')),
      );
      return;
    }
    setState(() {
      _cityNames.add(name);
      _cityController.clear();
    });
  }

  Future<void> _editCompany(Map<String, dynamic> company) async {
    final selected = Set<String>.from(
      company['city_names'] as List? ?? const [],
    );
    await showDialog<void>(
      context: context,
      builder:
          (dialogContext) => StatefulBuilder(
            builder:
                (context, setDialogState) => AlertDialog(
                  title: Text('Villes desservies par ${company['name']}'),
                  content: SizedBox(
                    width: 480,
                    height: 420,
                    child:
                        _cityNames.isEmpty
                            ? const Center(
                              child: Text('Ajoutez d’abord une ville.'),
                            )
                            : ListView(
                              children: [
                                for (final city in _cityNames)
                                  CheckboxListTile(
                                    value: selected.contains(city),
                                    title: Text(city),
                                    dense: true,
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    onChanged:
                                        (checked) => setDialogState(() {
                                          if (checked == true) {
                                            selected.add(city);
                                          } else {
                                            selected.remove(city);
                                          }
                                        }),
                                  ),
                              ],
                            ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Annuler'),
                    ),
                    FilledButton(
                      onPressed: () {
                        setState(() {
                          company['city_names'] = _cityNames
                              .where(selected.contains)
                              .toList(growable: false);
                        });
                        Navigator.pop(dialogContext);
                      },
                      child: const Text('Appliquer'),
                    ),
                  ],
                ),
          ),
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final response =
          await context.read<ApiClient>().put(
                '/admin/transport/network',
                body: {
                  'companies': [
                    for (final company in _companies)
                      {
                        'company_id': company['id'],
                        'city_names': company['city_names'],
                      },
                  ],
                },
              )
              as Map;
      final cities = (response['cities'] as List? ?? const []).map(
        (entry) => (entry as Map)['name'].toString(),
      );
      final companies =
          (response['companies'] as List? ?? const [])
              .map((entry) => Map<String, dynamic>.from(entry as Map))
              .toList();
      if (!mounted) return;
      setState(() {
        _cityNames
          ..clear()
          ..addAll(cities);
        _companies
          ..clear()
          ..addAll(companies);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Réseau de transport enregistré.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Enregistrement impossible : $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Villes et transporteurs')),
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _load,
                      child: const Text('Réessayer'),
                    ),
                  ],
                ),
              )
              : ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.beigeLight,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: AppColors.orange.withValues(alpha: 0.25),
                      ),
                    ),
                    child: const Text(
                      'Les produits sont disponibles en Côte d’Ivoire. Configurez les villes desservies par UTB, CTE et SBTA pour proposer les bons choix au moment de la commande.',
                      style: TextStyle(height: 1.4),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Destinations (${_cityNames.length})',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _cityController,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Ajouter une ville',
                            prefixIcon: Icon(Icons.location_city_outlined),
                          ),
                          onSubmitted: (_) => _addCity(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: 'Ajouter la ville',
                        onPressed: _addCity,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  for (final company in _companies)
                    Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 8,
                        ),
                        leading: const CircleAvatar(
                          backgroundColor: AppColors.beigeLight,
                          child: Icon(
                            Icons.local_shipping_outlined,
                            color: AppColors.orangeDark,
                          ),
                        ),
                        title: Text(
                          company['name'].toString(),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          '${(company['city_names'] as List? ?? const []).length} ville(s) desservie(s)',
                        ),
                        trailing: const Icon(Icons.edit_location_alt_outlined),
                        onTap: () => _editCompany(company),
                      ),
                    ),
                ],
              ),
      bottomNavigationBar:
          _loading || _error != null
              ? null
              : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon:
                        _saving
                            ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                            : const Icon(Icons.save_outlined),
                    label: Text(
                      _saving ? 'Enregistrement…' : 'Enregistrer le réseau',
                    ),
                  ),
                ),
              ),
    );
  }
}
