// Outil de diagnostic local (non compilé dans l'APK de production).
//
// Build : flutter build apk --debug -t tool/notif_probe.dart \
//           --dart-define=API_URL=http://10.0.2.2:8099
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:angevalencia_admin/core/notifications/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('admin_token', 'probe-admin-token-123456');
  await NotificationService.instance.start();
  final enabled = await NotificationService.instance.areNotificationsEnabled();
  final blocked = await NotificationService.instance.isChannelBlocked();
  debugPrint('NOTIF_PROBE admin enabled=$enabled channelBlocked=$blocked');
  runApp(const ColoredBox(color: Color(0xFF112233)));
}
