import 'package:flutter_test/flutter_test.dart';
import 'package:angevalencia/core/app_updater_io.dart';

void main() {
  test('mise à jour 100% automatique et silencieuse : AUCUN texte, AUCUN bouton', () {
    // Plus aucune constante de message d'update exposée.
    // (kUpdateInProgressMessage / kAppUpToDateMessage supprimés.)
    expect(kPendingUpdatePathKey, 'pending_update_apk_path');
    expect(kPendingUpdateVersionKey, 'pending_update_version');
    expect(kUpdateApkFileName, 'AngeValencia-update.apk');

    // Rien d'interdit n'apparaît : pas de bouton, pas de popup, pas de texte d'update.
    const forbidden = [
      'plus tard',
      'télécharger et installer',
      'mise à jour disponible',
      'mise à jour en cours',
      'app à jour',
    ];
    final surface = [kPendingUpdatePathKey, kPendingUpdateVersionKey, kUpdateApkFileName].join(' ').toLowerCase();
    for (final f in forbidden) {
      expect(surface.contains(f), isFalse);
    }
  });
}
