import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/admin_auth.dart';
import '../theme.dart';
import 'change_password_screen.dart';

/// Écran « Compte admin » : change son identifiant de connexion
/// (nom, email et/ou téléphone) et accède au code de connexion.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _phoneCtrl;
  final _currentCtrl = TextEditingController();
  bool _loading = false;
  bool _obscure = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final user = context.read<AdminAuth>().user;
    _nameCtrl = TextEditingController(text: user?.fullName ?? '');
    _emailCtrl = TextEditingController(text: user?.email ?? '');
    _phoneCtrl = TextEditingController(text: user?.phone ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _currentCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _save() async {
    setState(() => _error = null);
    final current = _currentCtrl.text;
    final name = _nameCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();

    if (current.isEmpty) {
      setState(() => _error = 'Saisis ton code actuel pour confirmer le changement');
      return;
    }
    if (email.isEmpty && phone.isEmpty) {
      setState(() => _error = 'Garde au moins un identifiant (email ou téléphone)');
      return;
    }

    setState(() => _loading = true);
    try {
      await context
          .read<AdminAuth>()
          .updateProfile(currentPassword: current, fullName: name, email: email, phone: phone);
      if (!mounted) return;
      _snack('Identifiant mis à jour');
      _currentCtrl.clear();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mon compte')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.manage_accounts, size: 64, color: AppColors.orangeDark),
              const SizedBox(height: 12),
              const Text(
                'Ton identifiant sert à te connecter : tu peux y mettre ce que tu veux (téléphone, code, libellé).',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 26),
              TextField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Nom affiché',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Identifiant (téléphone ou code)',
                  hintText: '0102030405',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  hintText: 'admin@angevalencia.ci',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
              ),
              const Divider(height: 32),
              TextField(
                controller: _currentCtrl,
                obscureText: _obscure,
                decoration: const InputDecoration(
                  labelText: 'Code actuel (pour confirmer)',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Afficher',
                        style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
                    Switch(
                      value: !_obscure,
                      onChanged: (v) => setState(() => _obscure = !v),
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: AppColors.error)),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _loading ? null : _save,
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16)),
                child: _loading
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Enregistrer l’identifiant'),
              ),
              const SizedBox(height: 26),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const ChangePasswordScreen())),
                icon: const Icon(Icons.password),
                label: const Text('Changer mon code de connexion'),
                style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}