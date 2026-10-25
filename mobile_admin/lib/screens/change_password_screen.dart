import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/admin_auth.dart';
import '../theme.dart';

/// Écran pour créer / changer son propre code de connexion admin.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _loading = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _submit() async {
    final current = _currentCtrl.text;
    final newPassword = _newCtrl.text;
    final confirm = _confirmCtrl.text;

    setState(() => _error = null);
    if (current.isEmpty || newPassword.isEmpty || confirm.isEmpty) {
      setState(() => _error = 'Renseigne les 3 champs');
      return;
    }
    if (newPassword.length < 4) {
      setState(() => _error = 'Le nouveau code doit contenir au moins 4 caractères');
      return;
    }
    if (newPassword != confirm) {
      setState(() => _error = 'Les deux nouveaux codes ne correspondent pas');
      return;
    }

    setState(() => _loading = true);
    try {
      await context.read<AdminAuth>().changePassword(current, newPassword);
      if (!mounted) return;
      _snack('Code de connexion mis à jour');
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _error = '$e');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Code de connexion')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.password,
                  size: 64, color: AppColors.orangeDark),
              const SizedBox(height: 12),
              const Text(
                'Crée ou change ton code de connexion administrateur.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 26),
              TextField(
                controller: _currentCtrl,
                obscureText: _obscure,
                decoration: const InputDecoration(
                  labelText: 'Code actuel',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _newCtrl,
                obscureText: _obscure,
                decoration: const InputDecoration(
                  labelText: 'Nouveau code',
                  prefixIcon: Icon(Icons.lock_reset),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _confirmCtrl,
                obscureText: _obscure,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: 'Confirmer le nouveau code',
                  prefixIcon: Icon(Icons.lock_reset),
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
                onPressed: _loading ? null : _submit,
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16)),
                child: _loading
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Enregistrer le nouveau code'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}