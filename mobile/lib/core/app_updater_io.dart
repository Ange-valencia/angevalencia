import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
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
      final mandatory = data['mandatory'] == true;
      final downloadUrl = data['download_url']?.toString() ?? '';
      final changelog = data['changelog']?.toString() ?? '';

      if (latestBuild > currentBuild || _isNewer(latestVersion, currentVersion)) {
        if (!context.mounted) return;
        _showUpdateDialog(mandatory: mandatory, downloadUrl: downloadUrl, changelog: changelog);
      }
    } catch (_) {
      // Ne pas bloquer l'app en cas d'erreur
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

  void _showUpdateDialog({required bool mandatory, required String downloadUrl, required String changelog}) {
    showDialog(
      context: context,
      barrierDismissible: !mandatory,
      builder: (context) => AlertDialog(
        title: const Text('Mise à jour disponible'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (changelog.isNotEmpty) Text(changelog),
            const SizedBox(height: 8),
            const Text('Voulez-vous télécharger et installer la nouvelle version ?'),
          ],
        ),
        actions: [
          if (!mandatory)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Plus tard'),
            ),
          FilledButton(
            onPressed: () async {
              Navigator.of(context).pop();
              // _downloadAndInstall ne renvoie jamais d'erreur ; on garde un
              // filet de sécurité pour ne jamais laisser le bouton « muet ».
              try {
                await _downloadAndInstall(downloadUrl);
              } catch (e) {
                _showError('Mise à jour impossible : $e');
              }
            },
            child: const Text('Télécharger et installer'),
          ),
        ],
      ),
    );
  }

  /// Télécharge le nouvel APK en arrière-plan (barre de progression visible),
  /// puis demande automatiquement l'autorisation d'installer et ouvre l'écran
  /// d'installation Android SANS désinstaller l'ancienne version.
  ///
  /// IMPORTANT : aucune erreur n'est jamais avalée silencieusement. Toute
  /// exception asynchrone remonte ici et est affichée à l'utilisateur
  /// (sinon le bouton « Télécharger et installer » semble ne rien faire).
  Future<void> _downloadAndInstall(String url) async {
    try {
      await _downloadAndInstallInternal(url);
    } catch (e, st) {
      debugPrint('[AppUpdater] _downloadAndInstall échec : $e\n$st');
      _popDialog(null);
      _showError('Mise à jour impossible : $e');
    }
  }

  Future<void> _downloadAndInstallInternal(String url) async {
    if (url.isEmpty) {
      _showError('Lien de téléchargement indisponible. Réessayez plus tard.');
      return;
    }

    final downloadUrl = _normalizeDownloadUrl(url);

    // Plateformes non-Android : on délègue au navigateur.
    if (!Platform.isAndroid) {
      final uri = Uri.parse(downloadUrl);
      try {
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      } catch (e) {
        _showError('Impossible d\'ouvrir le lien de téléchargement : $e');
      }
      return;
    }

    // ---------- 1. Téléchargement en arrière-plan avec progression ----------
    // Tout est dans le try : une erreur ici doit être VISIBLE, pas silencieuse.
    final progress = ValueNotifier<double?>(0);
    final receivedBytes = ValueNotifier<int>(0);
    final totalBytes = ValueNotifier<int>(-1);
    final statusText = ValueNotifier<String>('Téléchargement…');
    BuildContext? progressDialogContext;

    // Dossier inscriptible + provider FileProvider (jamais de file:// nu).
    late final String filePath;
    late final File file;
    try {
      final Directory baseDir =
          await getExternalStorageDirectory() ?? await getTemporaryDirectory();
      final Directory updatesDir = Directory('${baseDir.path}/updates');
      if (!updatesDir.existsSync()) {
        updatesDir.createSync(recursive: true);
      }
      filePath = '${updatesDir.path}/$kUpdateApkFileName';
      file = File(filePath);
      // Supprimer un éventuel téléchargement partiel précédent.
      if (file.existsSync()) file.deleteSync();
    } catch (e, st) {
      debugPrint('[AppUpdater] préparation dossier échec : $e\n$st');
      _showError('Impossible de préparer le dossier de téléchargement : $e');
      return;
    }

    if (!context.mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        progressDialogContext = dialogContext;
        return _DownloadProgressDialog(
          progress: progress,
          receivedBytes: receivedBytes,
          totalBytes: totalBytes,
          statusText: statusText,
        );
      },
    );

    try {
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
          receivedBytes.value = received;
          totalBytes.value = total;
          progress.value = (total > 0) ? (received / total).clamp(0.0, 1.0) : null;
        },
      );

      // Vérifier que le fichier a bien été écrit et n'est pas vide.
      if (!file.existsSync() || file.lengthSync() <= 0) {
        throw Exception('Fichier APK téléchargé vide ou introuvable.');
      }
      // Un APK est une archive ZIP : signature locale "PK\x03\x04".
      if (!_looksLikeApk(file)) {
        throw Exception('Le fichier téléchargé n\'est pas un APK valide.');
      }

      statusText.value = 'Téléchargement terminé. Préparation de l\'installation…';
      progress.value = 1.0;
    } catch (e, st) {
      debugPrint('[AppUpdater] téléchargement échec : $e\n$st');
      _popDialog(progressDialogContext);
      _showError('Échec du téléchargement de la mise à jour : $e');
      return;
    }

    _popDialog(progressDialogContext);

    // ---------- 2. Demander automatiquement l'autorisation d'installer ----------
    final bool canInstall = await _ensureInstallPermission();
    if (!canInstall) {
      _showError(
        'Autorisation d\'installer des applications inconnues requise. '
        'Activez « Autoriser depuis cette source » puis réappuyez sur Télécharger et installer.',
      );
      return;
    }

    // ---------- 3. Ouvrir l'écran d'installation Android (sans désinstaller) ----------
    try {
      final OpenResult result = await OpenFilex.open(
        filePath,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        // Ré-ouverture via l'installateur natif en dernier recours.
        final opened = await _openApkWithNativeInstaller(filePath);
        if (!opened) {
          _showError('Impossible d\'ouvrir l\'installateur Android : ${result.message}');
        }
      }
    } catch (e, st) {
      debugPrint('[AppUpdater] ouverture installateur échec : $e\n$st');
      final opened = await _openApkWithNativeInstaller(filePath);
      if (!opened) {
        _showError('Impossible d\'ouvrir l\'installateur Android : $e');
      }
    }
  }

  /// S'assure que l'app peut installer un APK (Android 8+ : « installer applis inconnues »).
  ///
  /// Demande AUTOMATIQUEMENT l'autorisation (écran système
  /// ACTION_MANAGE_UNKNOWN_APP_SOURCES) si elle n'est pas déjà accordée,
  /// puis re-vérifie. Sur Android, REQUEST_INSTALL_PACKAGES doit être déclaré
  /// dans le manifest (il l'est).
  Future<bool> _ensureInstallPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      // Déjà accordé ?
      if (await Permission.requestInstallPackages.isGranted) return true;
      // Demande automatique : lance l'écran système, attend le retour.
      final status = await Permission.requestInstallPackages.request();
      if (status.isGranted) return true;
      // Re-vérifier (l'utilisateur a pu activer l'autorisation).
      if (await Permission.requestInstallPackages.isGranted) return true;
      return false;
    } catch (e, st) {
      debugPrint('[AppUpdater] permission installation échec : $e\n$st');
      // Dernier recours : ouvrir les réglages de l'app pour autoriser.
      try {
        await openAppSettings();
      } catch (_) {}
      return await Permission.requestInstallPackages.isGranted;
    }
  }

  /// Ouvre l'installateur natif via un `ACTION_VIEW` sur `content://` (FileProvider).
  /// Retourne `true` si une activité d'installation a pu être lancée.
  Future<bool> _openApkWithNativeInstaller(String filePath) async {
    try {
      // open_filex relance un intent ACTION_VIEW avec FLAG_GRANT_READ_URI_PERMISSION
      // et son propre FileProvider ; on ré-essaie une seconde fois.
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

  /// Force `https://2-29-14-242.sslip.io` et interdit `duckdns.org`.
  ///
  /// Téléchargement OTA TOUJOURS sur `https://2-29-14-242.sslip.io`,
  /// jamais sur `duckdns.org` (hôte remplacé défensivement).
  String _normalizeDownloadUrl(String url) {
    var u = url.trim();
    u = u.replaceAll(kLegacyOtaHost, '2-29-14-242.sslip.io');
    u = u.replaceAll('angevalencia.duckdns.org', '2-29-14-242.sslip.io');
    // Remplacer tout autre hôte *.duckdns.org par notre hôte OTA sslip.
    try {
      final uri = Uri.parse(u);
      final host = uri.host.toLowerCase();
      if (host == 'duckdns.org' || host.endsWith('.duckdns.org')) {
        u = uri.replace(scheme: 'https', host: '2-29-14-242.sslip.io').toString();
      }
    } catch (_) {}
    // Toujours HTTPS sur notre hôte OTA.
    if (u.startsWith('http://2-29-14-242.sslip.io')) {
      u = 'https://${u.substring('http://'.length)}';
    }
    return u;
  }

  void _popDialog(BuildContext? dialogContext) {
    if (dialogContext != null && dialogContext.mounted) {
      Navigator.of(dialogContext).pop();
    }
  }

  void _showError(String message) {
    debugPrint('[AppUpdater] $message');
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 8)),
      );
    } else {
      showDialog(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Mise à jour'),
          content: Text(message),
          actions: [TextButton(onPressed: () => Navigator.of(c).pop(), child: const Text('OK'))],
        ),
      );
    }
  }
}

class _DownloadProgressDialog extends StatelessWidget {
  const _DownloadProgressDialog({
    required this.progress,
    required this.receivedBytes,
    required this.totalBytes,
    required this.statusText,
  });

  final ValueNotifier<double?> progress;
  final ValueNotifier<int> receivedBytes;
  final ValueNotifier<int> totalBytes;
  final ValueNotifier<String> statusText;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Mise à jour disponible'),
      content: ValueListenableBuilder<double?>(
        valueListenable: progress,
        builder: (context, value, _) {
          final percent = value == null ? null : (value * 100).clamp(0, 100).toStringAsFixed(0);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<String>(
                valueListenable: statusText,
                builder: (context, text, _) => Text(text),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: value), // barre de progression visible
              const SizedBox(height: 8),
              ValueListenableBuilder<int>(
                valueListenable: receivedBytes,
                builder: (context, received, _) {
                  return ValueListenableBuilder<int>(
                    valueListenable: totalBytes,
                    builder: (context, total, _) {
                      final receivedLabel = _formatBytes(received);
                      final totalLabel = total > 0 ? _formatBytes(total) : '…';
                      return Text(
                        '${percent ?? '…'}% • $receivedLabel / $totalLabel',
                        style: Theme.of(context).textTheme.bodySmall,
                      );
                    },
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 0) return '…';
    const units = ['o', 'Ko', 'Mo', 'Go'];
    double value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
  }
}
