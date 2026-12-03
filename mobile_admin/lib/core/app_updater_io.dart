import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_client.dart';

const String kOtaBaseUrl = 'https://2-29-14-242.sslip.io';
const String kLegacyOtaHost = 'angevalencia.duckdns.org';
const String kUpdateApkFileName = 'AngeValencia-Admin-update.apk';
const String kPendingUpdatePathKey = 'pending_update_apk_path';
const String kPendingUpdateVersionKey = 'pending_update_version';

/// Mise à jour AUTOMATIQUE et SILENCIEUSE.
///
/// À l'ouverture de l'app : si une nouvelle version existe, téléchargement
/// silencieux en arrière-plan. Installation automatique à la fermeture de
/// l'app. AUCUNE fenêtre, AUCUN texte, AUCUN bouton, AUCUNE question.
///
/// Note : Android peut afficher son PROPRE écran système d'installation ;
/// l'app ne peut pas le supprimer sans être app-système / device-owner.
class AppUpdater with WidgetsBindingObserver {
  AppUpdater(this.context, this.api);
  final BuildContext context;
  final ApiClient api;
  bool _observing = false;

  Future<void> checkForUpdate({bool silent = true}) async {
    try {
      _attach();
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;
      final currentBuild = int.tryParse(packageInfo.buildNumber) ?? 1;

      final data = await api.get('/app-version', auth: false);
      if (data == null) return;

      final latestVersion = data['latest_version']?.toString() ?? currentVersion;
      final latestBuild = data['version_code'] is int
          ? data['version_code']
          : int.tryParse(data['version_code']?.toString() ?? '1') ?? 1;
      final downloadUrl = (data['admin_download_url']?.toString().isNotEmpty == true
          ? data['admin_download_url'].toString()
          : (data['download_url']?.toString() ?? ''));

      final hasNewVersion = latestBuild > currentBuild || _isNewer(latestVersion, currentVersion);
      if (!hasNewVersion) {
        await _clearPending();
        return; // rien à faire, RIEN à afficher
      }

      await _startAutoUpdate(downloadUrl); // silencieux
    } catch (_) {
      // Ne pas bloquer l'app.
    }
  }

  void _attach() {
    if (_observing) return;
    _observing = true;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Installation automatique à la fermeture, sans rien demander (best-effort).
    if (state == AppLifecycleState.detached) {
      _installPendingSilently();
    }
  }

  bool _isNewer(String latest, String current) {
    try {
      final l = latest.split('.').map(int.parse).toList();
      final c = current.split('.').map(int.parse).toList();
      for (var i = 0; i < 3; i++) {
        final lv = i < l.length ? l[i] : 0;
        final cv = i < c.length ? c[i] : 0;
        if (lv > cv) return true;
        if (lv < cv) return false;
      }
    } catch (_) {}
    return false;
  }

  /// Télécharge en silence ; installe à la fermeture. RIEN n'est affiché.
  Future<void> _startAutoUpdate(String url) async {
    if (url.isEmpty) return;
    final downloadUrl = _normalizeDownloadUrl(url);

    if (!Platform.isAndroid) {
      // Plateformes non-Android : on n'affiche rien ici.
      return;
    }

    final filePath = await _downloadApk(downloadUrl); // arrière-plan, silencieux
    if (filePath == null) return;

    await _markPending(filePath);
    // Pas d'installation immédiate : installation à la fermeture (didChangeAppLifecycleState).
  }

  Future<void> _installPendingSilently() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final path = prefs.getString(kPendingUpdatePathKey);
      if (path == null) return;
      final file = File(path);
      if (!file.existsSync() || file.lengthSync() <= 0 || !_looksLikeApk(file)) {
        await _clearPending();
        return;
      }
      await _installUpdate(path);
    } catch (_) {}
  }

  Future<String?> _downloadApk(String downloadUrl) async {
    try {
      final Directory baseDir = await getExternalStorageDirectory() ?? await getTemporaryDirectory();
      final Directory updatesDir = Directory('${baseDir.path}/updates');
      if (!updatesDir.existsSync()) updatesDir.createSync(recursive: true);
      final filePath = '${updatesDir.path}/$kUpdateApkFileName';
      final file = File(filePath);
      if (file.existsSync()) file.deleteSync();

      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 10),
        sendTimeout: const Duration(seconds: 30),
        headers: {'Accept': 'application/vnd.android.package-archive'},
      ));

      await dio.download(downloadUrl, filePath, deleteOnError: true);

      if (!file.existsSync() || file.lengthSync() <= 0) return null;
      if (!_looksLikeApk(file)) return null;
      return filePath;
    } catch (_) {
      return null;
    }
  }

  /// Installe l'APK tout seul, sans bouton, sans désinstaller.
  /// Android peut afficher son écran système d'installation (non supprimable).
  Future<void> _installUpdate(String filePath) async {
    try {
      final bool canInstall = await _ensureInstallPermission();
      if (!canInstall) return;
      final OpenResult result = await OpenFilex.open(filePath, type: 'application/vnd.android.package-archive');
      if (result.type != ResultType.done) {
        await _openApkWithNativeInstaller(filePath);
      }
    } catch (_) {
      await _openApkWithNativeInstaller(filePath);
    }
  }

  Future<bool> _ensureInstallPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      if (await Permission.requestInstallPackages.isGranted) return true;
      final status = await Permission.requestInstallPackages.request();
      if (status.isGranted) return true;
      return await Permission.requestInstallPackages.isGranted;
    } catch (_) {
      return await Permission.requestInstallPackages.isGranted;
    }
  }

  Future<bool> _openApkWithNativeInstaller(String filePath) async {
    try {
      final OpenResult result = await OpenFilex.open(filePath, type: 'application/vnd.android.package-archive');
      return result.type == ResultType.done;
    } catch (_) {
      return false;
    }
  }

  bool _looksLikeApk(File file) {
    try {
      final raf = file.openSync(mode: FileMode.read);
      final header = raf.readSync(4);
      raf.closeSync();
      return header.length >= 4 && header[0] == 0x50 && header[1] == 0x4B;
    } catch (_) {
      return false;
    }
  }

  Future<void> _markPending(String filePath) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kPendingUpdatePathKey, filePath);
    } catch (_) {}
  }

  Future<void> _clearPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(kPendingUpdatePathKey);
      await prefs.remove(kPendingUpdateVersionKey);
    } catch (_) {}
  }

  String _normalizeDownloadUrl(String url) {
    var u = url.trim();
    u = u.replaceAll(kLegacyOtaHost, '2-29-14-242.sslip.io');
    u = u.replaceAll('angevalencia.duckdns.org', '2-29-14-242.sslip.io');
    try {
      final uri = Uri.parse(u);
      final host = uri.host.toLowerCase();
      if (host == 'duckdns.org' || host.endsWith('.duckdns.org')) {
        u = uri.replace(scheme: 'https', host: '2-29-14-242.sslip.io').toString();
      }
    } catch (_) {}
    if (u.startsWith('http://2-29-14-242.sslip.io')) u = 'https://${u.substring('http://'.length)}';
    return u;
  }
}
