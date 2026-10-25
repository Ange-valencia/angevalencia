import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/api_client.dart';
import 'providers/admin_auth.dart';
import 'screens/dashboard_screen.dart';
import 'screens/login_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = ApiClient();
  final auth = AdminAuth(api);

  // Restaure la session admin persistante (si non expirée de +4 h)
  // AVANT le premier rendu (RootGate choisit le bon écran dès le départ).
  await auth.restoreSession();
  if (auth.isLogged) auth.startIdleTimer();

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

class AngeValenciaAdminApp extends StatelessWidget {
  const AngeValenciaAdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AngeValencia Admin',
      debugShowCheckedModeBanner: false,
      theme: buildAngeValenciaTheme(),
      home: const RootGate(),
    );
  }
}