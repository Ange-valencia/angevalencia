import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../theme.dart';

/// « Code oublié ? » — réinitialisation du code PIN.
///
/// Étape 1 : le client saisit son numéro WhatsApp. La demande part au
/// serveur et apparaît dans l'espace admin ; l'équipe envoie manuellement
/// un code de déverrouillage via WhatsApp.
/// Étape 2 : le client saisit le code reçu + son nouveau code PIN.
class ForgotPinScreen extends StatefulWidget {
  const ForgotPinScreen({super.key});

  @override
  State<ForgotPinScreen> createState() => _ForgotPinScreenState();
}

class _ForgotPinScreenState extends State<ForgotPinScreen> {
  final _whatsappCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _confirmPinCtrl = TextEditingController();
  bool _obscurePin = true;
  bool _busy = false;
  bool _requested = false;
  String? _error;

  @override
  void dispose() {
    _whatsappCtrl.dispose();
    _codeCtrl.dispose();
    _pinCtrl.dispose();
    _confirmPinCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendRequest() async {
    final whatsapp = _whatsappCtrl.text.trim();
    if (whatsapp.isEmpty) {
      _setError('Indique ton numéro WhatsApp');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<ApiClient>().post(
            '/auth/pin-reset/request',
            auth: false,
            body: {'whatsapp': whatsapp},
          );
      if (!mounted) return;
      setState(() => _requested = true);
    } catch (e) {
      _setError(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    final whatsapp = _whatsappCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final pin = _pinCtrl.text.trim();
    if (code.length < 4) {
      _setError('Saisis le code reçu via WhatsApp');
      return;
    }
    if (pin.length != 4) {
      _setError('Le nouveau code doit contenir 4 chiffres');
      return;
    }
    if (pin != _confirmPinCtrl.text.trim()) {
      _setError('Les deux codes ne correspondent pas');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await context.read<ApiClient>().post(
            '/auth/pin-reset/confirm',
            auth: false,
            body: {'whatsapp': whatsapp, 'code': code, 'password': pin},
          );
      if (!mounted) return;
      final message = res is Map ? (res['message'] as String? ?? 'Code mis à jour') : 'Code mis à jour';
      Navigator.of(context).pop(message);
    } catch (e) {
      _setError(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setError(String message) {
    if (!mounted) return;
    setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Code oublié ?')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    _requested
                        ? Icons.password_outlined
                        : Icons.chat_outlined,
                    size: 56,
                    color: AppColors.orange,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _requested
                        ? 'Saisis le code reçu via WhatsApp puis ton nouveau code.'
                        : 'Indique le numéro WhatsApp lié à ton compte.\n'
                            'Notre équipe t’enverra un code de déverrouillage via WhatsApp.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium
                        ?.copyWith(color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 24),

                  if (!_requested) ...[
                    _whatsappField(),
                  ] else ...[
                    TextField(
                      controller: _codeCtrl,
                      keyboardType: TextInputType.number,
                      maxLength: 10,
                      decoration: const InputDecoration(
                        labelText: 'Code reçu via WhatsApp',
                        prefixIcon: Icon(Icons.sms_outlined),
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _pinCtrl,
                      obscureText: _obscurePin,
                      keyboardType: TextInputType.number,
                      maxLength: 4,
                      decoration: InputDecoration(
                        labelText: 'Nouveau code (4 chiffres)',
                        hintText: '••••',
                        counterText: '',
                        suffixIcon: IconButton(
                          icon: Icon(_obscurePin
                              ? Icons.visibility_off
                              : Icons.visibility),
                          onPressed: () =>
                              setState(() => _obscurePin = !_obscurePin),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _confirmPinCtrl,
                      obscureText: _obscurePin,
                      keyboardType: TextInputType.number,
                      maxLength: 4,
                      decoration: const InputDecoration(
                        labelText: 'Confirmer le nouveau code',
                        hintText: '••••',
                        counterText: '',
                      ),
                    ),
                  ],

                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.error),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _busy ? null : (_requested ? _confirm : _sendRequest),
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : Text(_requested ? 'Définir mon code' : 'Envoyer la demande'),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _requested = false;
                              _error = null;
                            }),
                    child: const Text('Revenir en arrière'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _whatsappField() {
    return TextField(
      controller: _whatsappCtrl,
      keyboardType: TextInputType.phone,
      decoration: const InputDecoration(
        labelText: 'Numéro WhatsApp',
        prefixIconConstraints: BoxConstraints(minWidth: 92),
        prefixIcon: Padding(
          padding: EdgeInsets.only(left: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.chat_outlined, size: 18),
              SizedBox(width: 6),
              Text('+225',
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMuted)),
            ],
          ),
        ),
      ),
    );
  }
}