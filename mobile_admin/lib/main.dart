import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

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
import 'providers/admin_auth.dart';
import 'screens/dashboard_screen.dart';
import 'screens/login_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installWebBackBridge();
  final api = ApiClient();
  final auth = AdminAuth(api);

  // UI web distante : échange le code de transfert avant de restaurer la
  // session, pour que l'admin soit déjà connecté dans la WebView.
  await HandoffService(api).consume(admin: true);

  // Restaure la session admin persistante (si non expirée de +4 h)
  // AVANT le premier rendu (RootGate choisit le bon écran dès le départ).
  await auth.restoreSession();
  if (auth.isLogged) auth.startIdleTimer();
  unawaited(NotificationService.instance.start());

  runApp(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider<AdminAuth>.value(value: auth),
      ],
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => auth.touch(),
        onPointerUp: (_) => auth.touch(),
        child: const AngeValenciaAdminApp(),
      ),
    ),
  );
}

class RootGate extends StatelessWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AdminAuth>();
    return auth.isLogged ? const DashboardScreen() : const LoginScreen();
  }
}

/// Choisit entre l'UI web distante (si activée côté serveur) et l'UI native.
///
/// L'interface web peut être mise à jour sans reconstruire l'APK : il suffit
/// de republier les fichiers sous `/web/admin/` et/ou de basculer le drapeau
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
    final settings = await RemoteConfigService(api).loadAdmin();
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
    final auth = context.read<AdminAuth>();
    if (token == null || token.isEmpty) {
      auth.clearWebSession();
    } else {
      unawaited(auth.adoptWebSession(token));
    }
  }

  Future<List<String>> _pickAdminFile(RemoteFileSelectorRequest request) async {
    try {
      final XFile? file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 90,
      );
      // Le plugin Android convertit chaque valeur avec `Uri.parse(...)` :
      // un chemin nu (« /data/... ») n'a pas de scheme et la WebView ne peut
      // pas lire le fichier. On renvoie donc une URI `file:///...` complète.
      return file == null ? <String>[] : <String>[Uri.file(file.path).toString()];
    } catch (e) {
      debugPrint('Sélection image admin impossible : $e');
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('Sélection d\'image impossible : $e')),
          );
      }
      return <String>[];
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const _AdminSplashScreen();
    if (_remote && _settings != null) {
      return RemoteShell(
        url: _activeRemoteUrl ?? _settings!.url,
        appName: 'AngeValencia Admin',
        onFallback: _fallbackToNative,
        onSessionToken: _adoptWebSession,
        fileSelector: _pickAdminFile,
        child: const RootGate(),
      );
    }
    return const RootGate();
  }
}

class _AdminSplashScreen extends StatelessWidget {
  const _AdminSplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.beige,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.admin_panel_settings,
              size: 72,
              color: AppColors.orange,
            ),
            const SizedBox(height: 16),
            Text(
              'AngeValencia Admin',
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
          ],
        ),
      ),
    );
  }
}

class AngeValenciaAdminApp extends StatelessWidget {
  const AngeValenciaAdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AngeValencia Admin',
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      theme: buildAngeValenciaTheme(),
      // Grands écrans (tablette/ordinateur) : contenu centré et borné,
      // fond beige sur les marges. Sans effet sur téléphone (< 1280 px).
      builder: (context, child) => ColoredBox(
        color: AppColors.beige,
        child: CenteredWidth(
          maxWidth: 1280,
          child: child ?? const SizedBox(),
        ),
      ),
      home: Consumer<AdminAuth>(
        builder:
            (context, auth, _) => NotificationPermissionGate(
              hasSession: auth.isLogged,
              storageKey: 'notif_admin_permission_prompted_v1',
              title: 'Activer les notifications',
              message:
                  'Recevez une alerte à chaque nouvelle commande ou demande de '
                  'code oublié.',
              settingsMessage:
                  'Autorisez les notifications AngeValencia Admin dans les '
                  'paramètres Android pour recevoir les alertes.',
              child: const AppRoot(),
            ),
      ),
    );
  }
}
