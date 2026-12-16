import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../theme.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _loginCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  bool _registerMode = false;
  bool _codeSent = false;
  String _sentIdentifier = '';
  String _sentEmail = '';

  @override
  void dispose() {
    _loginCtrl.dispose();
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  String _normalizePhone(String value) {
    final raw = value.trim().replaceAll(RegExp(r'[^0-9+]'), '');
    if (raw.isEmpty) return raw;
    if (raw.startsWith('+')) return raw;
    if (raw.startsWith('225')) return '+$raw';
    return '+225$raw';
  }

  String _identifier() {
    var identifier = _loginCtrl.text.trim();
    if (!identifier.contains('@')) {
      identifier = identifier.replaceAll(RegExp(r'[^0-9+]'), '');
    }
    return identifier;
  }

  void _switchMode(bool register) {
    setState(() {
      _registerMode = register;
      _codeSent = false;
      _codeCtrl.clear();
      _sentIdentifier = '';
      _sentEmail = '';
    });
  }

  Future<void> _submit() async {
    if (_codeSent) {
      await _verifyCode();
    } else {
      await _requestCode();
    }
  }

  Future<void> _requestCode() async {
    final auth = context.read<AuthProvider>();
    if (_registerMode) {
      final name = _nameCtrl.text.trim();
      final email = _emailCtrl.text.trim();
      final phone = _normalizePhone(_phoneCtrl.text);
      if (name.length < 2) {
        _snack('Indique ton nom et prénom');
        return;
      }
      if (!email.contains('@') || !email.contains('.')) {
        _snack('Adresse e-mail invalide');
        return;
      }
      if (phone.replaceAll(RegExp(r'[^0-9]'), '').length < 8) {
        _snack('Numéro de téléphone invalide');
        return;
      }
      _sentEmail = email;
      final ok = await auth.requestRegistrationCode(
        fullName: name,
        email: email,
        phone: phone,
      );
      if (!mounted) return;
      if (ok) {
        setState(() => _codeSent = true);
        _snack('Code envoyé. Vérifie ta boîte e-mail.');
      } else {
        _snack(auth.error ?? "Impossible d'envoyer le code");
      }
    } else {
      final identifier = _identifier();
      if (identifier.isEmpty) {
        _snack('Entre ton e-mail ou ton numéro de téléphone');
        return;
      }
      _sentIdentifier = identifier;
      final ok = await auth.requestLoginCode(identifier: identifier);
      if (!mounted) return;
      if (ok) {
        setState(() => _codeSent = true);
        _snack('Code envoyé. Vérifie ta boîte e-mail.');
      } else {
        _snack(auth.error ?? "Impossible d'envoyer le code");
      }
    }
  }

  Future<void> _verifyCode() async {
    final auth = context.read<AuthProvider>();
    final code = _codeCtrl.text.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(code)) {
      _snack('Saisis le code à 4 chiffres');
      return;
    }
    final ok =
        _registerMode
            ? await auth.verifyRegistrationCode(email: _sentEmail, code: code)
            : await auth.verifyLoginCode(
              identifier: _sentIdentifier,
              code: code,
            );
    if (!ok && mounted) {
      _snack(auth.error ?? 'Code incorrect');
    }
  }

  void _modify() {
    setState(() {
      _codeSent = false;
      _codeCtrl.clear();
      _sentIdentifier = '';
      _sentEmail = '';
    });
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(
                    Icons.directions_boat_filled,
                    size: 64,
                    color: AppColors.orange,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'AngeValencia',
                    textAlign: TextAlign.center,
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 28),

                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Connexion')),
                      ButtonSegment(value: true, label: Text('Inscription')),
                    ],
                    selected: {_registerMode},
                    onSelectionChanged: (s) => _switchMode(s.first),
                  ),
                  const SizedBox(height: 20),

                  if (_registerMode) ...[
                    TextField(
                      controller: _nameCtrl,
                      enabled: !_codeSent,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Nom et prénom',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _emailCtrl,
                      enabled: !_codeSent,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Adresse e-mail',
                        prefixIcon: Icon(Icons.mail_outline),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _phoneCtrl,
                      enabled: !_codeSent,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Numéro de téléphone',
                        prefixIcon: Text(
                          '🇨🇮',
                          style: TextStyle(fontSize: 20),
                        ),
                      ),
                    ),
                  ] else ...[
                    TextField(
                      controller: _loginCtrl,
                      enabled: !_codeSent,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'E-mail ou numéro de téléphone',
                        prefixIcon: Icon(Icons.person_search_outlined),
                      ),
                    ),
                  ],
                  if (_codeSent) ...[
                    const SizedBox(height: 14),
                    Center(
                      child: SizedBox(
                        width: 160,
                        child: TextField(
                          controller: _codeCtrl,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          maxLength: 4,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 8,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Code à 4 chiffres',
                            counterText: '',
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        TextButton(
                          onPressed: auth.loading ? null : _modify,
                          child: const Text('Modifier'),
                        ),
                        TextButton(
                          onPressed: auth.loading ? null : _requestCode,
                          child: const Text('Renvoyer le code'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  Text(
                    _codeSent
                        ? (_registerMode
                            ? 'Saisis le code reçu par e-mail pour activer ton compte.'
                            : 'Saisis le code reçu par e-mail pour te connecter.')
                        : _registerMode
                        ? 'Un code à 4 chiffres sera envoyé par e-mail pour '
                            'vérifier ton adresse. Aucun mot de passe.'
                        : 'Pas de mot de passe : un code à 4 chiffres sera '
                            'envoyé à l\'e-mail associé à ton compte.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Produits disponibles en Côte d\'Ivoire.\n'
                    'Retrait en agence de transport de votre choix.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: auth.loading ? null : _submit,
                    child:
                        auth.loading
                            ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                            : Text(
                              _codeSent
                                  ? 'Valider le code'
                                  : 'Recevoir le code',
                            ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
