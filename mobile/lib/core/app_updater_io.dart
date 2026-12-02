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

/// Serveur de téléchargement des mises à jour OTA.
///
/// IMPORTANT : toujours `https://2-29-14-242.sslip.io`, JAMAIS `duckdns.org`.
/// Voir [AppUpdater._normalizeDownloadUrl] qui réécrit défensivement les liens.
const String kOtaBaseUrl = 'https://2-29-14-242.sslip.io';

/// Ancien hébergeur : on le remplace automatiquement par [kOtaBaseUrl].
const String kLegacyOtaHost = 'angevalencia.duckdns.org';

/// Nom de fichier local du téléchargement (écrasé à chaque mise à jour).
const String kUpdateApkFileName = 'AngeValencia-update.apk';

/// Clés de persistance d'une mise à jour téléchargée en attente d'installation.
const String kPendingUpdatePathKey = 'pending_update_apk_path';
const String kPendingUpdateVersionKey = 'pending_update_version';

/// Texte de la popup « Mise à jour prête » (APK Client).
/// TRÈS COURT, max 2 lignes, sans détail technique, sans mention admin/serveur.
const String kUpdateReadyTitle = 'Mise à jour prête';
const String kUpdateReadyBody = 'Appuyez pour installer';
const String kUpdateReadyButton = 'Installer';

/// Mise à jour AUTOMATIQUE.
///
/// À l'ouverture, l'app vérifie toute seule s'il y a une nouvelle version,
/// en arrière-plan, sans bloquer. Si oui, elle télécharge toute seule avec une
/// petite barre de progression, puis affiche UNE SEULE petite popup
/// « Mise à jour prête, appuyez pour installer ». Un seul bouton installe,
/// sans désinstaller. Si l'utilisateur refuse, rien n'est bloqué et on
/// rappelle à la prochaine ouverture.
class AppUpdater {
  AppUpdater(this.context, this.api);
  final BuildContext context;
  final ApiClient api;

  Future<void> checkForUpdate({bool silent = true}) async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;
      final currentBuild = int.tryParse(packageInfo.buildNumber) ?? 1;

      final data = await api.get('/app-version', auth: false);
      if (data == null) return;

      final latestVersion = data['latest_version']?.toString() ?? currentVersion;
      final latestBuild = data['version_code'] is int
          ? data['version_code']
          : int.tryParse(data['version_code']?.toString() ?? '1') ?? 1;
      final downloadUrl = data['download_url']?.toString() ?? '';

      final hasNewVersion = latestBuild > currentBuild || _isNewer(latestVersion, currentVersion);

      if (!hasNewVersion) {
        // Déjà à jour (ou mise à jour installée) : on nettoie l'attente.
        await _clearPending();
        return;
      }

      await _startAutoUpdate(downloadUrl, latestVersion);
    } catch (_) {
      // Ne pas bloquer l'app en cas d'erreur.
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

  /// Lance la mise à jour automatique (non bloquante).
  Future<void> _startAutoUpdate(String url, String version) async {
    if (url.isEmpty) return;
    final downloadUrl = _normalizeDownloadUrl(url);

    // Plateformes non-Android : on délègue au navigateur, on n'installe pas.
    if (!Platform.isAndroid) {
      try {
        final uri = Uri.parse(downloadUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      } catch (_) {}
      return;
    }

    // Si une mise à jour a déjà été téléchargée et attend, on repropose sans
    // re-télécharger (utile après un refus), puis on rappelle à la prochaine fois.
    final prefs = await SharedPreferences.getInstance();
    final pendingPath = prefs.getString(kPendingUpdatePathKey);
    final pendingVersion = prefs.getString(kPendingUpdateVersionKey) ?? '';
    if (pendingPath != null &&
        File(pendingPath).existsSync() &&
        _looksLikeApk(File(pendingPath)) &&
        (pendingVersion.isEmpty || pendingVersion == version)) {
      _showReadyPopup(pendingPath);
      return;
    }

    // ---------- Téléchargement automatique en arrière-plan ----------
    final messenger = ScaffoldMessenger.maybeOf(context);
    final progress = ValueNotifier<double?>(0);

    if (context.mounted) {
      messenger?.showSnackBar(
        SnackBar(
          duration: const Duration(days: 1), // reste pendant le téléchargement
          content: _AutoUpdateProgress(progress: progress),
        ),
      );
    }

    final filePath = await _downloadApk(downloadUrl, progress);

    if (messenger != null && context.mounted) {
      messenger.hideCurrentSnackBar();
    }
    progress.dispose();

    if (filePath == null) return; // silencieux : on réessaie à la prochaine ouverture

    await _markPending(filePath, version);
    if (!context.mounted) return;
    _showReadyPopup(filePath);
  }

  Future<String?> _downloadApk(String downloadUrl, ValueNotifier<double?> progress) async {
    try {
      final Directory baseDir =
          await getExternalStorageDirectory() ?? await getTemporaryDirectory();
      final Directory updatesDir = Directory('${baseDir.path}/updates');
      if (!updatesDir.existsSync()) updatesDir.createSync(recursive: true);
      final filePath = '${updatesDir.path}/$kUpdateApkFileName';
      final file = File(filePath);
      if (file.existsSync()) file.deleteSync();

      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(minutes: 10),
          sendTimeout: const Duration(seconds: 30),
          headers: {'Accept': 'application/vnd.android.package-archive'},
        ),
      );

      await dio.download(
        downloadUrl,
        filePath,
        deleteOnError: true,
        onReceiveProgress: (received, total) {
          progress.value = (total > 0) ? (received / total).clamp(0.0, 1.0) : null;
        },
      );

      if (!file.existsSync() || file.lengthSync() <= 0) return null;
      if (!_looksLikeApk(file)) return null;
      progress.value = 1.0;
      return filePath;
    } catch (e, st) {
      debugPrint('[AppUpdater] téléchargement automatique échec : $e\n$st');
      return null;
    }
  }

  /// UNE SEULE petite popup, non bloquante, 1 bouton, texte très court.
  void _showReadyPopup(String filePath) {
    if (!context.mounted) return;
    showDialog(
      context: context,
      barrierDismissible: true, // refuser ne bloque pas ; on rappelle la prochaine fois
      builder: (dialogContext) => AlertDialog(
        title: const Text(kUpdateReadyTitle),
        content: const Text(kUpdateReadyBody, maxLines: 2),
        actions: [
          FilledButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              await _installUpdate(filePath);
            },
            child: const Text(kUpdateReadyButton),
          ),
        ],
      ),
    );
  }

  /// Installe l'APK déjà téléchargé SANS désinstaller l'ancienne version.
  Future<void> _installUpdate(String filePath) async {
    try {
      final bool canInstall = await _ensureInstallPermission();
      if (!canInstall) {
        _showError(
          'Autorisation d\'installer requise. Activez « Autoriser depuis cette source » puis appuyez sur Installer.',
        );
        return;
      }

      final OpenResult result = await OpenFilex.open(
        filePath,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        final opened = await _openApkWithNativeInstaller(filePath);
        if (!opened) _showError('Impossible d\'ouvrir l\'installateur.');
      }
    } catch (e, st) {
      debugPrint('[AppUpdater] ouverture installateur échec : $e\n$st');
      final opened = await _openApkWithNativeInstaller(filePath);
      if (!opened) _showError('Impossible d\'ouvrir l\'installateur.');
    }
  }

  /// S'assure que l'app peut installer un APK (Android 8+ : « installer applis inconnues »).
  Future<bool> _ensureInstallPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      if (await Permission.requestInstallPackages.isGranted) return true;
      final status = await Permission.requestInstallPackages.request();
      if (status.isGranted) return true;
      if (await Permission.requestInstallPackages.isGranted) return true;
      return false;
    } catch (e, st) {
      debugPrint('[AppUpdater] permission installation échec : $e\n$st');
      try {
        await openAppSettings();
      } catch (_) {}
      return await Permission.requestInstallPackages.isGranted;
    }
  }

  /// Ouvre l'installateur natif via un `ACTION_VIEW` sur `content://` (FileProvider).
  Future<bool> _openApkWithNativeInstaller(String filePath) async {
    try {
      final OpenResult result = await OpenFilex.open(
        filePath,
        type: 'application/vnd.android.package-archive',
      );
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
      // ZIP local file header : 0x50 0x4B 0x03 0x04 ("PK\x03\x04").
      return header.length >= 4 && header[0] == 0x50 && header[1] == 0x4B;
    } catch (_) {
      return false;
    }
  }

  Future<void> _markPending(String filePath, String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kPendingUpdatePathKey, filePath);
      await prefs.setString(kPendingUpdateVersionKey, version);
    } catch (_) {}
  }

  Future<void> _clearPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(kPendingUpdatePathKey);
      await prefs.remove(kPendingUpdateVersionKey);
    } catch (_) {}
  }

  /// Force `https://2-29-14-242.sslip.io` et interdit `duckdns.org`.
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
    if (u.startsWith('http://2-29-14-242.sslip.io')) {
      u = 'https://${u.substring('http://'.length)}';
    }
    return u;
  }

  void _showError(String message) {
    debugPrint('[AppUpdater] $message');
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null) {
      messenger.showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 6)));
    }
  }
}

/// Petite barre de progression NON bloquante pendant le téléchargement auto.
class _AutoUpdateProgress extends StatelessWidget {
  const _AutoUpdateProgress({required this.progress});
  final ValueNotifier<double?> progress;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double?>(
      valueListenable: progress,
      builder: (context, value, _) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Mise à jour…', maxLines: 1),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: value),
          ],
        );
      },
    );
  }
}
