import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'providers/auth_provider.dart';
import 'providers/cart_provider.dart';
import 'providers/chat_provider.dart';
import 'core/api_client.dart';
import 'core/app_updater.dart';
import 'core/handoff.dart';
import 'core/navigation.dart';
import 'core/notifications/notification_permission_gate.dart';
import 'core/notifications/notification_service.dart';
import 'core/remote_config.dart';
import 'core/responsive.dart';
import 'core/remote_shell.dart';
import 'core/web_back_bridge.dart';
import 'screens/auth_screen.dart';
import 'screens/home_shell.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installWebBackBridge();
  final api = ApiClient();
  // UI web distante : échange le code de transfert avant le premier rendu,
  // pour que la session native soit déjà restaurée.
  await HandoffService(api).consume(admin: false);

  // Le shell natif doit connaître le JWT AVANT de résoudre l'UI distante :
  // sans cela, le tout premier démarrage ouvrirait la WebView déconnectée.
  if (api.token.isEmpty) {
    try {
      final token = (await SharedPreferences.getInstance()).getString(
        'av_token',
      );
      if (token != null && token.isNotEmpty) api.setToken(token);
    } catch (_) {}
  }

  unawaited(NotificationService.instance.start());
  runApp(AngeValenciaApp(api: api));
}

class AngeValenciaApp extends StatelessWidget {
  const AngeValenciaApp({super.key, required this.api});

  final ApiClient api;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider<AuthProvider>(
          create: (ctx) => AuthProvider(ctx.read<ApiClient>()),
        ),
        ChangeNotifierProvider<CartProvider>(create: (_) => CartProvider()),
        ChangeNotifierProvider<ChatProvider>(
          create: (ctx) => ChatProvider(ctx.read<ApiClient>()),
        ),
      ],
      child: MaterialApp(
        title: 'AngeValencia',
        debugShowCheckedModeBanner: false,
        navigatorKey: appNavigatorKey,
        theme: buildAngeValenciaTheme(),
        // Grands écrans : contenu centré et borné, avec une grille produit
        // aérée jusqu'à cinq colonnes sans étirer les textes.
        builder:
            (context, child) => ColoredBox(
              color: AppColors.beige,
              child: CenteredWidth(
                maxWidth: 1440,
                child: child ?? const SizedBox(),
              ),
            ),
        home: Consumer<AuthProvider>(
          builder:
              (context, auth, _) => NotificationPermissionGate(
                hasSession: auth.isLoggedIn || auth.hasToken,
                storageKey: 'notif_permission_prompted_v1',
                title: 'Activer les notifications',
                message:
                    'Recevez une alerte quand le statut de votre commande change '
                    'ou qu\'un paiement est confirmé.',
                settingsMessage:
                    'Autorisez les notifications AngeValencia dans les paramètres '
                    'Android pour recevoir les alertes de suivi.',
                child: const AppRoot(),
              ),
        ),
      ),
    );
  }
}

/// Choisit entre l'UI web distante (si activée côté serveur) et l'UI native.
///
/// L'interface web peut être mise à jour sans reconstruire l'APK : il suffit
/// de republier les fichiers sous `/web/client/` et/ou de basculer le drapeau
/// `remote_ui.enabled` dans `/api/app-config`.
class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> with WidgetsBindingObserver {
  bool _loading = true;
  bool _remote = false;
  bool _updateChecked = false;
  RemoteUiSettings? _settings;
  DateTime? _remoteFallbackUntil;
  String? _activeRemoteUrl;
  String? _activeRemoteKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resolve();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _resolve({bool silent = false}) async {
    if (kIsWeb) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (!silent) setState(() => _loading = true);
    final api = context.read<ApiClient>();
    final settings = await RemoteConfigService(api).loadClient();
    var build = 0;
    if (settings != null && settings.enabled) {
      try {
        build =
            int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
      } catch (_) {}
    }
    final fallbackActive =
        _remoteFallbackUntil != null &&
        DateTime.now().isBefore(_remoteFallbackUntil!);
    final useRemote =
        !fallbackActive && settings != null && settings.isUsableFor(build);
    String? remoteUrl;
    if (useRemote) {
      final key = '${settings.version}|${settings.url}';
      if (_activeRemoteUrl == null || _activeRemoteKey != key) {
        remoteUrl = await _withHandoff(api, settings.url);
        _activeRemoteUrl = remoteUrl;
        _activeRemoteKey = key;
      } else {
        remoteUrl = _activeRemoteUrl;
      }
    } else {
      _activeRemoteUrl = null;
      _activeRemoteKey = null;
    }
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _remote = useRemote;
      _loading = false;
    });
    _scheduleUpdateCheck();
  }

  /// Ajoute un code de transfert à usage unique au fragment d'URL.
  /// En cas d'échec, l'UI web s'ouvre simplement sur l'écran de connexion.
  Future<String> _withHandoff(ApiClient api, String url) async {
    if (api.token.isEmpty) return url;
    try {
      final res = await api.post('/auth/handoff');
      final code = (res is Map ? res['code'] : null)?.toString() ?? '';
      if (code.isEmpty) return url;
      return Uri.parse(url).replace(fragment: 'handoff=$code').toString();
    } catch (_) {
      return url;
    }
  }

  void _scheduleUpdateCheck() {
    if (_updateChecked || kIsWeb) return;
    _updateChecked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        AppUpdater(context, context.read<ApiClient>()).checkForUpdate();
      } catch (_) {}
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !kIsWeb) {
      _resolve(silent: true);
    }
  }

  void _fallbackToNative() {
    _remoteFallbackUntil = DateTime.now().add(const Duration(minutes: 5));
    _activeRemoteUrl = null;
    _activeRemoteKey = null;
    setState(() => _remote = false);
  }

  void _adoptWebSession(String? token) {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    if (token == null || token.isEmpty) {
      unawaited(auth.clearWebSession());
    } else {
      unawaited(auth.adoptWebSession(token));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const _SplashScreen();
    if (_remote && _settings != null) {
      return RemoteShell(
        url: _activeRemoteUrl ?? _settings!.url,
        appName: 'AngeValencia',
        onFallback: _fallbackToNative,
        onSessionToken: _adoptWebSession,
        child: const RootGate(),
      );
    }
    return const RootGate();
  }
}

class RootGate extends StatelessWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return auth.isLoggedIn ? const HomeShell() : const AuthScreen();
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.beige,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.directions_boat_filled,
              size: 72,
              color: AppColors.orange,
            ),
            const SizedBox(height: 16),
            Text(
              'AngeValencia',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 18),
            const SizedBox(
              height: 24,
              width: 24,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: 14),
            const Text(
              'Chargement...',
              style: TextStyle(fontSize: 14, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
