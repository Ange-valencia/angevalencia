import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../theme.dart';
import 'external_links.dart';

class RemoteFileSelectorRequest {
  const RemoteFileSelectorRequest({
    required this.isCaptureEnabled,
    required this.acceptTypes,
    this.filenameHint,
  });

  final bool isCaptureEnabled;
  final List<String> acceptTypes;
  final String? filenameHint;
}

typedef RemoteFileSelector =
    Future<List<String>> Function(RemoteFileSelectorRequest request);

/// Shell natif : affiche l'UI Flutter Web hébergée sur le serveur.
///
/// Le natif conserve les responsabilités qui ne doivent pas dépendre du Web :
/// mise à jour APK, bouton retour, liens externes, sélecteur de fichiers.
class RemoteShell extends StatefulWidget {
  const RemoteShell({
    super.key,
    required this.url,
    required this.child,
    this.onFallback,
    this.fileSelector,
    this.onSessionToken,
    this.appName = 'AngeValencia Admin',
  });

  final String url;
  final Widget child;
  final VoidCallback? onFallback;
  final RemoteFileSelector? fileSelector;
  final ValueChanged<String?>? onSessionToken;
  final String appName;

  @override
  State<RemoteShell> createState() => _RemoteShellState();
}

class _RemoteShellState extends State<RemoteShell> {
  static const _trustedHosts = {
    '2-29-14-242.sslip.io',
  };

  late final WebViewController _controller;
  Timer? _loadTimer;
  Timer? _readyTimer;
  Timer? _sessionTimer;
  bool _webTokenSeen = false;
  String? _lastWebToken;
  double _progress = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller =
        WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(AppColors.beige)
          ..setNavigationDelegate(
            NavigationDelegate(
              onProgress: (value) {
                if (!mounted) return;
                setState(() => _progress = value.clamp(0, 100).toDouble());
              },
              onPageStarted: (_) {
                if (!mounted) return;
                setState(() {
                  _loading = true;
                  _error = null;
                });
              },
              onPageFinished: (_) {
                _loadTimer?.cancel();
                if (!mounted) return;
                setState(() => _loading = false);
                _checkReady();
              },
              onWebResourceError: (error) {
                if (error.isForMainFrame ?? true) {
                  _fail(error.description);
                }
              },
              onNavigationRequest: _onNavigation,
            ),
          )
          ..loadRequest(Uri.parse(widget.url));
    _configureAndroid();
    _startLoadTimeout();
    _startSessionSync();
  }

  void _startSessionSync() {
    _sessionTimer?.cancel();
    _sessionTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_syncWebSession());
    });
  }

  Future<void> _syncWebSession() async {
    try {
      final result = await _controller
          .runJavaScriptReturningResult(
            'window.avSessionToken === undefined ? null : '
            'String(window.avSessionToken)',
          )
          .timeout(const Duration(seconds: 2));
      if (!mounted || result.toString() == 'null') return;
      final token = result.toString();
      if (_webTokenSeen && token == _lastWebToken) return;
      _webTokenSeen = true;
      _lastWebToken = token;
      widget.onSessionToken?.call(token.isEmpty ? null : token);
    } catch (_) {}
  }

  void _startLoadTimeout() {
    _loadTimer?.cancel();
    _loadTimer = Timer(const Duration(seconds: 45), () {
      if (_loading) _fail('Délai de chargement dépassé.');
    });
  }

  Future<void> _configureAndroid() async {
    final platform = _controller.platform;
    if (platform is! AndroidWebViewController) return;
    try {
      await platform.setMediaPlaybackRequiresUserGesture(true);
      await platform.setMixedContentMode(MixedContentMode.neverAllow);
      await platform.setGeolocationEnabled(false);
      // Le sélecteur natif renvoie une URI `file://` du cache de l'app : la
      // WebView doit pouvoir ouvrir ce fichier local pour l'envoyer au
      // serveur. Sans sélecteur, l'accès reste verrouillé.
      final needsLocalFiles = widget.fileSelector != null;
      await platform.setAllowFileAccess(needsLocalFiles);
      await platform.setAllowContentAccess(needsLocalFiles);
      if (needsLocalFiles) {
        await platform.setOnShowFileSelector((params) {
          return widget.fileSelector!(
            RemoteFileSelectorRequest(
              isCaptureEnabled: params.isCaptureEnabled,
              acceptTypes: params.acceptTypes,
              filenameHint: params.filenameHint,
            ),
          );
        });
      }
    } catch (_) {
      // Les réglages de sécurité restent ceux par défaut si l'appel échoue.
    }
  }

  NavigationDecision _onNavigation(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null) return NavigationDecision.prevent;

    if (uri.scheme == 'about') return NavigationDecision.navigate;
    if (uri.scheme == 'https' && _trustedHosts.contains(uri.host)) {
      return NavigationDecision.navigate;
    }
    if (uri.scheme == 'tel' ||
        uri.scheme == 'sms' ||
        uri.scheme == 'mailto' ||
        uri.scheme == 'whatsapp' ||
        uri.scheme == 'market' ||
        uri.scheme == 'intent') {
      openExternal(request.url);
      return NavigationDecision.prevent;
    }
    if (uri.scheme == 'https' &&
        (uri.host == 'wa.me' ||
            uri.host == 'api.whatsapp.com' ||
            uri.host == 'www.whatsapp.com')) {
      openExternal(request.url);
      return NavigationDecision.prevent;
    }
    // Toute autre destination est bloquée : la WebView ne doit jamais
    // pouvoir être détournée vers un domaine arbitraire.
    return NavigationDecision.prevent;
  }

  void _checkReady() {
    _readyTimer?.cancel();
    var attempts = 0;
    _readyTimer = Timer.periodic(const Duration(milliseconds: 500), (
      timer,
    ) async {
      attempts++;
      try {
        final ready = await _controller
            .runJavaScriptReturningResult('window.avReady === true')
            .timeout(const Duration(seconds: 2));
        if (ready == true || ready.toString() == 'true') {
          timer.cancel();
          return;
        }
      } catch (_) {}
      if (attempts >= 120) {
        timer.cancel();
        _fail('L\'interface web ne répond pas.');
      }
    });
  }

  void _fail(String message) {
    _loadTimer?.cancel();
    _readyTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _error = message;
      _loading = false;
    });
  }

  void _reload() {
    _loadTimer?.cancel();
    _readyTimer?.cancel();
    setState(() {
      _error = null;
      _loading = true;
      _progress = 0;
    });
    _controller.loadRequest(Uri.parse(widget.url));
    _startLoadTimeout();
  }

  @override
  void didUpdateWidget(covariant RemoteShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Nouvelle version de l'UI web : on recharge la WebView avec le nouveau
    // code de transfert, sans reconstruire l'APK.
    if (widget.url != oldWidget.url && widget.url.isNotEmpty) {
      _webTokenSeen = false;
      _lastWebToken = null;
      _reload();
    }
  }

  Future<void> _handleBack() async {
    try {
      final can = await _controller
          .runJavaScriptReturningResult(
            'window.avCanGoBack ? window.avCanGoBack() : false',
          )
          .timeout(const Duration(seconds: 2));
      final canGoBack = can == true || can.toString() == 'true';
      if (canGoBack) {
        await _controller.runJavaScript(
          'window.avGoBack && window.avGoBack();',
        );
        return;
      }
    } catch (_) {}
    if (_error != null && widget.onFallback != null) {
      widget.onFallback!();
      return;
    }
    await SystemNavigator.pop();
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _readyTimer?.cancel();
    _sessionTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const overlayStyle = SystemUiOverlayStyle(
      statusBarColor: AppColors.beige,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    );

    if (_error != null) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle,
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _handleBack();
          },
          child: _buildError(),
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleBack();
        },
        child: Scaffold(
          backgroundColor: AppColors.beige,
          body: SafeArea(
            child: Stack(
              children: [
                WebViewWidget(controller: _controller),
                if (_loading)
                  Positioned.fill(
                    child: ColoredBox(
                      color: AppColors.beige,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.admin_panel_settings,
                              size: 64,
                              color: AppColors.orange,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              widget.appName,
                              style: Theme.of(
                                context,
                              ).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 18),
                            SizedBox(
                              height: 26,
                              width: 26,
                              child: CircularProgressIndicator(
                                strokeWidth: 3,
                                value:
                                    _progress > 0 && _progress < 100
                                        ? _progress / 100
                                        : null,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Chargement de l\'interface...',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildError() {
    return Scaffold(
      backgroundColor: AppColors.beige,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off, size: 52, color: AppColors.orange),
                const SizedBox(height: 16),
                Text(
                  'Interface indisponible',
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  _error ?? '',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textMuted),
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Réessayer'),
                ),
                if (widget.onFallback != null) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: widget.onFallback,
                    child: const Text('Continuer en mode natif'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
