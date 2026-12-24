import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models.dart';
import '../providers/auth_provider.dart';
import '../providers/chat_provider.dart';
import '../theme.dart';
import 'orders_screen.dart';
import 'support_chat_screen.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  List<City>? _cities;
  List<TransportCompany>? _companies;
  int? _cityId;
  int? _companyId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = context.read<ApiClient>();
      final auth = context.read<AuthProvider>();
      final cities =
          (await api.get('/transport/cities') as List)
              .map((c) => City.fromJson(c))
              .toList();
      final companies =
          (await api.get('/transport/companies') as List)
              .map((c) => TransportCompany.fromJson(c))
              .toList();
      setState(() {
        _cities = cities;
        _companies = companies;
        _cityId = auth.user?.cityId;
        _companyId = auth.user?.preferredCompanyId;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final error = await context.read<AuthProvider>().updateProfile(
      cityId: _cityId,
      preferredCompanyId: _companyId,
    );
    setState(() => _saving = false);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error ?? 'Profil mis à jour')));
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    final chat = context.watch<ChatProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Mon compte')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: const LinearGradient(
                colors: [AppColors.orange, AppColors.orangeDark],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x24D95D0B),
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: Colors.white,
                  child: Text(
                    (user?.fullName.isNotEmpty == true)
                        ? user!.fullName[0].toUpperCase()
                        : 'A',
                    style: const TextStyle(
                      color: AppColors.orangeDark,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user?.fullName ?? '',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        user?.email ?? user?.phone ?? '',
                        style: const TextStyle(
                          color: Color(0xFFFFE6D5),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _ShortcutTile(
            icon: Icons.shopping_bag_outlined,
            title: 'Mes achats',
            subtitle: 'Historique, détails, transporteurs et avis à donner',
            onTap:
                () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => const OrdersScreen())),
          ),
          const SizedBox(height: 12),
          _ShortcutTile(
            icon: Icons.payment_outlined,
            title: 'En attente de paiement',
            subtitle: 'Reprendre ou annuler une commande déjà créée',
            onTap:
                () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder:
                        (_) => const OrdersScreen(
                          initialFilter: 'pending',
                          title: 'En attente de paiement',
                        ),
                  ),
                ),
          ),
          const SizedBox(height: 16),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap:
                () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const SupportConversationsScreen(),
                  ),
                ),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.beigeLight,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.beigeDark),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.orange.withValues(alpha: 0.15),
                    child: const Icon(
                      Icons.support_agent_outlined,
                      color: AppColors.orangeDark,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Assistance Angevalencia',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          "Discuter avec la boutique : l'assistant répond tout de suite, un administrateur peut prendre le relais.",
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (chat.unreadTotal > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.error,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${chat.unreadTotal}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  const Icon(Icons.chevron_right, color: AppColors.textMuted),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _label('Ville de récupération'),
          DropdownButtonFormField<int>(
            initialValue: _cityId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Choisir votre ville'),
            items:
                (_cities ?? [])
                    .map(
                      (c) => DropdownMenuItem(value: c.id, child: Text(c.name)),
                    )
                    .toList(),
            onChanged: (v) => setState(() => _cityId = v),
          ),
          const SizedBox(height: 14),
          _label('Compagnie de transport préférée (optionnel)'),
          DropdownButtonFormField<int>(
            initialValue: _companyId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Compagnie préférée'),
            hint: const Text('Aucune — choix par défaut'),
            items:
                (_companies ?? [])
                    .map(
                      (c) => DropdownMenuItem(value: c.id, child: Text(c.name)),
                    )
                    .toList(),
            onChanged: (v) => setState(() => _companyId = v),
          ),
          const SizedBox(height: 8),
          Text(
            'Si votre compagnie préférée dessert votre ville, elle sera '
            'pré-sélectionnée à la commande.',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 20),
          FilledButton.tonal(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Enregistrement…' : 'Enregistrer'),
          ),
          const SizedBox(height: 30),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.error,
              side: const BorderSide(color: AppColors.error),
            ),
            onPressed: () => context.read<AuthProvider>().logout(),
            child: const Text('Se déconnecter'),
          ),
        ],
      ),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    ),
  );
}

/// Raccourci personnel fidèle à l'identité orange et blanc.
class _ShortcutTile extends StatelessWidget {
  const _ShortcutTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.beigeLight,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.beigeDark),
        ),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: AppColors.orange.withValues(alpha: 0.15),
              child: Icon(icon, color: AppColors.orangeDark),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}
